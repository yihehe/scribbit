import Foundation
import CoreGraphics
import Testing
@testable import ScribbitCore

struct NoteHeightTests {
    @Test func normalizesToRangeAndStep() {
        #expect(NoteHeight.normalized(460) == 460)
        #expect(NoteHeight.normalized(471) == 480)
        #expect(NoteHeight.normalized(0) == NoteHeight.range.lowerBound)
        #expect(NoteHeight.normalized(10_000) == NoteHeight.range.upperBound)
        #expect(NoteHeight.normalized(.nan) == NoteHeight.defaultValue)
        #expect(NoteHeight.normalized(.infinity) == NoteHeight.defaultValue)
        #expect(NoteHeight.label(600) == "600 pt")
    }

    @Test func geometryUsesTheHeightAndStillFitsTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let standard = NotchGeometry(screen: screen, cameraWidth: 184, topInset: 32)
        #expect(standard.expandedSize.height == 460 + standard.contentTop + 12)
        let tall = NotchGeometry(screen: screen, cameraWidth: 184, topInset: 32, noteHeight: 700)
        #expect(tall.expandedSize.height == 700 + tall.contentTop + 12)
        #expect(tall.expandedSize.width == standard.expandedSize.width)
        #expect(tall.panelFrame().maxY == screen.maxY)
        let short = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1280, height: 720),
                                  cameraWidth: 0, topInset: 0, noteHeight: 860)
        #expect(short.expandedSize.height == CGFloat(684))
        let invalid = NotchGeometry(screen: screen, cameraWidth: 184, topInset: 32, noteHeight: .nan)
        #expect(invalid.expandedSize == standard.expandedSize)
    }
}
