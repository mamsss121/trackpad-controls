import Foundation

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
        var modifier = ModifierLatch(initiallyDown: true)
        precondition(modifier.update(isDown: true) == .unchanged, "No auto-arm if the key was down before startup")
        precondition(modifier.update(isDown: false) == .released)
        precondition(modifier.update(isDown: false) == .unchanged)
        precondition(modifier.update(isDown: true) == .pressed)
        precondition(modifier.update(isDown: true) == .unchanged, "A held key cannot repeatedly arm")
        precondition(modifier.update(isDown: false) == .released)
        var commands = CommandGestures()
        func command(_ n: UInt64, _ x: Float, _ y: Float, _ time: Double, contacts: Int = 1,
                     now: Double? = nil) -> (consumed: Bool, effect: CommandGestures.Effect?) {
            commands.update(frame(n, x, y, contacts: contacts, seconds: time), now: now ?? time, sideWidth: 0.14, maxAge: 0.16)
        }
        precondition(!command(1, 0.95, 0.96, 2).consumed, "Volume keeps priority at the top right")
        precondition(!command(2, 0.50, 0.95, 2.05).consumed, "No cross-zone handoff during a side gesture")
        precondition(!command(3, 0, 0, 2.10, contacts: 0).consumed, "The side engine receives the lift")
        precondition(command(4, 0.50, 0.95, 2.15).effect == nil, "No screenshot on touchdown")
        precondition(command(5, 0, 0, 2.23, contacts: 0).effect == nil, "Ignore a brush under 100 ms")
        precondition(command(6, 0.50, 0.95, 2.26).consumed)
        precondition(command(7, 0, 0, 2.48, contacts: 0).effect == .screenshot, "One screenshot on deliberate lift")
        precondition(command(7, 0, 0, 2.48, contacts: 0).effect == nil, "No duplicate on repeated frame")
        precondition(command(8, 0.50, 0.95, 2.51).consumed)
        precondition(command(9, 0.58, 0.95, 2.62).effect == nil)
        precondition(command(10, 0, 0, 2.74, contacts: 0).effect == nil, "Motion cancels screenshot")
        precondition(command(11, 0.50, 0.95, 2.80).consumed)
        precondition(command(12, 0.50, 0.95, 2.89, contacts: 2).effect == nil)
        precondition(command(13, 0, 0, 3.02, contacts: 0).effect == nil, "Multitouch cancels screenshot")
        precondition(command(14, 0.50, 0.95, 3.05).consumed)
        precondition(command(15, 0, 0, 3.26, contacts: 0, now: 3.60).effect == nil, "Stale lift cannot capture")
        precondition(command(16, 0, 0, 3.62, contacts: 0).effect == nil)
        precondition(command(17, 0.50, 0.05, 3.65).consumed)
        precondition(command(18, 0.54, 0.06, 3.70).effect == nil, "Ignore horizontal jitter")
        precondition(command(19, 0.64, 0.06, 3.80).effect == .switchTab(next: true), "Right opens the next tab")
        precondition(command(20, 0.81, 0.06, 3.85).effect == nil, "One tab per long swipe")
        precondition(command(21, 0.34, 0.06, 4.03).effect == nil, "Reversing without a lift does not switch again")
        precondition(command(22, 0, 0, 4.05, contacts: 0).effect == nil)
        precondition(command(23, 0.57, 0.06, 4.10).consumed)
        precondition(command(24, 0.41, 0.06, 4.18).effect == .switchTab(next: false), "Left opens the previous tab after a lift")
        precondition(command(24, 0.41, 0.06, 4.18).effect == nil, "No duplicate on repeated frame")
        precondition(command(25, 0, 0, 4.20, contacts: 0).effect == nil)
        precondition(command(26, 0.54, 0.05, 4.24).consumed)
        precondition(command(27, 0.71, 0.25, 4.27).effect == nil, "Vertical drift cancels a tab swipe")
        precondition(command(28, 0.71, 0.05, 4.31).effect == nil, "No restart after leaving the bottom edge")
        precondition(command(29, 0, 0, 4.34, contacts: 0).effect == nil)
        precondition(!command(30, 0.05, 0.06, 4.37).consumed, "Bottom corners still belong to side controls")
        precondition(!command(31, 0.55, 0.06, 4.40).consumed, "A side start cannot turn into a tab swipe")
        precondition(!command(32, 0, 0, 4.42, contacts: 0).consumed)
        precondition(command(33, 0.48, 0.06, 4.46).consumed)
        precondition(command(34, 0.65, 0.06, 4.51, contacts: 2).effect == nil, "A second finger cancels tab switching")
        precondition(command(35, 0.70, 0.06, 4.53).effect == nil)
        commands.arm(after: frame(1, 0.50, 0.95, seconds: 5))
        precondition(!command(2, 0.50, 0.95, 5.20).consumed)
        precondition(command(3, 0, 0, 5.28, contacts: 0).effect == nil, "A pre-held touch cannot capture")
        for (rest, expected) in [(0.05, false), (0.12, true), (0.60, true), (0.95, true), (1.10, false)] {
            var resting = CommandGestures()
            var time = 10.0
            var n: UInt64 = 1
            while time < 10 + rest {
                _ = resting.update(frame(n, 0.50, 0.95, seconds: time), now: time, sideWidth: 0.14, maxAge: 0.16)
                n += 1
                time += 0.025
            }
            let lift = resting.update(frame(n, 0, 0, contacts: 0, seconds: 10 + rest), now: 10 + rest, sideWidth: 0.14, maxAge: 0.16)
            precondition((lift.effect == .screenshot) == expected, "Screenshot rest of \(rest) seconds")
        }
        var screenshotOnly = CommandGestures()
        precondition(!screenshotOnly.update(frame(1, 0.50, 0.05), now: 1, sideWidth: 0.14, maxAge: 0.16,
            allowScreenshot: true, allowTabs: false).consumed, "An unavailable bottom command must not claim the gesture")
        precondition(!screenshotOnly.update(frame(2, 0, 0, contacts: 0, seconds: 1.10), now: 1.10, sideWidth: 0.14, maxAge: 0.16,
            allowScreenshot: true, allowTabs: false).consumed)
        precondition(screenshotOnly.update(frame(3, 0.50, 0.95, seconds: 1.15), now: 1.15, sideWidth: 0.14, maxAge: 0.16,
            allowScreenshot: true, allowTabs: false).consumed)
        precondition(screenshotOnly.update(frame(4, 0, 0, contacts: 0, seconds: 1.30), now: 1.30, sideWidth: 0.14, maxAge: 0.16,
            allowScreenshot: true, allowTabs: false).effect == .screenshot, "Top screenshot does not depend on tab switching")
        print("EdgeEngine: all gesture, level, and command checks passed")
    }
}
