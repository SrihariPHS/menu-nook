import Testing
@testable import NookCore

struct DragScaleTests {
    /// `#require` can't wrap a mutating call, so evaluate first.
    func at(_ scale: inout DragScale, _ dy: Double, _ dx: Double = 0) throws -> DragValue {
        let v = scale.value(dy: dy, dx: dx)
        return try #require(v)
    }

    @Test func progressiveStepTable() {
        let s = DragScale.progressiveSteps
        #expect(s.count == 39)
        #expect(s.first == 5)
        #expect(s[10] == 55)
        #expect(s[11] == 60)
        #expect(s[20] == 600)
        #expect(s[21] == 900)
        #expect(s.last == 10_800)
        #expect(s == s.sorted())
    }

    @Test func deadZoneCancels() {
        var scale = DragScale()
        #expect(scale.value(dy: 0) == nil)
        #expect(scale.value(dy: 7.9) == nil)
        #expect(scale.value(dy: -40) == nil)
    }

    @Test func progressiveMapsDistanceToSteps() throws {
        var scale = DragScale(pointsPerStep: 9)
        #expect(try at(&scale, 8).seconds == 5)
        let minute = try at(&scale, 8 + 9 * 11)
        #expect(minute.seconds == 60)
        #expect(minute.isMajor)
        #expect(minute.stepIndex == 11)
        #expect(try at(&scale, 8 + 9 * 12).isMajor == false)
        #expect(try at(&scale, 10_000).seconds == 10_800)
    }

    @Test func sensitivityChangesSpacing() throws {
        var scale = DragScale(pointsPerStep: 6)
        #expect(try at(&scale, 8 + 6 * 11).seconds == 60)
    }

    @Test func linearRespectsMax() throws {
        var scale = DragScale(mode: .linear, pointsPerStep: 9, linearMax: 3600)
        #expect(try at(&scale, 8).seconds == 60)
        let top = try at(&scale, 10_000)
        #expect(top.seconds == 3600)
        #expect(top.isMajor)
    }

    @Test func sidewaysChangesPrecisionByHorizontalOffset() throws {
        var scale = DragScale(mode: .sideways, pointsPerStep: 9)
        // Straight down 98pt ≈ 10.9 minute-steps → 10 m.
        #expect(try at(&scale, 98, 0).seconds == 600)
        // Drift left (fine): two more steps add 2 × 5 s on top of the raw value.
        #expect(try at(&scale, 116, -100).seconds == 660)
        // Dragging back into the dead zone cancels and resets.
        #expect(scale.value(dy: 2, dx: 0) == nil)
        #expect(try at(&scale, 20, 0).seconds == 120)
    }
}
