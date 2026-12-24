import AppKit
import ApplicationServices
import ServiceManagement

private enum Modifier: String, CaseIterable {
    case fn = "Fn / Globe", option = "Option", control = "Control", shift = "Shift"

    var flag: CGEventFlags {
        switch self {
        case .fn: return .maskSecondaryFn
        case .option: return .maskAlternate
        case .control: return .maskControl
        case .shift: return .maskShift
        }
    }

    func matches(_ flags: CGEventFlags) -> Bool {
        let modifiers: CGEventFlags = [.maskSecondaryFn, .maskAlternate, .maskControl, .maskShift, .maskCommand]
        return flags.intersection(modifiers) == flag
    }
}

private final class ZoneIndicator {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")

    init() {
        let frame = NSRect(x: 0, y: 0, width: 206, height: 42)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let background = NSVisualEffectView(frame: frame)
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        label.frame = frame.insetBy(dx: 9, dy: 11)
        label.alignment = .center
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        background.addSubview(label)
        panel.contentView = background
    }

    func show(_ text: String) {
        label.stringValue = text
        guard !panel.isVisible else { return }
        let builtIn = NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }
        guard let area = (builtIn ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.minY + 76))
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}

private struct ActiveControl {
    let zone: Edge
    let id: UInt32
    var level: Float

    var name: String { zone == .right ? "Volume" : "Brightness" }

    init?(zone: Edge) {
        var id: UInt32 = 0
        var level: Float = 0
        let available = zone == .right ? TCReadVolume(&id, &level) : TCReadBrightness(&id, &level)
        guard available else { return nil }
        self.zone = zone
        self.id = id
        self.level = adjustedLevel(level, delta: 0)
    }

    mutating func move(_ delta: Float) -> Bool {
        let next = adjustedLevel(level, delta: delta, floor: zone == .left ? 0.05 : 0)
        guard next != level else { return true }
        let success = zone == .right ? TCWriteVolume(id, next) : TCWriteBrightness(id, next)
        if success { level = next }
        return success
    }
}

private final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private lazy var hud = ZoneIndicator()
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var timer: Timer?
    private var engine = EdgeEngine()
    private var control: ActiveControl?
    private var held = false
    private var gestureInhibited = false
    private var slept = false
    private var status = "Starting…"

    private var enabled: Bool { !defaults.bool(forKey: "paused") }
    private var modifier: Modifier {
        Modifier(rawValue: defaults.string(forKey: "modifier") ?? "") ?? .fn
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.image = NSImage(systemSymbolName: "trackpad", accessibilityDescription: "Trackpad Controls")
        // Keep the menu reachable even if a particular SF Symbol is unavailable.
        if item.button?.image == nil { item.button?.title = "TC" }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        refreshHardware()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        stopHardware()
    }

    @objc private func willSleep(_ notification: Notification) {
        slept = true
        stopHardware()
    }

    @objc private func didWake(_ notification: Notification) {
        slept = false
        refreshHardware()
    }

    private func refreshHardware() {
        stopHardware()
        guard enabled, !slept else { status = "Paused"; return }
        guard AXIsProcessTrusted() else { status = "Accessibility permission needed"; return }
        guard TCStartTrackpad() else { status = "Built-in trackpad unavailable"; return }
        let events: [CGEventType] = [.flagsChanged, .keyDown, .mouseMoved]
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, ref in
                guard let ref else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<Controller>.fromOpaque(ref).takeUnretainedValue()
                return owner.handleEvent(type, event: event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            TCStopTrackpad()
            status = "Input access unavailable (see Help)"
            return
        }
        tap = newTap
        tapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        status = "Ready · hold \(modifier.rawValue)"
    }

    private func stopHardware() {
        gestureInhibited = false
        disarm()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
        TCStopTrackpad()
    }

    private func handleEvent(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByUserInput || type == .tapDisabledByTimeout {
            disarm()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // No key codes, text, click, or scroll data are read, stored or sent.
        if !modifier.matches(event.flags) {
            if held { disarm() }
            gestureInhibited = false
        } else if type == .keyDown {
            if held { disarm() }
            gestureInhibited = true // Ordinary keyboard shortcuts keep working.
        } else if !held && !gestureInhibited && type == .flagsChanged {
            arm()
        }
        if type == .mouseMoved, held, control != nil {
            let frame = TCLatestFrame()
            let age = TCMonotonicNow() - frame.seconds
            if frame.contacts == 1 && age >= 0 && age <= engine.maxFrameAge { return nil }
        }
        return Unmanaged.passUnretained(event)
    }

    private func arm() {
        held = true
        engine.reset()
        let timer = Timer(timeInterval: 1.0 / 40.0, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.005
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func disarm() {
        timer?.invalidate()
        timer = nil
        held = false
        control = nil
        engine.reset()
        if hudIsLoaded { hud.hide() }
    }

    private var hudIsLoaded = false

    private func tick() {
        let flags = CGEventSource.flagsState(.hidSystemState)
        guard modifier.matches(flags) else { disarm(); return }
        let frame = TCLatestFrame()
        let sample = TouchFrame(sequence: frame.sequence, seconds: frame.seconds, contacts: Int(frame.contacts), finger: frame.finger, x: frame.x, y: frame.y)
        guard let effect = engine.update(sample, now: TCMonotonicNow()) else { return }
        switch effect {
        case let .begin(edge):
            control = ActiveControl(zone: edge)
            if control == nil {
                status = edge == .right ? "Current audio output has no adjustable volume" : "Built-in display brightness unavailable"
                _ = engine.cancelUntilLift()
            }
        case let .move(_, delta):
            if control?.move(delta) != true {
                status = "System control became unavailable; lift and try again"
                control = nil
                _ = engine.cancelUntilLift()
            }
        case .end:
            control = nil
        }
        if let control {
            status = "Ready · hold \(modifier.rawValue)"
            if !defaults.bool(forKey: "hideIndicator") {
                hudIsLoaded = true
                hud.show("\(control.name)   \(Int((control.level * 100).rounded()))%")
            }
        } else if hudIsLoaded { hud.hide() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if tap == nil && enabled && !slept && AXIsProcessTrusted() && status == "Accessibility permission needed" { refreshHardware() }
        menu.removeAllItems()
        let title = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())
        add(enabled ? "Pause trackpad controls" : "Enable trackpad controls", #selector(toggleEnabled(_:)), to: menu)
        let modifierItem = NSMenuItem(title: "Hold key", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for key in Modifier.allCases {
            let option = add(key.rawValue, #selector(changeModifier(_:)), to: choices)
            option.representedObject = key.rawValue
            option.state = key == modifier ? .on : .off
        }
        modifierItem.submenu = choices
        menu.addItem(modifierItem)
        add("Show zone indicator", #selector(toggleIndicator(_:)), to: menu).state = defaults.bool(forKey: "hideIndicator") ? .off : .on
        add("Open at login", #selector(toggleLogin(_:)), to: menu).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        add("Request Accessibility access", #selector(requestAccess(_:)), to: menu)
        add("Reconnect / recheck access", #selector(reconnect(_:)), to: menu)
        add("Help", #selector(help(_:)), to: menu)
        menu.addItem(.separator())
        add("Quit Trackpad Controls", #selector(quit(_:)), to: menu)
    }

    @discardableResult private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
        row.target = self
        menu.addItem(row)
        return row
    }

    @objc private func toggleEnabled(_ sender: NSMenuItem) {
        defaults.set(enabled, forKey: "paused")
        refreshHardware()
    }
    @objc private func changeModifier(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, Modifier(rawValue: name) != nil else { return }
        defaults.set(name, forKey: "modifier")
        refreshHardware()
    }
    @objc private func toggleIndicator(_ sender: NSMenuItem) {
        defaults.set(!defaults.bool(forKey: "hideIndicator"), forKey: "hideIndicator")
        if hudIsLoaded { hud.hide() }
    }
    @objc private func toggleLogin(_ sender: NSMenuItem) {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            showAlert("Open at login could not be changed", "Move Trackpad Controls to Applications first. \(error.localizedDescription)")
        }
    }
    @objc private func requestAccess(_ sender: NSMenuItem) {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { refreshHardware() }
    }
    @objc private func reconnect(_ sender: NSMenuItem) { refreshHardware() }
    @objc private func help(_ sender: NSMenuItem) {
        showAlert("Trackpad Controls", "Hold \(modifier.rawValue), then start a one-finger slide on the far right for volume or far left for built-in brightness. Up increases, down decreases. Lift or release the key to stop.\n\nIf access is blocked, enable Trackpad Controls in System Settings > Privacy & Security > Accessibility. If mouse input still cannot be captured, check Input Monitoring. Reopen the app after changing access. If Fn opens a system feature, choose Option from Hold key. No touch data or key data leaves this app.")
    }
    @objc private func quit(_ sender: NSMenuItem) { NSApp.terminate(nil) }

    private func showAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

@main private enum TrackpadControls {
    static func main() {
        let app = NSApplication.shared
        let controller = Controller()
        app.setActivationPolicy(.accessory)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
