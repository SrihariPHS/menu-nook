import CoreGraphics
import NookCore
import Testing

struct NotchGestureTests {
    @Test func hoverDistinguishesUpwardAndHorizontalMotion() {
        #expect(NotchGesture.hoverArrival(deltaX: 1, deltaY: -6) == .upward)
        #expect(NotchGesture.hoverArrival(deltaX: -6, deltaY: 1) == .sideways)
        #expect(NotchGesture.hoverArrival(deltaX: 1, deltaY: -1) == nil)
        #expect(NotchGesture.hoverArrival(deltaX: 0, deltaY: 6) == nil)

        for delay in [0.11, 0.32] {
            #expect(NotchGesture.hoverDelay(delay, arrival: .upward) < delay)
            #expect(NotchGesture.hoverDelay(delay, arrival: .sideways) > delay)
            #expect(NotchGesture.hoverDelay(delay, arrival: nil) == delay)
        }
        #expect(NotchGesture.hoverDelay(0, arrival: .sideways) == 0)
        #expect(NotchGesture.hoverDelay(0.32, arrival: .upward) > 0.11)
    }

    @Test(arguments: [false, true])
    func physicalDirectionAndThresholdAreIndependentOfScrollPreference(inverted: Bool) {
        let down: CGFloat = inverted ? 1 : -1
        var gesture = NotchGesture()
        #expect(!sample(&gesture, .began, y: 8 * down, inverted: inverted))
        #expect(!sample(&gesture, .changed, y: 25 * down, inverted: inverted))
        #expect(sample(&gesture, .changed, y: down, inverted: inverted))
        #expect(!sample(&gesture, .changed, y: 50 * down, inverted: inverted))

        #expect(sample(&gesture, .began, y: -34 * down, inverted: inverted, direction: .up))
    }

    @Test func horizontalAndWrongDirectionRejectWholeSequence() {
        var gesture = NotchGesture()
        #expect(!sample(&gesture, .began, x: -10, y: -2))
        #expect(!sample(&gesture, .changed, y: -80))
        #expect(!sample(&gesture, .began, y: 10))
        #expect(!sample(&gesture, .changed, y: -80))
        #expect(!sample(&gesture, .began, x: 24, y: -34))
        #expect(sample(&gesture, .changed, y: -3))
    }

    @Test func ignoresMomentumWheelAndSequencesWhichLeaveTheirRegion() {
        var gesture = NotchGesture()
        #expect(!sample(&gesture, .began, y: -80, precise: false))
        #expect(!sample(&gesture, .other, y: -80))
        #expect(!sample(&gesture, .began, y: -80, momentum: true))
        #expect(!sample(&gesture, .began, y: -80, eligible: false))
        #expect(!sample(&gesture, .changed, y: -80))
        #expect(!sample(&gesture, .began, y: -20))
        #expect(!sample(&gesture, .changed, y: -20, eligible: false))
        #expect(!sample(&gesture, .changed, y: -80))
    }

    @Test func phaseBoundaryDiscardsPartialTravel() {
        var gesture = NotchGesture()
        #expect(!sample(&gesture, .began, y: -20))
        #expect(!sample(&gesture, .other, y: -20))
        #expect(!sample(&gesture, .changed, y: -80))
        #expect(!sample(&gesture, .began, y: -20))
        #expect(!sample(&gesture, .began, y: -20))
        #expect(sample(&gesture, .changed, y: -14))
    }

    private func sample(_ gesture: inout NotchGesture, _ phase: NotchGesture.Phase,
                        x: CGFloat = 0, y: CGFloat, inverted: Bool = false,
                        precise: Bool = true, momentum: Bool = false, eligible: Bool = true,
                        direction: NotchGesture.Direction = .down) -> Bool {
        gesture.update(phase: phase, precise: precise, momentum: momentum, eligible: eligible,
                       deltaX: x, deltaY: y, inverted: inverted, toward: direction)
    }
}
