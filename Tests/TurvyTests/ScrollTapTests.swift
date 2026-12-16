import CoreGraphics
import Testing
@testable import Turvy

struct ScrollTapTests {
    @Test(arguments: [CGScrollEventUnit.line, .pixel])
    func reverseNegatesAllDeltaFields(units: CGScrollEventUnit) throws {
        let event = try #require(CGEvent(
            scrollWheelEvent2Source: nil, units: units, wheelCount: 2, wheel1: 3, wheel2: -2, wheel3: 0
        ))
        let before = Deltas(event)
        #expect(before.line1 != 0 && before.fixed1 != 0 && before.point1 != 0)
        #expect(before.line2 != 0 && before.fixed2 != 0 && before.point2 != 0)

        ScrollTap.reverse(event)

        #expect(Deltas(event) == before.negated)
    }
}

private struct Deltas: Equatable {
    var line1, point1, line2, point2: Int64
    var fixed1, fixed2: Double

    init(_ e: CGEvent) {
        line1 = e.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        point1 = e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        fixed1 = e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        line2 = e.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        point2 = e.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
        fixed2 = e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
    }

    var negated: Deltas {
        var d = self
        (d.line1, d.point1, d.fixed1) = (-line1, -point1, -fixed1)
        (d.line2, d.point2, d.fixed2) = (-line2, -point2, -fixed2)
        return d
    }
}
