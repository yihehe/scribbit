import CoreGraphics
import Foundation

public struct NotchGeometry: Equatable {
    public let screen: CGRect
    public let cameraWidth: CGFloat
    public let topInset: CGFloat
    /// Validated NoteHeight for the open content area.
    public let noteHeight: CGFloat
    public init(screen: CGRect, cameraWidth: CGFloat, topInset: CGFloat,
                noteHeight: Double = NoteHeight.defaultValue) {
        self.screen = screen
        self.cameraWidth = max(0, cameraWidth)
        self.topInset = max(0, topInset)
        self.noteHeight = CGFloat(NoteHeight.normalized(noteHeight))
    }
    /// On unnotched displays, use a small top-center hot zone. Include six points
    /// below a physical notch so the trigger is reachable without entering the camera.
    public var trigger: CGRect {
        let width = min(screen.width, max(120, cameraWidth + 12))
        let height = max(8, topInset + 6)
        return CGRect(x: screen.midX - width / 2, y: screen.maxY - height, width: width, height: height)
    }
    public func triggerContains(_ point: CGPoint) -> Bool {
        CGRect(origin: .zero, size: trigger.size).contains(CGPoint(x: point.x - trigger.minX, y: trigger.maxY - point.y))
    }
    /// One black, asymmetric resting surface: a left wing joined to the cutout.
    public var indicator: CGRect {
        let wing = min(36, max(0, (screen.width - collapsedSize.width - 24) / 2))
        let height = max(24, topInset)
        return CGRect(x: screen.midX - collapsedSize.width / 2 - wing,
                      y: screen.maxY - height, width: collapsedSize.width + wing, height: height)
    }
    public var indicatorIcon: CGRect {
        let wing = indicator.width - collapsedSize.width
        return CGRect(x: indicator.minX + wing / 2 - 7, y: indicator.midY - 7, width: 14, height: 14)
    }
    public func indicatorContains(_ point: CGPoint) -> Bool {
        if point.y == indicator.maxY, point.x >= indicator.minX, point.x < indicator.maxX { return true }
        let local = CGPoint(x: point.x - indicator.minX, y: point.y - indicator.minY)
        return NotchContour.path(size: indicator.size, in: indicator.size).contains(local)
    }
    public func restingSize(showsWing: Bool) -> CGSize { showsWing ? indicator.size : collapsedSize }
    public func restingOffset(showsWing: Bool) -> CGFloat { showsWing ? indicator.midX - screen.midX : 0 }
    public var contentTop: CGFloat { max(24, topInset) + 8 }
    public var collapsedSize: CGSize {
        CGSize(width: max(1, min(screen.width - 24, max(120, cameraWidth + 12))), height: max(8, topInset))
    }
    public var expandedSize: CGSize {
        CGSize(width: min(660, max(1, screen.width - 48)),
               height: min(noteHeight + contentTop + 12, max(1, screen.height - 36)))
    }
    /// A pointer-only grace area around the open surface. This does not change
    /// the closed trigger, visible contour, native window, or click hit testing.
    /// `margin` applies at the sides, half as deep below.
    public func hoverRetentionFrame(margin: CGFloat) -> CGRect {
        let surface = CGRect(x: screen.midX - expandedSize.width / 2,
                             y: screen.maxY - expandedSize.height,
                             width: expandedSize.width, height: expandedSize.height)
        return surface.insetBy(dx: -margin, dy: -margin / 2).intersection(screen)
    }
    public var hoverRetentionFrame: CGRect { hoverRetentionFrame(margin: DismissZone.standard.margin) }
    public func hoverRetentionContains(_ point: CGPoint, margin: CGFloat = DismissZone.standard.margin) -> Bool {
        let frame = hoverRetentionFrame(margin: margin)
        // Include the physical screen's exact top edge like triggerContains.
        return !frame.isNull && point.x >= frame.minX && point.x <= frame.maxX
            && point.y >= frame.minY && point.y <= frame.maxY
    }
    /// Straight-line points from `point` to the nearest edge of the grace
    /// area; zero inside it. Feeds the hover dismiss meter.
    public func hoverRetentionDistance(_ point: CGPoint, margin: CGFloat = DismissZone.standard.margin) -> CGFloat {
        if hoverRetentionContains(point, margin: margin) { return 0 }
        let frame = hoverRetentionFrame(margin: margin)
        guard !frame.isNull else { return .infinity }
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return max(.leastNonzeroMagnitude, (dx * dx + dy * dy).squareRoot())
    }
    /// Reserve the spring overshoot once, never resize the window on each frame.
    public func panelFrame() -> CGRect {
        let size = CGSize(width: expandedSize.width + 24, height: expandedSize.height + 12)
        return CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height,
                      width: size.width, height: size.height)
    }

    /// NSWindowDelegate sheet attachment uses window coordinates. Keep its top
    /// below the same camera-safe boundary as note content, on any display.
    public func sheetAttachmentRect(in windowFrame: CGRect, proposed: CGRect) -> CGRect {
        let safeY = screen.maxY - contentTop - windowFrame.minY
        return CGRect(x: proposed.minX, y: max(0, min(proposed.minY, safeY)),
                      width: proposed.width, height: 0)
    }

}

/// What one display's resting wing shows. Wing windows are never ordered or
/// rebuilt during a transition: the wing on the note's display stays under the
/// note panel as the fixed top anchor, and the panel's own silhouette covers it.
public enum RestingWing: Equatable {
    public enum Note { case closed, arriving, covering }
    /// Wing and frog.
    case resting
    /// Under the note panel: wing kept, frog hidden so collapse can fade it in.
    case covered
    /// The note is open on another display.
    case hidden
    public static func state(note: Note, hostsNote: Bool) -> RestingWing {
        switch note {
        case .closed: return .resting
        // The opaque panel hides the frog on its first frame; hiding it here
        // would blank it a frame early.
        case .arriving: return hostsNote ? .resting : .hidden
        case .covering: return hostsNote ? .covered : .hidden
        }
    }
    /// The frog's fade back in after collapse, on the transition clock so the
    /// Animation speed setting scales it like the rest of the motion. Reduce
    /// Motion keeps it fixed, like the presenter's fixed Reduce Motion fade.
    public static func fadeDuration(animationSpeed: Double, reduceMotion: Bool) -> Double {
        reduceMotion ? 0.12 : AnimationSpeed.duration(0.12, rate: animationSpeed)
    }
    public var windowAlpha: CGFloat { self == .hidden ? 0 : 1 }
    public var frogAlpha: CGFloat { self == .resting ? 1 : 0 }
}

/// One dwell per entry; closing while still over the notch cannot reopen it.
public struct HoverGate {
    public private(set) var target: Int?
    private var suppressed = false
    public init() {}
    public mutating func move(to next: Int?) -> Bool {
        if next == nil { target = nil; suppressed = false; return false }
        guard !suppressed, next != target else { return false }
        target = next
        return true
    }
    public mutating func suppressUntilExit() { suppressed = true; target = nil }
    public func canOpen(_ candidate: Int) -> Bool { !suppressed && target == candidate }
}
