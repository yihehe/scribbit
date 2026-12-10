import Foundation
import CoreGraphics

/// Where the hover dismiss countdown starts and where it reaches full speed,
/// in points from the note's edge, as one track with two handles. The margin
/// applies at the sides; below the note it is half as deep, like the original
/// 48 / 24 pt grace area.
///
/// The track's ends are the extremes: a margin at the far end means the note
/// never closes on pointer exit (click outside or Escape still close it), and a
/// full-speed handle on the margin means it closes at full speed as soon as the
/// pointer is past the margin.
public struct DismissZone: Equatable {
    public static let trackLength: CGFloat = 400
    public static let step: CGFloat = 8
    public static let standard = DismissZone(margin: 48, fullSpeed: 352)

    public let margin: CGFloat
    public let fullSpeed: CGFloat
    public init(margin: CGFloat, fullSpeed: CGFloat) {
        func snap(_ value: CGFloat, fallback: CGFloat) -> CGFloat {
            let finite = value.isFinite ? value : fallback
            return (min(Self.trackLength, max(0, finite)) / Self.step).rounded() * Self.step
        }
        self.margin = snap(margin, fallback: 48)
        self.fullSpeed = max(self.margin, snap(fullSpeed, fallback: 352))
    }
    /// False when the margin is at the far end: click outside only.
    public var closesOnExit: Bool { margin < Self.trackLength }
    /// Distance past the margin over which closing speeds up; zero is
    /// full speed immediately.
    public var ramp: CGFloat { fullSpeed - margin }
    public var marginLabel: String { closesOnExit ? Self.label(margin) : "Click outside only" }
    public static func label(_ points: CGFloat) -> String { String(format: "%.0f pt", points) }
}

/// A dismiss meter for hover-opened notes. While the pointer is outside the
/// safe area it fills at a rate that grows with distance; the note closes when
/// it is full. Time already spent far away still counts after the pointer
/// comes back closer, and re-entering the safe area empties it.
///
/// Event driven, not polled: each pointer update integrates the time since the
/// previous one at that previous distance, then returns how long until the
/// meter would fill if the pointer stayed put. The caller schedules one
/// deadline and calls `update` again when it fires.
public struct DismissMeter {
    /// Seconds to close just past the margin, halfway along the ramp, and from
    /// the full-speed point on. Linear between, flat beyond.
    public static let curve: [(fraction: CGFloat, seconds: Double)] = [(0, 0.9), (0.5, 0.4), (1, 0.12)]
    /// Recent typing in the note holds the meter for this long.
    public static let typingHold = 1.0

    /// `distance` is measured past the margin. A zero ramp is full speed.
    public static func secondsToClose(distance: CGFloat, ramp: CGFloat) -> Double? {
        guard distance > 0 else { return nil }
        guard ramp > 0 else { return curve[curve.count - 1].seconds }
        let fraction = distance / ramp
        guard let upper = curve.firstIndex(where: { $0.fraction >= fraction }) else { return curve[curve.count - 1].seconds }
        if upper == 0 { return curve[0].seconds }
        let a = curve[upper - 1], b = curve[upper]
        let t = Double((fraction - a.fraction) / (b.fraction - a.fraction))
        return a.seconds + (b.seconds - a.seconds) * t
    }

    public var zone: DismissZone
    public private(set) var fill = 0.0
    private var last: (time: Double, distance: CGFloat)?

    public init(zone: DismissZone = .standard) { self.zone = zone }

    public mutating func reset() { fill = 0; last = nil }

    /// Records the pointer `distance` points past the safe area (zero or less
    /// is inside) at time `now`. The meter does not fill before `heldUntil`.
    /// Returns seconds from `now` until the meter is full, or nil when it will
    /// not fill: inside the safe area, or click outside only.
    public mutating func update(distance: CGFloat, at now: Double, heldUntil: Double = -.infinity) -> Double? {
        guard distance > 0, zone.closesOnExit else { reset(); return nil }
        if let last, let seconds = Self.secondsToClose(distance: last.distance, ramp: zone.ramp) {
            let from = max(last.time, heldUntil)
            if now > from { fill = min(1, fill + (now - from) / seconds) }
        }
        last = (now, distance)
        guard let seconds = Self.secondsToClose(distance: distance, ramp: zone.ramp) else { return nil }
        return max(0, heldUntil - now) + (1 - fill) * seconds
    }
}
