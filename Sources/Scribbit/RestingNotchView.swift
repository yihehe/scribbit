import AppKit
import QuartzCore
import ScribbitCore

/// A left activity wing, joined to the physical cutout with one black contour.
/// The window ignores mouse clicks; the existing hover monitor owns discovery.
@MainActor
final class RestingNotchView: NSView {
    private let contour: CGPath
    private let icon: NSImageView
    private let layout: (wing: CGRect, frog: CGRect)
    var frogAlpha: CGFloat { icon.alphaValue }
    init(geometry: NotchGeometry) {
        let size = geometry.indicator.size
        contour = NotchContour.path(size: size, in: size)
        layout = (geometry.indicator, geometry.indicatorIcon)
        icon = NSImageView(frame: geometry.indicatorIcon.offsetBy(dx: -geometry.indicator.minX, dy: -geometry.indicator.minY))
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        let mask = CAShapeLayer()
        mask.frame = bounds
        mask.path = contour
        layer?.mask = mask
        icon.image = BrandAssets.notch
        icon.setAccessibilityLabel("Hover to open Scribbit")
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.85)
        addSubview(icon)
    }
    required init?(coder: NSCoder) { nil }
    var wingFrame: CGRect { layout.wing }
    func matches(_ geometry: NotchGeometry) -> Bool {
        layout.wing == geometry.indicator && layout.frog == geometry.indicatorIcon
    }
    func setFrogAlpha(_ alpha: CGFloat, fade duration: Double?) {
        guard let duration, icon.alphaValue != alpha else { icon.alphaValue = alpha; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            icon.animator().alphaValue = alpha
        }
    }
    func capture(to url: URL) throws { try NativeSnapshot.write(view: self, contour: contour, to: url) }
}
