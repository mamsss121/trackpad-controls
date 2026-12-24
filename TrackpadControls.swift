import AppKit
import ApplicationServices
import ServiceManagement
import ScreenCaptureKit
import ImageIO
#if NATIVE_LIQUID_GLASS
import SwiftUI

@available(macOS 26.0, *)
private struct LiquidGlassSurface: View {
    let size: CGSize
    let clear: Bool

    // The level bar follows Apple's volume bar: clear glass with a slight dimming
    // so the white symbols stay readable over bright windows.
    private var glass: Glass { clear ? .clear.tint(.black.opacity(0.165)) : .regular }

    var body: some View {
        Color.clear
            .frame(width: size.width, height: size.height)
            .glassEffect(glass, in: Capsule())
            .environment(\.colorScheme, .dark)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}
#endif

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

private final class SegmentedMeterView: NSView {
    var level: Float = 0
    private let segmentCount = 16

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let height: CGFloat = 4
        let gap: CGFloat = 1
        guard bounds.width > CGFloat(segmentCount - 1) * gap else { return }
        let track = NSRect(x: 0, y: bounds.midY - height / 2, width: bounds.width, height: height)
        let segmentWidth = (track.width - CGFloat(segmentCount - 1) * gap) / CGFloat(segmentCount)
        let scaledLevel = CGFloat(level) * CGFloat(segmentCount)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: track, xRadius: height / 2, yRadius: height / 2).addClip()
        for index in 0..<segmentCount {
            let x = track.minX + CGFloat(index) * (segmentWidth + gap)
            let segment = NSRect(x: x, y: track.minY, width: segmentWidth, height: height)
            NSColor.white.withAlphaComponent(0.43).setFill()
            NSBezierPath(rect: segment).fill()
            let portion = min(1, max(0, scaledLevel - CGFloat(index)))
            if portion > 0 {
                NSColor.white.setFill()
                NSBezierPath(rect: NSRect(x: x, y: track.minY, width: segmentWidth * portion, height: height)).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

private enum HUDWindow {
    static func make(frame: NSRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    static func surface(frame: NSRect, clear: Bool = false) -> NSView {
        let surface = NSView(frame: frame)
        #if NATIVE_LIQUID_GLASS
        if #available(macOS 26.0, *) {
            // Keep AppKit's meter/guide and accessibility views above the material.
            let glass = NSHostingView(rootView: LiquidGlassSurface(size: frame.size, clear: clear))
            glass.frame = surface.bounds
            glass.autoresizingMask = [.width, .height]
            glass.sizingOptions = []
            surface.addSubview(glass)
            return surface
        }
        #endif
        // Keep the original rounded fill on older SDKs or macOS releases.
        surface.wantsLayer = true
        surface.layer?.cornerRadius = frame.height / 2
        surface.layer?.masksToBounds = true
        surface.layer?.backgroundColor = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 0.86).cgColor
        surface.layer?.borderColor = NSColor.white.withAlphaComponent(0.19).cgColor
        surface.layer?.borderWidth = 0.75
        return surface
    }

    static var materialDescription: String {
        #if NATIVE_LIQUID_GLASS
        if #available(macOS 26.0, *) { return "Apple Liquid Glass" }
        #endif
        return "Translucent (compatibility mode)"
    }

    static func show(_ panel: NSPanel, at height: CGFloat) {
        guard !panel.isVisible else { return }
        let builtIn = NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }
        guard let area = (builtIn ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2, y: area.minY + height))
        panel.orderFrontRegardless()
    }
}

private struct CommandZones: OptionSet {
    let rawValue: UInt8
    static let screenshot = Self(rawValue: 1)
    static let video = Self(rawValue: 2)
}

private final class ZoneMapView: NSView {
    private let sun = NSImageView()
    private let speaker = NSImageView()
    private var active: Edge?
    private let camera = NSImageView()
    private let seek = NSImageView()
    private var command: CommandGestures.Zone?
    private var marker: NSPoint?
    private let zones: CommandZones
    private var includesCommands: Bool { !zones.isEmpty }
    private let trackWidth: CGFloat = 72
    private let edgeWidth: CGFloat

    init(frame: NSRect, edgeWidth: Float, zones: CommandZones) {
        self.zones = zones
        self.edgeWidth = CGFloat(edgeWidth)
        super.init(frame: frame)
        for (icon, symbol, x) in [(sun, "sun.max.fill", 10.0), (speaker, "speaker.wave.2.fill", 104.0)] {
            icon.frame = NSRect(x: x, y: frame.midY - 8, width: 16, height: 16)
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
            icon.setAccessibilityElement(false)
            addSubview(icon)
        }
        if includesCommands {
            for (zone, icon, symbol, y) in [(CommandZones.screenshot, camera, "camera", 42.0), (.video, seek, "arrow.left.and.right", 1.0)] where zones.contains(zone) {
                icon.frame = NSRect(x: 57, y: y, width: 16, height: 9)
                icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 9, weight: .medium))
                icon.setAccessibilityElement(false)
                addSubview(icon)
            }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        var label = "Trackpad zones: brightness left, volume right"
        if zones.contains(.screenshot) { label += ", screenshot top" }
        if zones.contains(.video) { label += ", video seek bottom" }
        setAccessibilityLabel(label)
        updateIcons()
    }

    required init?(coder: NSCoder) { nil }

    func update(active: Edge?, command: CommandGestures.Zone?, touch: NSPoint?) {
        let nextMarker = touch.map {
            NSPoint(x: ($0.x * trackWidth).rounded(), y: includesCommands ? ($0.y * 30).rounded() : 7)
        }
        guard self.active != active || self.command != command || marker != nextMarker else { return }
        if self.active != active || self.command != command {
            self.active = active
            self.command = command
            let label = active.map { $0 == .left ? "Brightness active" : "Volume active" }
                ?? command.map { $0 == .screenshot ? "Screenshot zone" : "Video seek zone" }
            setAccessibilityValue(label ?? "")
            updateIcons()
        }
        marker = nextMarker
        needsDisplay = true
    }

    private func updateIcons() {
        sun.contentTintColor = NSColor.white.withAlphaComponent(active == .left ? 1 : 0.68)
        speaker.contentTintColor = NSColor.white.withAlphaComponent(active == .right ? 1 : 0.68)
        camera.contentTintColor = NSColor.white.withAlphaComponent(command == .screenshot ? 1 : 0.68)
        seek.contentTintColor = NSColor.white.withAlphaComponent(command == .video ? 1 : 0.68)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let track = NSRect(x: 29, y: includesCommands ? 11 : 7, width: trackWidth, height: includesCommands ? 30 : 14)
        let outline = NSBezierPath(roundedRect: track, xRadius: 3.5, yRadius: 3.5)
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        let width = track.width * edgeWidth
        for (edge, x) in [(Edge.left, track.minX), (Edge.right, track.maxX - width)] {
            NSColor.white.withAlphaComponent(active == edge ? 0.74 : 0.24).setFill()
            NSBezierPath(rect: NSRect(x: x, y: track.minY, width: width, height: track.height)).fill()
        }
        if includesCommands {
            let height = track.height * CGFloat(CommandGestures.edgeHeight)
            for (zone, y) in [(CommandGestures.Zone.screenshot, track.maxY - height), (.video, track.minY)]
                where zones.contains(zone == .screenshot ? .screenshot : .video) {
                NSColor.white.withAlphaComponent(command == zone ? 0.74 : 0.24).setFill()
                NSBezierPath(rect: NSRect(x: track.minX + width, y: y, width: track.width - 2 * width, height: height)).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.48).setStroke()
        outline.lineWidth = 0.75
        outline.stroke()
        if let marker {
            let x = min(track.maxX - 2.75, max(track.minX + 2.75, track.minX + marker.x))
            let y = min(track.maxY - 2.75, max(track.minY + 2.75, track.minY + marker.y))
            let dot = NSBezierPath(ovalIn: NSRect(x: x - 2.4, y: y - 2.4, width: 4.8, height: 4.8))
            NSColor.black.withAlphaComponent(0.72).setStroke()
            dot.lineWidth = 1
            dot.stroke()
            NSColor.white.setFill()
            dot.fill()
        }
    }
}

private final class ZoneMap {
    private let panel: NSPanel
    private let view: ZoneMapView

    let zones: CommandZones

    init(edgeWidth: Float, zones: CommandZones) {
        self.zones = zones
        let frame = NSRect(x: 0, y: 0, width: 130, height: zones.isEmpty ? 28 : 52)
        panel = HUDWindow.make(frame: frame)
        let surface = HUDWindow.surface(frame: frame)
        view = ZoneMapView(frame: frame, edgeWidth: edgeWidth, zones: zones)
        surface.addSubview(view)
        panel.contentView = surface
    }

    func show(active: Edge?, command: CommandGestures.Zone?, touch: NSPoint?) {
        view.update(active: active, command: command, touch: touch)
        HUDWindow.show(panel, at: 66 - panel.frame.height)
    }

    func hide() { panel.orderOut(nil) }
}

private final class ZoneIndicator {
    private let panel: NSPanel
    private let meter: SegmentedMeterView
    private let icon = NSImageView()
    private var hideTimer: Timer?
    private var lastEdge: Edge?
    private var lastSymbol = ""

    init() {
        let frame = NSRect(x: 0, y: 0, width: 308, height: 64)
        meter = SegmentedMeterView(frame: NSRect(x: 62.5, y: 0, width: 214, height: frame.height))
        panel = HUDWindow.make(frame: frame)
        let surface = HUDWindow.surface(frame: frame, clear: true)

        icon.imageScaling = .scaleNone
        icon.contentTintColor = .white
        icon.setAccessibilityElement(false)
        meter.setAccessibilityElement(true)
        meter.setAccessibilityRole(.levelIndicator)
        meter.setAccessibilityMinValue(0)
        meter.setAccessibilityMaxValue(100)
        surface.addSubview(icon)
        surface.addSubview(meter)
        panel.contentView = surface
    }

    func show(edge: Edge, level: Float) {
        hideTimer?.invalidate()
        hideTimer = nil
        if lastEdge != edge {
            let isVolume = edge == .right
            meter.setAccessibilityLabel(isVolume ? "Volume" : "Brightness")
            icon.frame = NSRect(x: isVolume ? 16.5 : 14.75, y: 0, width: 43, height: panel.frame.height)
            lastEdge = edge
        }
        let level = adjustedLevel(level, delta: 0)
        updateIcon(isVolume: edge == .right, level: level)
        meter.level = level
        meter.setAccessibilityValue(Int((level * 100).rounded()))
        meter.needsDisplay = true
        HUDWindow.show(panel, at: 76)
    }

    private func updateIcon(isVolume: Bool, level: Float) {
        // The speaker's waves follow the level; the variable symbol keeps it from shifting.
        let waves = level <= 0 ? 0 : min(3, Int(level * 3) + 1)
        let name = !isVolume ? "sun.max.fill" : (waves == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill")
        let symbol = isVolume ? "\(name)-\(waves)" : name
        guard symbol != lastSymbol else { return }
        lastSymbol = symbol
        let value = isVolume ? Double(waves) / 3 : 1
        icon.image = NSImage(systemSymbolName: name, variableValue: value, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 25, weight: .medium))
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
    }
}

private enum CommandOutput {
    // Virtual keys use Apple's keyboard positions, with no play/pause key.
    private static let eventTag: Int64 = 0x5443434d44
    private static let browsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser"
    ]

    static func isOwnEvent(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == eventTag &&
            event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(ProcessInfo.processInfo.processIdentifier)
    }

    static func screenshot() -> Bool {
        post(key: 20, flags: [.maskCommand, .maskShift], pid: nil) // Command-Shift-3
    }

    /// Chromium browsers build their page accessibility tree only after a client
    /// reads the application's role. Ask early, off the main thread, so the page
    /// is ready by the time a slide needs it.
    static func prepareSeek() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundle = app.bundleIdentifier, browsers.contains(bundle) else { return }
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            let browser = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(browser, 0.5)
            _ = read(browser, kAXRoleAttribute)
        }
    }

    /// Returns nil after sending a seek, or a short reason why nothing was sent.
    static func seek(forward: Bool) -> String? {
        guard CGPreflightPostEventAccess() else { return "keyboard shortcut access is missing" }
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundle = app.bundleIdentifier, browsers.contains(bundle) else {
            return "bring Safari, Chrome, Edge or Brave to the front"
        }
        let site: VideoSite
        switch focusedVideoSite(pid: app.processIdentifier) {
        case let .site(found): site = found
        case let .unavailable(reason): return reason
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return "the front app changed" }
        // YouTube documents J/L (10 seconds); Netflix documents left/right arrows (10 seconds).
        let key: CGKeyCode = site == .youtube ? (forward ? 37 : 38) : (forward ? 124 : 123)
        return post(key: key, flags: [], pid: app.processIdentifier) ? nil : "macOS did not accept the shortcut"
    }

    private static func post(key: CGKeyCode, flags: CGEventFlags, pid: pid_t?) -> Bool {
        guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .privateState),
              let press = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let release = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
        for event in [press, release] {
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: eventTag)
            if let pid { event.postToPid(pid) } else { event.post(tap: .cghidEventTap) }
        }
        return true
    }

    private static func read(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func asElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private enum PageCheck { case site(VideoSite), unavailable(String) }

    private static func focusedVideoSite(pid: pid_t) -> PageCheck {
        // Elements other than the application use the process-wide timeout.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.15)
        let browser = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(browser, 0.15)
        _ = read(browser, kAXRoleAttribute) // Also wakes Chromium's page tree; see prepareSeek().
        guard var element = asElement(read(browser, kAXFocusedUIElementAttribute)) else {
            return .unavailable("click the video, then try again")
        }
        // Read only the focused tree. Never read toolbar text, page contents, or
        // a tab list, and never send a shortcut to an unknown focused element.
        // Player pages nest deeply, so bound the walk by time as well as depth:
        // this runs on the main thread, which also services the event filter.
        let deadline = TCMonotonicNow() + 0.25
        for _ in 0..<80 {
            guard TCMonotonicNow() < deadline else { return .unavailable("the browser was slow to answer; try again") }
            guard let role = read(element, kAXRoleAttribute) as? String else { break }
            let subrole = read(element, kAXSubroleAttribute) as? String
            var selectedTextSettable: DarwinBoolean = false
            if ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) ||
                subrole == "AXSearchField" || subrole == "AXSecureTextField" ||
                (AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &selectedTextSettable) == .success &&
                    selectedTextSettable.boolValue) {
                return .unavailable("a text field is focused; click the video")
            }
            if role == "AXWebArea" {
                let raw = read(element, kAXURLAttribute) ?? read(element, kAXDocumentAttribute)
                guard let url = (raw as? URL) ?? (raw as? String).flatMap(URL.init(string:)) else {
                    return .unavailable("the browser did not share the page address")
                }
                return VideoSite(url: url).map(PageCheck.site) ?? .unavailable("open a YouTube video or Netflix title")
            }
            guard let parent = asElement(read(element, kAXParentAttribute)) else { break }
            element = parent
        }
        return .unavailable("the page is not visible yet; click the video and try again")
    }
}

private enum ScreenRecordingScreenshot {
    enum CaptureError: Error { case permission, noDisplay, failedToSave, nativePreviewFailed }

    @MainActor static func showNativePreview() async throws {
        // Only run after this app already has the opt-in Screen Recording grant.
        // Apple's -u requests the real post-capture UI; do not pick a filename
        // or touch system screenshot defaults. Run the fixed tool, no shell.
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permission }
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture", isDirectory: false)
        capture.arguments = ["-u"]
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            capture.terminationHandler = { process in
                if process.terminationReason == .exit && process.terminationStatus == 0 {
                    done.resume()
                } else {
                    done.resume(throwing: CaptureError.nativePreviewFailed)
                }
            }
            do {
                try capture.run()
            } catch {
                capture.terminationHandler = nil
                done.resume(throwing: error)
            }
        }
    }

    @MainActor static func saveBuiltInDisplay() async throws {
        // Capture only on a deliberate gesture and only with an existing grant.
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permission }
        let content = try await SCShareableContent.current
        guard let display = content.displays.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 })
            ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { throw CaptureError.noDisplay }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = CGDisplayPixelsWide(display.displayID)
        configuration.height = CGDisplayPixelsHigh(display.displayID)
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let desktop = try FileManager.default.url(for: .desktopDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let unique = UUID().uuidString.prefix(6)
        let target = desktop.appendingPathComponent("Trackpad Screenshot \(format.string(from: Date()))-\(unique).png")
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw CaptureError.failedToSave
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CaptureError.failedToSave }
        try (data as Data).write(to: target, options: [.atomic])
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
    private var zoneMap: ZoneMap?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var tapDetail = "Not attempted"
    private var timer: Timer?
    private var modifierWatch: Timer?
    private var basicModifier = ModifierLatch(initiallyDown: false)
    private var rawStarted = false
    private var engine = EdgeEngine()
    private var commands = CommandGestures()
    private var commandZones: CommandZones = []
    private var screenshotBusy = false
    private var lastSeek = "Not tried yet"
    /// Set when the hold key is released just before a screenshot finger lifts.
    private var lateLiftDeadline: Double?
    /// Keeps the map out of a screenshot that macOS is still taking.
    private var mapHiddenUntil = 0.0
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

    private static func statusIcon() -> NSImage {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let shape = NSBezierPath()
            shape.lineWidth = 1.5
            shape.lineCapStyle = .round
            // Match the app mark in monochrome: two open shoulders and edge rails.
            shape.move(to: NSPoint(x: 2.7, y: 11.5))
            shape.curve(to: NSPoint(x: 5.5, y: 14.5), controlPoint1: NSPoint(x: 2.7, y: 13.3), controlPoint2: NSPoint(x: 3.9, y: 14.5))
            shape.line(to: NSPoint(x: 12.5, y: 14.5))
            shape.curve(to: NSPoint(x: 15.3, y: 11.5), controlPoint1: NSPoint(x: 14.1, y: 14.5), controlPoint2: NSPoint(x: 15.3, y: 13.3))
            shape.move(to: NSPoint(x: 2.7, y: 6.5))
            shape.curve(to: NSPoint(x: 5.5, y: 3.5), controlPoint1: NSPoint(x: 2.7, y: 4.7), controlPoint2: NSPoint(x: 3.9, y: 3.5))
            shape.line(to: NSPoint(x: 12.5, y: 3.5))
            shape.curve(to: NSPoint(x: 15.3, y: 6.5), controlPoint1: NSPoint(x: 14.1, y: 3.5), controlPoint2: NSPoint(x: 15.3, y: 4.7))
            shape.move(to: NSPoint(x: 2.7, y: 8.6))
            shape.line(to: NSPoint(x: 2.7, y: 9.4))
            shape.move(to: NSPoint(x: 15.3, y: 8.6))
            shape.line(to: NSPoint(x: 15.3, y: 9.4))
            shape.stroke()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "Trackpad Controls"
        return icon
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.image = Self.statusIcon()
        item.button?.setAccessibilityLabel("Trackpad Controls")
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
            tapDetail = "macOS disabled the event filter"
            disarm(linger: false)
            removeEventTap()
        }
        if tap == nil { installEventTapIfAllowed() }
        status = readyStatus
        if tap == nil { startModifierWatch() }
    }

    private func installEventTapIfAllowed() {
        let mask = Self.captureEvents.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let candidate = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, ref in
                guard let ref else { return Unmanaged.passUnretained(event) }
                let owner = Unmanaged<Controller>.fromOpaque(ref).takeUnretainedValue()
                return owner.handleEvent(type, event: event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            tapDetail = "macOS did not create the event filter"
            return
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, candidate, 0) else {
            tapDetail = "Created, but the event loop source failed"
            CFMachPortInvalidate(candidate)
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: candidate, enable: true)
        let failure: String?
        if !CGEvent.tapIsEnabled(tap: candidate) {
            failure = "Created, but macOS would not enable it"
        } else if let actual = Self.installedTapMask() {
            let missing = Self.captureEvents.filter { actual & (CGEventMask(1) << $0.rawValue) == 0 }
            let names: [CGEventType: String] = [.flagsChanged: "modifier flags", .keyDown: "key-down",
                .mouseMoved: "pointer movement", .leftMouseDown: "left click", .rightMouseDown: "right click",
                .otherMouseDown: "other click", .scrollWheel: "scroll"]
            failure = missing.isEmpty ? nil : "Created, but missing: " + missing.compactMap { names[$0] }.joined(separator: ", ")
        } else {
            failure = "Created, but its event mask could not be verified"
        }
        if let failure {
            tapDetail = failure
            CGEvent.tapEnable(tap: candidate, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(candidate)
            return
        }
        modifierWatch?.invalidate()
        modifierWatch = nil
        disarm(linger: false)
        tap = candidate
        tapSource = source
        tapDetail = "Active (all required events)"
    }

    private static func installedTapMask() -> CGEventMask? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0, count < 512 else { return nil }
        let info = UnsafeMutablePointer<CGEventTapInformation>.allocate(capacity: Int(count))
        defer { info.deallocate() }
        let capacity = count
        guard CGGetEventTapList(capacity, info, &count) == .success else { return nil }
        let pid = ProcessInfo.processInfo.processIdentifier
        return UnsafeBufferPointer(start: info, count: Int(min(count, capacity))).first {
            $0.tappingProcess == pid && $0.tapPoint == .cgSessionEventTap && $0.options == .defaultTap
        }?.eventsOfInterest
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
        tapDetail = "Not attempted"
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
        if CommandOutput.isOwnEvent(event) { return Unmanaged.passUnretained(event) }
        // Event categories and modifier flags only: no key codes, text or scroll values.
        if type == .keyDown || type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown || type == .scrollWheel {
            if held || handsFree || continuation.edge != nil || lateLiftDeadline != nil { disarm(linger: false) }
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
        lateLiftDeadline = nil
        commandZones = []
        let canPost = CGPreflightPostEventAccess()
        if canPost || screenFallbackAuthorized { commandZones.insert(.screenshot) }
        if tap != nil && canPost {
            commandZones.insert(.video)
            CommandOutput.prepareSeek()
        }
        commands.arm(after: latestSample())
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
        lateLiftDeadline = nil
        commandZones = []
        held = false
        handsFree = false
        zoneMap?.hide()
        finishControl(linger: linger, sample: nil)
        engine.reset()
    }

    private var hudIsLoaded = false

    private func latestSample() -> TouchFrame {
        let frame = TCLatestFrame()
        return TouchFrame(sequence: frame.sequence, seconds: frame.seconds, contacts: Int(frame.contacts), finger: frame.finger, x: frame.x, y: frame.y)
    }

    private func releaseModifier() {
        // People often let go of the key and the trackpad together. Give a finger
        // that is already resting on the screenshot edge a moment to lift.
        lateLiftDeadline = commands.activeZone == .screenshot ? TCMonotonicNow() + CommandGestures.lateLift : nil
        commandZones = []
        held = false
        zoneMap?.hide()
        finishControl(linger: true, sample: latestSample())
        engine.reset()
        if continuation.edge == nil && lateLiftDeadline == nil { stopTimer() }
    }

    private func finishLateLift(_ sample: TouchFrame, now: Double, deadline: Double) {
        if now <= deadline {
            let result = commands.update(sample, now: now, sideWidth: engine.edgeWidth, maxAge: engine.maxFrameAge)
            if result.effect == .screenshot { takeScreenshot(); return }
            if commands.activeZone == .screenshot { return }
        }
        lateLiftDeadline = nil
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
        // Update after the engine processes this sample so the highlight only
        // shows a zone that actually engaged. The dot also shows a missed edge.
        defer {
            if held && now >= mapHiddenUntil && !defaults.bool(forKey: "hideIndicator") {
                if zoneMap?.zones != commandZones {
                    zoneMap?.hide()
                    zoneMap = ZoneMap(edgeWidth: engine.edgeWidth, zones: commandZones)
                }
                let age = now - sample.seconds
                let touch = sample.contacts == 1 && age >= -0.02 && age <= engine.maxFrameAge &&
                    (0...1).contains(sample.x) && (0...1).contains(sample.y)
                    ? NSPoint(x: CGFloat(sample.x), y: CGFloat(sample.y)) : nil
                zoneMap?.show(active: control?.zone, command: commandZones.isEmpty ? nil : commands.activeZone, touch: touch)
            }
        }
        if !held, let deadline = lateLiftDeadline {
            finishLateLift(sample, now: now, deadline: deadline)
            return
        }
        if !held && !handsFree {
            guard continuation.update(sample, now: now, edgeWidth: engine.edgeWidth) != nil else {
                if continuation.edge == nil { stopTimer() }
                return
            }
            handsFree = true
            engine.reset()
        }
        if held && !commandZones.isEmpty {
            let result = commands.update(sample, now: now, sideWidth: engine.edgeWidth, maxAge: engine.maxFrameAge,
                allowScreenshot: commandZones.contains(.screenshot), allowVideo: commandZones.contains(.video))
            if let effect = result.effect {
                switch effect {
                case .screenshot:
                    takeScreenshot()
                case let .seek(forward):
                    let failure = CommandOutput.seek(forward: forward)
                    lastSeek = failure ?? "Sent"
                    status = failure.map { "Video seek: \($0)" } ?? readyStatus
                }
            }
            if result.consumed { return }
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

    private var directScreenSave: Bool { defaults.bool(forKey: "saveScreenRecordingScreenshotsDirectly") }

    private var screenFallbackAuthorized: Bool {
        defaults.bool(forKey: "allowScreenRecordingScreenshots") && CGPreflightScreenCaptureAccess()
    }

    private func finishScreenshot() {
        screenshotBusy = false
        // Still holding the key: get ready for another gesture without a new press.
        guard enabled, rawStarted, !slept, !held, !handsFree, !gestureInhibited,
              modifier.matches(CGEventSource.flagsState(.hidSystemState)) else { return }
        arm()
    }

    private func takeScreenshot() {
        guard !screenshotBusy else { return }
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        disarm(linger: false) // Don't capture the trackpad map or a lingering meter.
        screenshotBusy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            guard self.enabled, self.rawStarted,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == frontmostPID else {
                self.finishScreenshot()
                return
            }
            if CommandOutput.screenshot() {
                self.mapHiddenUntil = TCMonotonicNow() + 0.7
                self.finishScreenshot()
            } else if self.screenFallbackAuthorized {
                Task { @MainActor in
                    defer { self.finishScreenshot() }
                    do {
                        if self.directScreenSave {
                            try await ScreenRecordingScreenshot.saveBuiltInDisplay()
                            self.status = "Screenshot saved to Desktop"
                        } else {
                            try await ScreenRecordingScreenshot.showNativePreview()
                            self.status = self.readyStatus
                        }
                    } catch {
                        self.status = self.directScreenSave
                            ? "Could not save screenshot; check Screen Recording and Desktop access"
                            : "macOS screenshot preview was unavailable; direct save is optional in the menu"
                    }
                }
            } else {
                self.finishScreenshot()
                self.status = "Screenshot needs keyboard shortcut access or Screen Recording"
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
        add(AXIsProcessTrusted() ? "Input permission settings…" : "Input permission settings (access missing)…",
            #selector(requestAccess(_:)), to: menu)
        if !CGPreflightPostEventAccess() {
            add("Request keyboard shortcut access…", #selector(requestPostAccess(_:)), to: menu)
        }
        // The saved choice is not a grant: a mixed mark means macOS is refusing access.
        let fallbackChosen = defaults.bool(forKey: "allowScreenRecordingScreenshots")
        let fallbackBlocked = fallbackChosen && !CGPreflightScreenCaptureAccess()
        add(fallbackBlocked ? "Screenshot via Screen Recording (access missing)…" : "Screenshot via Screen Recording…",
            #selector(toggleScreenFallback(_:)), to: menu).state = fallbackBlocked ? .mixed : (fallbackChosen ? .on : .off)
        if defaults.bool(forKey: "allowScreenRecordingScreenshots") && !CGPreflightPostEventAccess() {
            add("Save Screen Recording screenshots directly", #selector(toggleDirectScreenSave(_:)), to: menu).state =
                directScreenSave ? .on : .off
        }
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
        zoneMap?.hide()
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
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options) // Only this menu action prompts; macOS decides whether to grant.
        }
        let anchor = version.majorVersion >= 27 ? "" : "?Privacy_Accessibility"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security" + anchor) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func requestPostAccess(_ sender: NSMenuItem) {
        // Only this explicit menu action requests permission to post events.
        _ = CGRequestPostEventAccess()
        recheckPermission()
    }

    @objc private func toggleScreenFallback(_ sender: NSMenuItem) {
        let key = "allowScreenRecordingScreenshots"
        if defaults.bool(forKey: key) {
            if CGPreflightScreenCaptureAccess() {
                defaults.set(false, forKey: key)
            } else {
                repairScreenAccess(key: key)
            }
            return
        }
        let alert = NSAlert()
        alert.messageText = "Allow screenshots without keyboard access?"
        alert.informativeText = "When you use the top-edge gesture, Trackpad Controls can ask macOS to take a screenshot and show its draggable thumbnail. You can choose to save a PNG directly to Desktop instead. It does not record video or audio or upload screenshots. macOS will ask separately for Screen Recording access."
        alert.addButton(withTitle: "Request Screen Recording")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        defaults.set(true, forKey: key)
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
    }

    private func repairScreenAccess(key: String) {
        let alert = NSAlert()
        alert.messageText = "macOS is not allowing Screen Recording"
        alert.informativeText = "Screenshots through Screen Recording are on here, but macOS is refusing access to this copy of the app. If Trackpad Controls already looks enabled in System Settings, that entry may belong to an older build: remove it with −, then add this copy again with +. Quit and reopen Trackpad Controls afterwards.\n\nApp: \(Bundle.main.bundlePath)"
        alert.addButton(withTitle: "Request Again")
        alert.addButton(withTitle: "Turn Off")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            // macOS may not prompt again if it holds an old entry, so open Settings too.
            guard !CGRequestScreenCaptureAccess() else { return }
            let anchor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "" : "?Privacy_ScreenCapture"
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security" + anchor) {
                NSWorkspace.shared.open(url)
            }
        case .alertSecondButtonReturn:
            defaults.set(false, forKey: key)
        default:
            break
        }
    }

    @objc private func toggleDirectScreenSave(_ sender: NSMenuItem) {
        defaults.set(!directScreenSave, forKey: "saveScreenRecordingScreenshotsDirectly")
    }

    @objc private func reconnect(_ sender: NSMenuItem) {
        if rawStarted { recheckPermission() } else { refreshHardware() }
    }
    @objc private func permissionStatus(_ sender: NSMenuItem) {
        if rawStarted { recheckPermission() }
        let build = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let yesNo: (Bool) -> String = { $0 ? "Yes" : "No" }
        let canPost = CGPreflightPostEventAccess()
        let screenshot = canPost ? "macOS shortcut" : (screenFallbackAuthorized
            ? (directScreenSave ? "Screen Recording (Desktop PNG)" : "Screen Recording (native thumbnail)") : "Unavailable")
        showAlert("Input permission status", """
            Version: \(build) · \(ProcessInfo.processInfo.operatingSystemVersionString)
            Accessibility trust: \(yesNo(AXIsProcessTrusted()))
            Input Monitoring: \(yesNo(CGPreflightListenEventAccess()))
            Post keyboard shortcuts: \(yesNo(canPost))
            Event filter: \(tapDetail)
            Screen Recording: \(yesNo(CGPreflightScreenCaptureAccess()))
            Screenshot: \(screenshot)
            Video seek: \(tap != nil && canPost ? "Available in a supported focused browser" : "Unavailable")
            Last video slide: \(lastSeek)
            Raw trackpad: \(rawStarted ? "Detected" : "Not started")
            HUD material: \(HUDWindow.materialDescription)

            App: \(Bundle.main.bundlePath)
            Settings: Privacy & Security > \(permissionPane)
            """)
    }
    @objc private func help(_ sender: NSMenuItem) {
        showAlert("Trackpad Controls", "Hold \(modifier.rawValue), then slide one finger on the far right for volume or far left for brightness. The small trackpad map marks the edges and shows your finger while the key is held. Up increases, down decreases. In full mode, a new same-edge slide can continue without the key while the bar lingers. In full mode, touch and release at the top center for a screenshot, or slide horizontally along the bottom edge with a YouTube or Netflix video focused. In Basic mode, only the side controls work and the pointer is not frozen.\n\nFor full input access, open System Settings > Privacy & Security > \(permissionPane). If a rebuilt local app needs access, add the installed copy using +, then use Reconnect / recheck access. If Fn opens a system feature, choose Option from Hold key. No touch or key data is stored or sent.")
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
