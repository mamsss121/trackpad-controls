import Foundation

struct TouchFrame {
    let sequence: UInt64
    let seconds: Double
    let contacts: Int
    let finger: Int32
    let x: Float
    let y: Float
}

enum Edge: Equatable {
    case left, right
}

enum EdgeEffect: Equatable {
    case begin(Edge)
    case move(Edge, Float)
    case end
}

/// Pure gesture policy. A gesture locks to its starting edge and finger until lift.
/// Output deltas are relative: landing on the trackpad never jumps the current level.
struct EdgeEngine {
    var edgeWidth: Float = 0.14
    var gain: Float = 1.35
    var maxFrameAge = 0.16
    private(set) var activeEdge: Edge?
    private var activeFinger: Int32?
    private var lastY: Float = 0
    private var lastSequence: UInt64 = 0
    private var waitForLift = false

    mutating func reset() {
        activeEdge = nil
        activeFinger = nil
        lastSequence = 0
        waitForLift = false
    }

    mutating func update(_ frame: TouchFrame, now: Double) -> EdgeEffect? {
        if !now.isFinite || !frame.seconds.isFinite || now < frame.seconds - 0.02 || now - frame.seconds > maxFrameAge {
            // Never keep a device captured when raw frames stop arriving.
            let wasActive = activeEdge != nil
            activeEdge = nil
            activeFinger = nil
            waitForLift = wasActive || waitForLift
            return wasActive ? .end : nil
        }
        guard frame.sequence != lastSequence else { return nil }
        lastSequence = frame.sequence
        guard frame.contacts > 0 else {
            let wasActive = activeEdge != nil
            activeEdge = nil
            activeFinger = nil
            waitForLift = false
            return wasActive ? .end : nil
        }
        guard !waitForLift else { return nil }
        guard frame.contacts == 1, frame.x.isFinite, frame.y.isFinite,
              (0...1).contains(frame.x), (0...1).contains(frame.y),
              activeFinger == nil || activeFinger == frame.finger else {
            return cancelUntilLift()
        }
        if let edge = activeEdge {
            let travel = frame.y - lastY
            // Keep tiny jitter from writing device settings; accumulate it against lastY.
            guard abs(travel) >= 0.003 else { return nil }
            lastY = frame.y
            return .move(edge, travel * gain)
        }
        let edge: Edge
        if frame.x <= edgeWidth { edge = .left }
        else if frame.x >= 1 - edgeWidth { edge = .right }
        else { return cancelUntilLift() }
        activeEdge = edge
        activeFinger = frame.finger
        lastY = frame.y
        return .begin(edge)
    }

    mutating func cancelUntilLift() -> EdgeEffect? {
        let wasActive = activeEdge != nil
        activeEdge = nil
        activeFinger = nil
        waitForLift = true
        return wasActive ? .end : nil
    }
}

func adjustedLevel(_ current: Float, delta: Float, floor: Float = 0) -> Float {
    min(1, max(floor, current + delta))
}

/// A short, same-edge follow-up without the modifier. A fresh, deliberate
/// vertical drag is required so ordinary pointing does not change a setting.
struct EdgeContinuation {
    private(set) var edge: Edge?
    private var deadline = 0.0
    private var lastSequence: UInt64 = 0
    private var waitingForLift = false
    private var candidate: TouchFrame?

    mutating func begin(edge: Edge, seconds: Double, now: Double, after frame: TouchFrame, requireLift: Bool) {
        cancel()
        guard seconds > 0 else { return }
        self.edge = edge
        deadline = now + seconds
        lastSequence = frame.sequence
        waitingForLift = requireLift
    }

    mutating func cancel() {
        edge = nil
        candidate = nil
        waitingForLift = false
    }

    mutating func update(_ frame: TouchFrame, now: Double, edgeWidth: Float) -> Edge? {
        guard let edge else { return nil }
        guard now < deadline else { cancel(); return nil }
        guard frame.sequence != lastSequence, now >= frame.seconds - 0.02,
              now - frame.seconds <= 0.16 else { return nil }
        lastSequence = frame.sequence
        if frame.contacts == 0 {
            waitingForLift = false
            candidate = nil
            return nil
        }
        guard frame.contacts == 1 else { cancel(); return nil }
        guard !waitingForLift else { return nil }
        guard (0...1).contains(frame.x), (0...1).contains(frame.y),
              (edge == .left ? frame.x <= edgeWidth : frame.x >= 1 - edgeWidth) else { cancel(); return nil }
        guard let first = candidate else { candidate = frame; return nil }
        guard first.finger == frame.finger else { cancel(); return nil }
        let horizontal = abs(frame.x - first.x)
        let vertical = abs(frame.y - first.y)
        if horizontal > 0.03 && horizontal >= vertical { cancel(); return nil }
        guard vertical >= 0.018, vertical >= 1.5 * horizontal else { return nil }
        cancel()
        return edge
    }
}

/// Basic mode only arms on a fresh modifier press, not a key already down on launch.
struct ModifierLatch {
    enum Change { case pressed, released, unchanged }
    private var wasDown: Bool
    init(initiallyDown: Bool) { wasDown = initiallyDown }
    mutating func update(isDown: Bool) -> Change {
        guard isDown != wasDown else { return .unchanged }
        wasDown = isDown
        return isDown ? .pressed : .released
    }
}

/// Additional commands are start-zone locked. Side edges always win in corners.
struct CommandGestures {
    enum Zone: Equatable { case screenshot, video }
    enum Effect: Equatable { case screenshot, seek(forward: Bool) }
    private enum Route { case idle, side, blocked, capture, seek }
    private var route = Route.idle
    private var origin: TouchFrame?
    private var stepX: Float = 0
    private var lastStep = -Double.infinity
    private var lastSequence: UInt64 = 0
    static let edgeHeight: Float = 0.16
    /// How long a screenshot finger may rest. Shorter contacts are brushes.
    static let captureRest = 0.10...1.0
    /// How long after the hold key is released a resting finger may still lift.
    static let lateLift = 0.25

    var activeZone: Zone? {
        switch route {
        case .capture: return .screenshot
        case .seek: return .video
        default: return nil
        }
    }

    mutating func arm(after frame: TouchFrame) {
        self = CommandGestures()
        lastSequence = frame.sequence
        // A contact already down when the key was pressed can still start the
        // existing side controls, but cannot become a screenshot or video drag.
        if frame.contacts != 0 { route = .side }
    }

    mutating func update(_ frame: TouchFrame, now: Double, sideWidth: Float, maxAge: Double,
                         allowScreenshot: Bool = true, allowVideo: Bool = true) -> (consumed: Bool, effect: Effect?) {
        let wasCommand = route == .capture || route == .seek || route == .blocked
        let age = now - frame.seconds
        guard age.isFinite, age >= -0.02, age <= maxAge else {
            if wasCommand { route = .blocked }
            return (wasCommand, nil)
        }
        guard frame.sequence != lastSequence else { return (wasCommand, nil) }
        lastSequence = frame.sequence
        if frame.contacts == 0 {
            let duration = frame.seconds - (origin?.seconds ?? frame.seconds)
            let capture = route == .capture && Self.captureRest.contains(duration)
            route = .idle
            origin = nil
            return (wasCommand, capture ? .screenshot : nil)
        }
        if route == .side { return (false, nil) }
        if route == .blocked { return (true, nil) }
        guard frame.contacts == 1, (0...1).contains(frame.x), (0...1).contains(frame.y) else {
            // If the side engine saw an invalid start, pass it the lift as well.
            route = wasCommand ? .blocked : .side
            return (wasCommand, nil)
        }
        if route == .idle {
            if frame.x <= sideWidth || frame.x >= 1 - sideWidth {
                route = .side
            } else if allowScreenshot && frame.y >= 1 - Self.edgeHeight {
                route = .capture
            } else if allowVideo && frame.y <= Self.edgeHeight {
                route = .seek
            } else {
                route = .side
            }
            if route == .side { return (false, nil) }
            origin = frame
            stepX = frame.x
            lastStep = -Double.infinity
            return (true, nil)
        }
        guard let origin, origin.finger == frame.finger else {
            route = .blocked
            return (true, nil)
        }
        if route == .capture {
            if abs(frame.x - origin.x) > 0.04 || abs(frame.y - origin.y) > 0.04 || frame.seconds - origin.seconds > Self.captureRest.upperBound {
                route = .blocked
            }
            return (true, nil)
        }
        guard abs(frame.y - origin.y) <= 0.08 else {
            route = .blocked
            return (true, nil)
        }
        let dx = frame.x - stepX
        guard abs(dx) >= 0.115, now - lastStep >= 0.17 else { return (true, nil) }
        stepX = frame.x
        lastStep = now
        return (true, .seek(forward: dx > 0))
    }
}

enum VideoSite: Equatable {
    case youtube, netflix

    init?(url: URL) {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.port == nil || url.port == 443 else { return nil }
        switch host {
        case "youtube.com", "www.youtube.com":
            guard url.path == "/watch", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  items.contains(where: { $0.name == "v" && !($0.value ?? "").isEmpty }) else { return nil }
            self = .youtube
        case "netflix.com", "www.netflix.com":
            let parts = url.path.split(separator: "/")
            guard parts.count == 2, parts[0] == "watch", !parts[1].isEmpty, parts[1].allSatisfy(\.isNumber) else { return nil }
            self = .netflix
        default: return nil
        }
    }
}
