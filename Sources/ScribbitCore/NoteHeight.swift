import Foundation

/// Height of the open note's content area in points, excluding the camera-safe
/// top band. NotchGeometry still caps the surface to the screen.
public enum NoteHeight {
    public static let defaultValue = 460.0
    public static let range = 280.0...860.0
    public static let step = 20.0

    public static func normalized(_ points: Double) -> Double {
        guard points.isFinite else { return defaultValue }
        let bounded = min(range.upperBound, max(range.lowerBound, points))
        let stepped = (bounded / step).rounded() * step
        return min(range.upperBound, max(range.lowerBound, stepped))
    }

    public static func label(_ points: Double) -> String {
        String(format: "%.0f pt", normalized(points))
    }
}
