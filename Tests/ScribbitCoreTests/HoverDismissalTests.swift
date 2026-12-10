import Foundation
import CoreGraphics
import Testing
@testable import ScribbitCore

struct HoverDismissalTests {
    private func near(_ a: Double?, _ b: Double, _ tolerance: Double = 0.000_001) -> Bool {
        guard let a else { return false }
        return abs(a - b) < tolerance
    }
    /// The full track: a 400 pt ramp, halfway at 200 pt.
    private func meter400() -> DismissMeter { DismissMeter(zone: DismissZone(margin: 0, fullSpeed: 400)) }

    @Test func zoneSnapsKeepsFullSpeedPastTheMarginAndUsesTheTrackEnds() {
        #expect(DismissZone.standard.margin == 48 && DismissZone.standard.fullSpeed == 352)
        #expect(DismissZone(margin: 51, fullSpeed: 203) == DismissZone(margin: 48, fullSpeed: 200))
        #expect(DismissZone(margin: -10, fullSpeed: -10) == DismissZone(margin: 0, fullSpeed: 0))
        #expect(DismissZone(margin: 999, fullSpeed: 0) == DismissZone(margin: 400, fullSpeed: 400))
        // Dragging the margin past the full-speed handle pushes it along.
        #expect(DismissZone(margin: 200, fullSpeed: 120) == DismissZone(margin: 200, fullSpeed: 200))
        #expect(DismissZone(margin: .nan, fullSpeed: .infinity) == .standard)
        for margin in stride(from: CGFloat(-8), through: 408, by: 4) {
            for full in stride(from: CGFloat(-8), through: 408, by: 4) {
                let zone = DismissZone(margin: margin, fullSpeed: full)
                #expect(zone.ramp >= 0 && zone.fullSpeed <= DismissZone.trackLength && zone.margin >= 0)
                #expect(DismissZone(margin: zone.margin, fullSpeed: zone.fullSpeed) == zone)
            }
        }
        // Safe margin at the far end: click outside only.
        #expect(!DismissZone(margin: 400, fullSpeed: 400).closesOnExit)
        #expect(DismissZone(margin: 392, fullSpeed: 400).closesOnExit)
        #expect(DismissZone(margin: 400, fullSpeed: 400).marginLabel == "Click outside only")
        #expect(DismissZone.standard.marginLabel == "48 pt")
    }

    @Test func curveIsSlowNearAndFastFarAcrossTheRamp() {
        #expect(DismissMeter.secondsToClose(distance: 0, ramp: 300) == nil)
        #expect(DismissMeter.secondsToClose(distance: -5, ramp: 300) == nil)
        #expect(near(DismissMeter.secondsToClose(distance: 0.001, ramp: 300), 0.9, 0.001))
        #expect(near(DismissMeter.secondsToClose(distance: 75, ramp: 300), 0.65))
        #expect(near(DismissMeter.secondsToClose(distance: 150, ramp: 300), 0.4))
        #expect(near(DismissMeter.secondsToClose(distance: 225, ramp: 300), 0.26))
        #expect(near(DismissMeter.secondsToClose(distance: 300, ramp: 300), 0.12))
        #expect(near(DismissMeter.secondsToClose(distance: 5_000, ramp: 300), 0.12))
        // The curve stretches to the chosen ramp.
        #expect(near(DismissMeter.secondsToClose(distance: 30, ramp: 60), 0.4))
        #expect(near(DismissMeter.secondsToClose(distance: 200, ramp: 400), 0.4))
        // Full-speed handle on the margin: full speed as soon as it is past.
        #expect(near(DismissMeter.secondsToClose(distance: 0.001, ramp: 0), 0.12))
        var previous = Double.infinity
        for distance in stride(from: CGFloat(1), through: 400, by: 1) {
            let seconds = DismissMeter.secondsToClose(distance: distance, ramp: 300)!
            #expect(seconds <= previous)
            previous = seconds
        }
    }

    @Test func stayingPutClosesAtTheCurveTime() {
        var meter = meter400()
        #expect(near(meter.update(distance: 200, at: 10), 0.4))
        // Firing at the deadline finds the meter full.
        #expect(near(meter.update(distance: 200, at: 10.4), 0))
        #expect(meter.fill == 1)
    }

    @Test func timeSpentFarAwayStillCountsAfterComingBack() {
        var meter = meter400()
        _ = meter.update(distance: 400, at: 0)
        // 60 ms at 400 pt fills half the meter (0.06 / 0.12)...
        let remaining = meter.update(distance: 0.001, at: 0.06)
        #expect(near(meter.fill, 0.5))
        // ...so even right at the edge only half the slow time remains.
        #expect(near(remaining, 0.45, 0.001))
        // Re-entering the grace area empties it.
        #expect(meter.update(distance: 0, at: 0.1) == nil)
        #expect(meter.fill == 0)
        #expect(near(meter.update(distance: 0.001, at: 0.2), 0.9, 0.001))
    }

    @Test func flingingAwayClosesFasterThanDriftingNear() {
        var drift = meter400(), fling = meter400()
        _ = drift.update(distance: 20, at: 0)
        _ = fling.update(distance: 20, at: 0)
        let driftRemaining = drift.update(distance: 30, at: 0.05)!
        let flingRemaining = fling.update(distance: 400, at: 0.05)!
        #expect(flingRemaining < 0.15)
        #expect(driftRemaining > 0.7)
    }

    @Test func typingHoldPausesTheMeterAndDelaysTheDeadline() {
        var meter = meter400()
        // Held until t = 1: no fill, and the deadline waits for the hold.
        #expect(near(meter.update(distance: 200, at: 0, heldUntil: 1), 1.4))
        #expect(near(meter.update(distance: 200, at: 0.8, heldUntil: 1), 0.6))
        #expect(meter.fill == 0)
        // Only the 0.2 s after the hold counts.
        #expect(near(meter.update(distance: 200, at: 1.2, heldUntil: 1), 0.2))
        #expect(near(meter.fill, 0.5))
    }

    @Test func clickOutsideOnlyDoesNotFillUntilTheMarginMovesBack() {
        var meter = DismissMeter(zone: DismissZone(margin: 400, fullSpeed: 400))
        #expect(meter.update(distance: 1_000, at: 0) == nil)
        #expect(meter.update(distance: 1_000, at: 60) == nil)
        #expect(meter.fill == 0)
        meter.zone = DismissZone(margin: 48, fullSpeed: 48)
        #expect(near(meter.update(distance: 1, at: 61), 0.12))
    }

    @Test func graceAreaFollowsTheMarginAtHalfDepthBelow() {
        let g = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), cameraWidth: 185, topInset: 32)
        let narrow = g.hoverRetentionFrame(margin: 0), wide = g.hoverRetentionFrame(margin: 96)
        #expect(g.hoverRetentionFrame == g.hoverRetentionFrame(margin: 48))
        #expect(narrow.minX - wide.minX == 96 && wide.maxX - narrow.maxX == 96)
        #expect(narrow.minY - wide.minY == 48)
        let point = CGPoint(x: narrow.minX - 60, y: narrow.midY)
        #expect(!g.hoverRetentionContains(point, margin: 48) && g.hoverRetentionContains(point, margin: 64))
        #expect(g.hoverRetentionDistance(point, margin: 48) == 12)
        #expect(g.hoverRetentionDistance(point, margin: 64) == 0)
    }

    @Test func distanceIsMeasuredFromTheGraceArea() {
        let g = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), cameraWidth: 185, topInset: 32)
        let frame = g.hoverRetentionFrame
        #expect(g.hoverRetentionDistance(CGPoint(x: frame.midX, y: frame.midY)) == 0)
        #expect(g.hoverRetentionDistance(CGPoint(x: frame.minX, y: frame.midY)) == 0)
        #expect(g.hoverRetentionDistance(CGPoint(x: frame.minX - 30, y: frame.midY)) == 30)
        #expect(g.hoverRetentionDistance(CGPoint(x: frame.maxX + 12, y: frame.midY)) == 12)
        #expect(g.hoverRetentionDistance(CGPoint(x: frame.midX, y: frame.minY - 40)) == 40)
        #expect(g.hoverRetentionDistance(CGPoint(x: frame.minX - 30, y: frame.minY - 40)) == 50)
        // Just outside never reads as inside.
        #expect(g.hoverRetentionDistance(CGPoint(x: frame.minX - 0.000_1, y: frame.midY)) > 0)
    }
}
