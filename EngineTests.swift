@main enum EngineTests {
    private static func frame(_ n: UInt64, _ x: Float, _ y: Float, contacts: Int = 1, finger: Int32 = 11, seconds: Double = 1) -> TouchFrame {
        TouchFrame(sequence: n, seconds: seconds, contacts: contacts, finger: finger, x: x, y: y)
    }
    static func main() {
        var engine = EdgeEngine()
        precondition(engine.update(frame(1, 0.91, 0.50), now: 1) == .begin(.right))
        precondition(engine.update(frame(1, 0.91, 0.80), now: 1) == nil, "Ignore repeated frames")
        if case let .move(edge, delta) = engine.update(frame(2, 0.07, 0.70), now: 1) {
            precondition(edge == .right && abs(delta - 0.27) < 0.001, "Zone stays locked across the pad")
        } else { preconditionFailure("Expected relative increase") }
        precondition(engine.update(frame(3, 0.07, 0.70, contacts: 2), now: 1) == .end)
        precondition(engine.update(frame(4, 0.07, 0.70), now: 1) == nil, "Do not re-arm until lift")
        precondition(engine.update(frame(5, 0, 0, contacts: 0), now: 1) == nil)
        precondition(engine.update(frame(6, 0.05, 0.70), now: 1) == .begin(.left))
        if case let .move(edge, delta) = engine.update(frame(7, 0.05, 0.50), now: 1) {
            precondition(edge == .left && abs(delta + 0.27) < 0.001)
        } else { preconditionFailure("Expected relative decrease") }
        precondition(engine.update(frame(8, 0.05, 0.50, finger: 12), now: 1) == .end)
        engine.reset()
        precondition(engine.update(frame(9, 0.50, 0.50), now: 1) == nil)
        precondition(engine.update(frame(10, 0.95, 0.50), now: 1) == nil, "A center touch cannot migrate to an edge")
        engine.reset()
        precondition(engine.update(frame(11, 0.95, 0.50, seconds: 0.8), now: 1) == nil, "No action on cached stale touch")
        precondition(engine.update(frame(12, 0.95, 0.50), now: 1) == .begin(.right))
        precondition(engine.update(frame(12, 0.95, 0.50), now: 1.3) == .end, "Release on stale input")
        precondition(engine.update(frame(13, 0, 0, contacts: 0, seconds: 1.3), now: 1.3) == nil)
        precondition(engine.update(frame(14, 0.01, 0.20, seconds: 1.3), now: 1.3) == .begin(.left))
        precondition(engine.update(frame(15, 0.01, 0.201, seconds: 1.3), now: 1.3) == nil, "Filter jitter")
        precondition(adjustedLevel(0.5, delta: 10) == 1)
        precondition(adjustedLevel(0.5, delta: -10) == 0)
        precondition(adjustedLevel(0.5, delta: -10, floor: 0.05) == 0.05)
        var resume = EdgeContinuation()
        resume.begin(edge: .right, seconds: 1.5, now: 1, after: frame(1, 0.95, 0.4), requireLift: true)
        precondition(resume.update(frame(2, 0.95, 0.7), now: 1.01, edgeWidth: 0.14) == nil, "Releasing the key mid-touch requires lifting")
        precondition(resume.update(frame(3, 0, 0, contacts: 0), now: 1.03, edgeWidth: 0.14) == nil)
        precondition(resume.update(frame(4, 0.95, 0.5), now: 1.06, edgeWidth: 0.14) == nil, "Touchdown alone is not a slide")
        precondition(resume.update(frame(5, 0.95, 0.505), now: 1.07, edgeWidth: 0.14) == nil, "Jitter does not re-arm")
        precondition(resume.update(frame(6, 0.95, 0.525), now: 1.08, edgeWidth: 0.14) == .right)
        precondition(resume.edge == nil)
        resume.begin(edge: .right, seconds: 1.5, now: 1, after: frame(1, 0, 0, contacts: 0), requireLift: false)
        precondition(resume.update(frame(2, 0.05, 0.5), now: 1.05, edgeWidth: 0.14) == nil && resume.edge == nil, "Opposite edge cannot resume")
        resume.begin(edge: .left, seconds: 1.5, now: 1, after: frame(1, 0, 0, contacts: 0), requireLift: false)
        precondition(resume.update(frame(2, 0.04, 0.5, contacts: 2), now: 1.05, edgeWidth: 0.14) == nil && resume.edge == nil, "Two fingers cancel")
        resume.begin(edge: .left, seconds: 0.75, now: 1, after: frame(1, 0, 0, contacts: 0), requireLift: false)
        precondition(resume.update(frame(2, 0.04, 0.5, seconds: 1.8), now: 1.8, edgeWidth: 0.14) == nil && resume.edge == nil, "Pause window expires")
        resume.begin(edge: .left, seconds: 0, now: 1, after: frame(1, 0, 0, contacts: 0), requireLift: false)
        precondition(resume.edge == nil, "Immediate hide also disables continuation")
        print("EdgeEngine: all gesture and level checks passed")
    }
}
