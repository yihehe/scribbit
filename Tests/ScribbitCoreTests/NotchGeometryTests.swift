import Foundation
import CoreGraphics
import Testing
@testable import ScribbitCore

final class NotchGeometryTests {
    @Test func testAttachedSurfaceAndContentStayBelowCamera() {
        let g = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), cameraWidth: 184, topInset: 32)
        expectEqual(g.trigger, CGRect(x: 658, y: 944, width: 196, height: 38))
        expectTrue(g.trigger.contains(CGPoint(x: 756, y: 947)))
        expectEqual(g.panelFrame().maxY, 982)
        expectEqual(g.screen.maxY - g.contentTop, 942)
        #expect(g.indicator.minX < g.trigger.minX)
    }
    @Test func testUnnotchedDisplayFallback() {
        let g = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), cameraWidth: 0, topInset: 0)
        expectEqual(g.trigger.size, CGSize(width: 120, height: 8))
        expectEqual(g.trigger.midX, 960)
        expectEqual(g.panelFrame().maxY, 1080)
        expectEqual(g.screen.maxY - g.contentTop, 1048)
    }
    @Test func testOpenHoverRetentionAddsBoundedPointerLeewayWithoutGrowingTrigger() {
        let g = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                              cameraWidth: 184, topInset: 32)
        let left = g.screen.midX - g.expandedSize.width / 2
        let right = g.screen.midX + g.expandedSize.width / 2
        let bottom = g.screen.maxY - g.expandedSize.height
        #expect(g.hoverRetentionContains(CGPoint(x: left - 47, y: 700)))
        #expect(g.hoverRetentionContains(CGPoint(x: right + 47, y: 700)))
        #expect(g.hoverRetentionContains(CGPoint(x: left - 48, y: 700)))
        #expect(g.hoverRetentionContains(CGPoint(x: right + 48, y: 700)))
        #expect(!g.hoverRetentionContains(CGPoint(x: left - 49, y: 700)))
        #expect(!g.hoverRetentionContains(CGPoint(x: right + 49, y: 700)))
        #expect(g.hoverRetentionContains(CGPoint(x: g.screen.midX, y: bottom - 23)))
        #expect(g.hoverRetentionContains(CGPoint(x: g.screen.midX, y: bottom - 24)))
        #expect(!g.hoverRetentionContains(CGPoint(x: g.screen.midX, y: bottom - 25)))
        #expect(g.hoverRetentionContains(CGPoint(x: g.screen.midX, y: g.screen.maxY)))
        #expect(!g.hoverRetentionContains(CGPoint(x: g.screen.midX, y: g.screen.maxY + 1)))
        #expect(g.trigger == CGRect(x: 658, y: 944, width: 196, height: 38))
        #expect(!g.triggerContains(CGPoint(x: left - 20, y: 700)))
    }
    @Test func testOpenHoverRetentionFollowsNegativeAndVerticalDisplayOrigins() {
        let original = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                     cameraWidth: 184, topInset: 32)
        let moved = NotchGeometry(screen: original.screen.offsetBy(dx: -1920, dy: 900),
                                  cameraWidth: 184, topInset: 32)
        #expect(moved.hoverRetentionFrame == original.hoverRetentionFrame.offsetBy(dx: -1920, dy: 900))
        let point = CGPoint(x: original.hoverRetentionFrame.minX + 1,
                            y: original.hoverRetentionFrame.minY + 1)
        #expect(moved.hoverRetentionContains(CGPoint(x: point.x - 1920, y: point.y + 900)))
    }
    @Test func testOpenHoverRetentionClampsToSmallDisplay() {
        let g = NotchGeometry(screen: CGRect(x: 40, y: 50, width: 400, height: 300),
                              cameraWidth: 100, topInset: 20)
        #expect(g.hoverRetentionFrame.minX == g.screen.minX)
        #expect(g.hoverRetentionFrame.maxX == g.screen.maxX)
        #expect(g.hoverRetentionFrame.minY >= g.screen.minY)
        #expect(g.hoverRetentionFrame.maxY == g.screen.maxY)
        #expect(!g.hoverRetentionContains(CGPoint(x: g.screen.minX - 1, y: g.screen.midY)))
        #expect(!g.hoverRetentionContains(CGPoint(x: g.screen.maxX + 1, y: g.screen.midY)))
    }
    @Test func testSheetAttachmentStaysBelowCameraAcrossDisplayOrigins() {
        let screens: [(CGRect, CGFloat)] = [
            (CGRect(x: 0, y: 0, width: 1512, height: 982), 32),
            (CGRect(x: -1920, y: -100, width: 1920, height: 1080), 0),
            (CGRect(x: 100, y: 900, width: 1512, height: 982), 40)
        ]
        for (screen, inset) in screens {
            let geometry = NotchGeometry(screen: screen, cameraWidth: 184, topInset: inset)
            let frame = geometry.panelFrame()
            let proposed = CGRect(x: 12, y: frame.height, width: frame.width - 24, height: 0)
            let attachment = geometry.sheetAttachmentRect(in: frame, proposed: proposed)
            #expect(attachment.minY + frame.minY == screen.maxY - geometry.contentTop)
            #expect(attachment.minY + frame.minY < screen.maxY - inset)
            #expect(attachment.minX == proposed.minX && attachment.width == proposed.width)
            #expect(attachment.height == 0)
        }
    }
    @Test func testSheetAttachmentPreservesLowerNativeAttachmentAndClampsNegativeOffset() {
        let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 400, height: 300), cameraWidth: 100, topInset: 20)
        let frame = geometry.panelFrame()
        let lower = CGRect(x: 0, y: 100, width: frame.width, height: 8)
        #expect(geometry.sheetAttachmentRect(in: frame, proposed: lower).minY == 100)
        let offscreen = frame.offsetBy(dx: 0, dy: 1000)
        #expect(geometry.sheetAttachmentRect(in: offscreen, proposed: lower).minY == 0)
    }
    @Test func testSecondaryDisplayWithNegativeOrigin() {
        let g = NotchGeometry(screen: CGRect(x: -1920, y: -100, width: 1920, height: 1080), cameraWidth: 0, topInset: 0)
        expectEqual(g.trigger.midX, -960)
        expectEqual(g.trigger.maxY, 980)
        expectTrue(g.screen.contains(g.panelFrame()))
    }
    @Test func testSmallScreenClampsPanel() {
        let g = NotchGeometry(screen: CGRect(x: 40, y: 50, width: 400, height: 300), cameraWidth: 100, topInset: 20)
        expectTrue(g.screen.contains(g.panelFrame()))
        expectEqual(g.panelFrame().width, 376)
    }
    @Test func testInvalidInsetsAreClamped() {
        let g = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1000, height: 600), cameraWidth: -10, topInset: -10)
        expectEqual(g.cameraWidth, 0)
        expectEqual(g.topInset, 0)
    }
    @Test func testDwellScheduledOnlyOncePerEntry() {
        var gate = HoverGate()
        expectFalse(gate.move(to: nil))
        expectTrue(gate.move(to: 0))
        expectFalse(gate.move(to: 0))
        expectTrue(gate.canOpen(0))
        expectFalse(gate.canOpen(1))
        expectFalse(gate.move(to: nil))
        expectFalse(gate.canOpen(0))
        expectTrue(gate.move(to: 0))
    }
    @Test func testClosingRequiresPointerExitBeforeReopening() {
        var gate = HoverGate()
        expectTrue(gate.move(to: 0))
        gate.suppressUntilExit()
        expectFalse(gate.canOpen(0))
        expectFalse(gate.move(to: 0))
        expectFalse(gate.move(to: 1))
        expectFalse(gate.move(to: nil))
        expectTrue(gate.move(to: 0))
    }
    @Test func testMovingToAnotherDisplayInvalidatesOldDwell() {
        var gate = HoverGate()
        expectTrue(gate.move(to: 0))
        expectTrue(gate.move(to: 1))
        expectFalse(gate.canOpen(0))
        expectTrue(gate.canOpen(1))
    }
    @Test func testLeftWingJoinsCutoutAndKeepsPencilClearOfCamera() {
        let g = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), cameraWidth: 184, topInset: 32)
        #expect(g.indicator.maxY == g.screen.maxY)
        #expect(g.indicator.maxX == g.screen.midX + g.collapsedSize.width / 2)
        #expect(g.indicatorIcon.maxX < g.screen.midX - g.cameraWidth / 2)
        #expect(g.indicatorContains(CGPoint(x: g.indicatorIcon.midX, y: g.indicatorIcon.midY)))
        #expect(g.indicatorContains(CGPoint(x: g.indicatorIcon.midX, y: g.screen.maxY)))
        #expect(!g.indicatorContains(CGPoint(x: g.indicator.minX + 0.1, y: g.indicator.maxY - 8)))
        #expect(g.restingSize(showsWing: true) == g.indicator.size)
        #expect(g.restingOffset(showsWing: true) == -18)
        #expect(g.restingSize(showsWing: false) == g.collapsedSize)
        #expect(g.restingOffset(showsWing: false) == 0)
    }
    @Test func testLeftWingOnUnnotchedNegativeOriginDisplay() {
        let g = NotchGeometry(screen: CGRect(x: -1920, y: -100, width: 1920, height: 1080), cameraWidth: 0, topInset: 0)
        #expect(g.screen.contains(g.indicator))
        #expect(g.indicator.height == 24)
        #expect(g.indicatorIcon.maxX < g.screen.midX)
    }

}

final class RestingWingTests {
    @Test func testWingStaysUnderTheNoteAndOnlyTheFrogChanges() {
        expectEqual(RestingWing.state(note: .closed, hostsNote: true), .resting)
        expectEqual(RestingWing.state(note: .closed, hostsNote: false), .resting)
        // Opening must not blank the frog before the panel's first frame covers it.
        expectEqual(RestingWing.state(note: .arriving, hostsNote: true), .resting)
        expectEqual(RestingWing.state(note: .covering, hostsNote: true), .covered)
        expectEqual(RestingWing.state(note: .arriving, hostsNote: false), .hidden)
        expectEqual(RestingWing.state(note: .covering, hostsNote: false), .hidden)
        // The wing on the note's display is never hidden: it is the top anchor.
        expectEqual(RestingWing.covered.windowAlpha, 1)
        expectEqual(RestingWing.covered.frogAlpha, 0)
        expectEqual(RestingWing.resting.frogAlpha, 1)
        expectEqual(RestingWing.hidden.windowAlpha, 0)
    }

    @Test func testFrogFadeFollowsAnimationSpeed() {
        expectEqual(RestingWing.fadeDuration(animationSpeed: 1, reduceMotion: false), 0.12)
        expectEqual(RestingWing.fadeDuration(animationSpeed: 0.5, reduceMotion: false), 0.24)
        expectEqual(RestingWing.fadeDuration(animationSpeed: 2, reduceMotion: false), 0.06)
        // Out-of-range rates clamp like the rest of the transition clock.
        expectEqual(RestingWing.fadeDuration(animationSpeed: 10, reduceMotion: false), 0.06)
        // Reduce Motion keeps its fixed fade at every speed.
        expectEqual(RestingWing.fadeDuration(animationSpeed: 0.5, reduceMotion: true), 0.12)
        expectEqual(RestingWing.fadeDuration(animationSpeed: 2, reduceMotion: true), 0.12)
    }

    /// The wing window waits under the animated panel, so every sampled
    /// silhouette must cover the frog and stay attached to the same top edge.
    /// Mirrors NotchPresenter.transition's offset-follows-width-spring rule.
    @Test func testEveryTransitionFrameCoversTheRestingFrogAndTopEdge() {
        let displays: [(CGRect, CGFloat, CGFloat)] = [
            (CGRect(x: 0, y: 0, width: 1800, height: 1169), 220, 38),
            (CGRect(x: 0, y: 0, width: 1512, height: 982), 185, 32),
            (CGRect(x: 1800, y: 100, width: 1920, height: 1080), 0, 0)]
        for (screen, camera, inset) in displays {
            for height in [NoteHeight.range.lowerBound, NoteHeight.defaultValue, NoteHeight.range.upperBound] {
                let g = NotchGeometry(screen: screen, cameraWidth: camera, topInset: inset, noteHeight: height)
                let frame = g.panelFrame()
                let frog = g.indicatorIcon.offsetBy(dx: -frame.minX, dy: -frame.minY)
                let wing = g.indicator.offsetBy(dx: -frame.minX, dy: -frame.minY)
                let rest = g.restingSize(showsWing: true), restOffset = g.restingOffset(showsWing: true)
                for opening in [true, false] {
                    let from = opening ? rest : g.expandedSize, to = opening ? g.expandedSize : rest
                    let startOffset: CGFloat = opening ? restOffset : 0, endOffset: CGFloat = opening ? 0 : restOffset
                    let plan = NotchMotion.Plan(from: from, to: to)
                    let axis = NotchMotion.Axis(start: from.width, end: to.width, horizontal: true)
                    for (size, fraction) in zip(plan.sizes, plan.keyTimes) {
                        let progress = CGFloat(fraction == 1 ? 1 : axis.fraction(at: fraction * plan.duration))
                        var shift = CGAffineTransform(translationX: startOffset + (endOffset - startOffset) * progress, y: 0)
                        let path = NotchContour.path(size: size, in: frame.size).copy(using: &shift)!
                        let box = path.boundingBoxOfPath
                        expectEqual(box.maxY, frame.height)
                        #expect(box.minX <= wing.minX + 0.001 && box.maxX >= wing.maxX - 0.001 && box.minY <= wing.minY + 0.001)
                        for corner in [CGPoint(x: frog.minX, y: frog.minY), CGPoint(x: frog.maxX, y: frog.minY),
                                       CGPoint(x: frog.minX, y: frog.maxY), CGPoint(x: frog.maxX, y: frog.maxY)] {
                            #expect(path.contains(corner))
                        }
                    }
                }
            }
        }
    }
}
