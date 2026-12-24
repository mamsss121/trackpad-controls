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
