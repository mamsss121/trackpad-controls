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

private enum IndicatorLinger: Int, CaseIterable {
    case immediate = 0, short = 750, standard = 1500, long = 3000

    var seconds: TimeInterval { Double(rawValue) / 1000 }
    var title: String {
        switch self {
        case .immediate: return "Hide immediately"
        case .short: return "0.75 seconds"
        case .standard: return "1.5 seconds"
        case .long: return "3 seconds"
        }
    }
}

private func accentColor(for edge: Edge) -> NSColor {
    edge == .left ? NSColor(srgbRed: 1.0, green: 0.76, blue: 0.35, alpha: 1)
                  : NSColor(srgbRed: 0.36, green: 0.80, blue: 1.0, alpha: 1)
}

private final class EdgeHaloView: NSView {
    var edge: Edge = .right

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let color = accentColor(for: edge)
        let colors = [0.78, 0.38, 0.0].map { color.withAlphaComponent($0).cgColor }
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray,
                                       locations: [0, 0.32, 1]) else { return }
        context.saveGState()
        context.translateBy(x: edge == .left ? bounds.minX : bounds.maxX, y: bounds.midY)
        context.scaleBy(x: bounds.width, y: bounds.height / 2)
        context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                   endCenter: .zero, endRadius: 1, options: [])
        context.restoreGState()
    }
}

private final class EdgeMeterView: NSView {
    var edge: Edge = .right
    var level: Float = 0

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let accent = accentColor(for: edge)
        let rail = NSRect(x: bounds.midX - 4, y: 55, width: 8, height: 104)
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: rail, xRadius: 4, yRadius: 4).fill()
        let fillHeight = rail.height * CGFloat(level)
        if fillHeight > 0 {
            let fill = NSRect(x: rail.minX, y: rail.minY, width: rail.width, height: fillHeight)
            let r = min(4, fillHeight / 2)
            accent.setFill()
            NSBezierPath(roundedRect: fill, xRadius: r, yRadius: r).fill()
        }
        let knobY = rail.minY + fillHeight
        accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: rail.midX - 8, y: knobY - 2.5, width: 16, height: 5),
                     xRadius: 2.5, yRadius: 2.5).fill()
    }
}

private final class ZoneIndicator {
    private let panel: NSPanel
    private let haloPanel: NSPanel
    private let halo = EdgeHaloView()
    private let meter: EdgeMeterView
    private let title = NSTextField(labelWithString: "")
    private let value = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private var hideTimer: Timer?
    private var lastEdge: Edge?

    init() {
        let frame = NSRect(x: 0, y: 0, width: 122, height: 218)
        meter = EdgeMeterView(frame: frame)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        haloPanel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        haloPanel.isOpaque = false
        haloPanel.backgroundColor = .clear
        haloPanel.hasShadow = false
        haloPanel.ignoresMouseEvents = true
        haloPanel.hidesOnDeactivate = false
        haloPanel.level = .floating
        haloPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        haloPanel.contentView = halo
        panel.appearance = NSAppearance(named: .darkAqua)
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
        background.layer?.cornerRadius = 17
        background.layer?.masksToBounds = true
        let tint = NSView(frame: frame)
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(srgbRed: 0.07, green: 0.09, blue: 0.12, alpha: 0.68).cgColor
        background.addSubview(tint)
        background.addSubview(meter)

        icon.frame = NSRect(x: frame.midX - 9, y: 186, width: 18, height: 18)
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.82)
        title.frame = NSRect(x: 18, y: 167, width: 86, height: 15)
        title.alignment = .center
        title.font = .systemFont(ofSize: 11, weight: .medium)
        title.textColor = NSColor.white.withAlphaComponent(0.78)
        value.frame = NSRect(x: 18, y: 18, width: 86, height: 25)
        value.alignment = .center
        value.font = .monospacedDigitSystemFont(ofSize: 19, weight: .semibold)
        value.textColor = .white
        background.addSubview(icon)
        background.addSubview(title)
        background.addSubview(value)
        panel.contentView = background
    }

    func show(edge: Edge, level: Float) {
        hideTimer?.invalidate()
        hideTimer = nil
        let edgeChanged = lastEdge != edge
        if edgeChanged {
            let isVolume = edge == .right
            title.stringValue = isVolume ? "Volume" : "Brightness"
            icon.image = NSImage(systemSymbolName: isVolume ? "speaker.wave.2.fill" : "sun.max.fill",
                                 accessibilityDescription: nil)
            lastEdge = edge
        }
        let level = adjustedLevel(level, delta: 0)
        value.stringValue = "\(Int((level * 100).rounded()))%"
        meter.edge = edge
        meter.level = level
        meter.needsDisplay = true
        guard edgeChanged || !panel.isVisible else { return }
        let builtIn = NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }
        guard let screen = builtIn ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let x = edge == .left ? area.minX + 20 : area.maxX - panel.frame.width - 20
        panel.setFrameOrigin(NSPoint(x: x, y: area.midY - panel.frame.height / 2))
        let haloHeight = min(390, area.height * 0.46)
        let haloWidth: CGFloat = 19
        let haloX = edge == .left ? screen.frame.minX : screen.frame.maxX - haloWidth
        haloPanel.setFrame(NSRect(x: haloX, y: area.midY - haloHeight / 2, width: haloWidth, height: haloHeight), display: false)
        halo.edge = edge
        halo.needsDisplay = true
        if !haloPanel.isVisible { haloPanel.orderFrontRegardless() }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide(after delay: TimeInterval) {
        hideTimer?.invalidate()
        hideTimer = nil
        guard panel.isVisible else { return }
        guard delay > 0 else { hide(); return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.hide() }
        hideTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        panel.orderOut(nil)
        haloPanel.orderOut(nil)
    }
}

private struct ActiveControl {
    let zone: Edge
    let id: UInt32
    var level: Float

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
    private var modifierWatch: Timer?
    private var basicModifier = ModifierLatch(initiallyDown: false)
    private var rawStarted = false
    private var engine = EdgeEngine()
    private var control: ActiveControl?
    private var continuation = EdgeContinuation()
    private var held = false
    private var handsFree = false
    private var gestureInhibited = false
    private var slept = false
    private var status = "Starting…"

    private var enabled: Bool { !defaults.bool(forKey: "paused") }
    private var modifier: Modifier {
        Modifier(rawValue: defaults.string(forKey: "modifier") ?? "") ?? .fn
    }
    private var indicatorLinger: IndicatorLinger {
        guard let value = defaults.object(forKey: "indicatorLinger") as? Int else { return .standard }
        return IndicatorLinger(rawValue: value) ?? .standard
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

    func applicationDidBecomeActive(_ notification: Notification) {
        recheckPermission()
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
        guard TCStartTrackpad() else { status = "Built-in trackpad unavailable"; return }
        rawStarted = true
        recheckPermission()
    }

    private static let captureEvents: [CGEventType] = [.flagsChanged, .keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]

    private func recheckPermission() {
        guard rawStarted, enabled, !slept else { return }
        if let tap, !CGEvent.tapIsEnabled(tap: tap) {
            disarm(linger: false)
            removeEventTap()
        }
        if tap == nil { installEventTapIfAllowed() }
        status = readyStatus
        if tap == nil { startModifierWatch() }
    }

    private func installEventTapIfAllowed() {
        let mask = Self.captureEvents.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        // The OS decides which events this process can filter. A successful call
        // may still omit some requested events, so check our tap's actual mask.
        guard let candidate = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, ref in
                guard let ref else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<Controller>.fromOpaque(ref).takeUnretainedValue()
                return owner.handleEvent(type, event: event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        guard Self.tapHasEvents(mask), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, candidate, 0) else {
            CFMachPortInvalidate(candidate)
            return
        }
        modifierWatch?.invalidate()
        modifierWatch = nil
        disarm(linger: false)
        tap = candidate
        tapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: candidate, enable: true)
        if !CGEvent.tapIsEnabled(tap: candidate) { removeEventTap() }
    }

    private static func tapHasEvents(_ mask: CGEventMask) -> Bool {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0, count < 512 else { return false }
        let info = UnsafeMutablePointer<CGEventTapInformation>.allocate(capacity: Int(count))
        defer { info.deallocate() }
        let capacity = count
        guard CGGetEventTapList(capacity, info, &count) == .success else { return false }
        let pid = ProcessInfo.processInfo.processIdentifier
        return UnsafeBufferPointer(start: info, count: Int(min(count, capacity))).contains {
            $0.tappingProcess == pid && $0.tapPoint == .cgSessionEventTap && $0.options == .defaultTap &&
            $0.eventsOfInterest & mask == mask
        }
    }

    private var readyStatus: String {
        tap == nil ? "Basic mode · hold \(modifier.rawValue) · pointer stays live" : "Ready · hold \(modifier.rawValue)"
    }

    private func startModifierWatch() {
        guard modifierWatch == nil else { return }
        // This public query reads the current modifier state, not keyboard events.
        // No cursor filtering, event injection or modifier-free continuation here.
        basicModifier = ModifierLatch(initiallyDown: modifier.matches(CGEventSource.flagsState(.hidSystemState)))
        let watch = Timer(timeInterval: 1.0 / 16.0, repeats: true) { [weak self] _ in self?.pollModifier() }
        watch.tolerance = 0.012
        modifierWatch = watch
        RunLoop.main.add(watch, forMode: .common)
    }

    private func pollModifier() {
        guard rawStarted, tap == nil else { return }
        let down = modifier.matches(CGEventSource.flagsState(.hidSystemState))
        switch basicModifier.update(isDown: down) {
        case .pressed: arm()
        case .released: if held { releaseModifier() }
        case .unchanged: break
        }
    }

    private func removeEventTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
    }

    private func stopHardware() {
        rawStarted = false
        modifierWatch?.invalidate()
        modifierWatch = nil
        basicModifier = ModifierLatch(initiallyDown: false)
        gestureInhibited = false
        disarm(linger: false)
        removeEventTap()
        TCStopTrackpad()
    }

    private func handleEvent(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByUserInput || type == .tapDisabledByTimeout {
            disarm(linger: false)
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // Event categories and modifier flags only: no key codes, text or scroll values.
        if type == .keyDown || type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown || type == .scrollWheel {
            if held || handsFree || continuation.edge != nil { disarm(linger: false) }
            if type == .keyDown { gestureInhibited = modifier.matches(event.flags) }
            return Unmanaged.passUnretained(event)
        }
        let matches = modifier.matches(event.flags)
        if !matches {
            if held { releaseModifier() }
            gestureInhibited = false
        } else if !held && !gestureInhibited && type == .flagsChanged {
            arm()
        }
        if type == .mouseMoved, (held || handsFree), control != nil {
            let frame = TCLatestFrame()
            let age = TCMonotonicNow() - frame.seconds
            if frame.contacts == 1 && age >= 0 && age <= engine.maxFrameAge { return nil }
        }
        return Unmanaged.passUnretained(event)
    }

    private func arm() {
        if !handsFree { engine.reset() }
        continuation.cancel()
        held = true
        handsFree = false
        startTimerIfNeeded()
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 40.0, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.005
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func disarm(linger: Bool) {
        stopTimer()
        held = false
        handsFree = false
        finishControl(linger: linger, sample: nil)
        engine.reset()
    }

    private var hudIsLoaded = false

    private func latestSample() -> TouchFrame {
        let frame = TCLatestFrame()
        return TouchFrame(sequence: frame.sequence, seconds: frame.seconds, contacts: Int(frame.contacts), finger: frame.finger, x: frame.x, y: frame.y)
    }

    private func releaseModifier() {
        held = false
        finishControl(linger: true, sample: latestSample())
        engine.reset()
        if continuation.edge == nil { stopTimer() }
    }

    private func finishControl(linger: Bool, sample: TouchFrame?) {
        let ending = control
        control = nil
        handsFree = false
        guard hudIsLoaded else { return }
        if !linger {
            continuation.cancel()
            hud.hide()
        } else if let ending, let sample {
            let delay = defaults.bool(forKey: "hideIndicator") ? 0 : indicatorLinger.seconds
            hud.hide(after: delay)
            if tap != nil {
                continuation.begin(edge: ending.zone, seconds: delay, now: TCMonotonicNow(), after: sample, requireLift: sample.contacts != 0)
            }
        }
    }

    private func tick() {
        if held && !modifier.matches(CGEventSource.flagsState(.hidSystemState)) { releaseModifier() }
        let sample = latestSample()
        let now = TCMonotonicNow()
        if !held && !handsFree {
            guard continuation.update(sample, now: now, edgeWidth: engine.edgeWidth) != nil else {
                if continuation.edge == nil { stopTimer() }
                return
            }
            handsFree = true
            engine.reset()
        }
        guard let effect = engine.update(sample, now: now) else { return }
        switch effect {
        case let .begin(edge):
            continuation.cancel()
            let wasHandsFree = handsFree
            control = ActiveControl(zone: edge)
            if control == nil {
                status = edge == .right ? "Current audio output has no adjustable volume" : "Built-in display brightness unavailable"
                finishControl(linger: false, sample: nil)
                _ = engine.cancelUntilLift()
                if wasHandsFree { stopTimer() }
            }
        case let .move(_, delta):
            if control?.move(delta) != true {
                status = "System control became unavailable; lift and try again"
                finishControl(linger: false, sample: nil)
                _ = engine.cancelUntilLift()
            }
        case .end:
            finishControl(linger: true, sample: sample)
        }
        if let control {
            status = readyStatus
            if !defaults.bool(forKey: "hideIndicator") {
                hudIsLoaded = true
                hud.show(edge: control.zone, level: control.level)
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if rawStarted && (tap == nil || tap.map { !CGEvent.tapIsEnabled(tap: $0) } == true) { recheckPermission() }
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
        let durationItem = NSMenuItem(title: "Keep indicator visible", action: nil, keyEquivalent: "")
        let durations = NSMenu()
        for duration in IndicatorLinger.allCases {
            let option = add(duration.title, #selector(changeLinger(_:)), to: durations)
            option.representedObject = duration.rawValue
            option.state = duration == indicatorLinger ? .on : .off
        }
        durationItem.submenu = durations
        menu.addItem(durationItem)
        add("Open at login", #selector(toggleLogin(_:)), to: menu).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        add("Input permission settings…", #selector(requestAccess(_:)), to: menu)
        add("Reconnect / recheck access", #selector(reconnect(_:)), to: menu)
        add("Permission status…", #selector(permissionStatus(_:)), to: menu)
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
        continuation.cancel()
        if hudIsLoaded { hud.hide() }
    }
    @objc private func changeLinger(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? Int, IndicatorLinger(rawValue: raw) != nil else { return }
        defaults.set(raw, forKey: "indicatorLinger")
        continuation.cancel()
        if control == nil && hudIsLoaded { hud.hide() }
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
    private var permissionPane: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3) {
            return "System & App Protection Override"
        }
        return version.majorVersion == 27 ? "Device Control and Data Access" : "Accessibility"
    }

    @objc private func requestAccess(_ sender: NSMenuItem) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let anchor: String
        if version.majorVersion >= 27 {
            anchor = version.majorVersion == 27 && version.minorVersion < 3 ? "?Privacy_Accessibility" : ""
        } else {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options) // The result does not wait for the prompt.
            anchor = "?Privacy_Accessibility"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security" + anchor) {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func reconnect(_ sender: NSMenuItem) {
        if rawStarted { recheckPermission() } else { refreshHardware() }
    }
    @objc private func permissionStatus(_ sender: NSMenuItem) {
        if rawStarted { recheckPermission() }
        let build = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let ax = AXIsProcessTrusted() ? "Yes" : "No"
        let eventFilter = tap == nil ? "Not available" : "Active"
        let trackpad = rawStarted ? "Detected" : "Not started"
        showAlert("Input permission status", "Version: \(build)\nAccessibility trust: \(ax)\nEvent filter: \(eventFilter)\nRaw trackpad: \(trackpad)\n\nApp: \(Bundle.main.bundlePath)\n\nSettings: Privacy & Security > \(permissionPane)")
    }
    @objc private func help(_ sender: NSMenuItem) {
        showAlert("Trackpad Controls", "Hold \(modifier.rawValue), then slide one finger on the far right for volume or far left for brightness. Up increases, down decreases. In full mode, a new same-edge slide can continue without the key while the bar lingers. In Basic mode, hold the key for every slide; the pointer is not frozen.\n\nFor pointer filtering, open System Settings > Privacy & Security > \(permissionPane). If a rebuilt local app needs access, add the installed copy using +, then use Reconnect / recheck access. If Fn opens a system feature, choose Option from Hold key. No touch or key data is stored or sent.")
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
