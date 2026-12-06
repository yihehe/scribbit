import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics

/// CPU/decoding work. Call on the serial asset worker, never the main actor.
/// No user files are opened here; only bounded input supplied after preflight.
public enum ImageNormalizer {
    /// Header/frame preflight for immutable stored bytes, including assets
    /// supplied by source-edited notes. Hash validity alone is not PNG validity.
    public static func validateStoredPNG(_ data: Data) throws {
        guard !data.isEmpty, data.count <= ImageAssetLimits.storedBytes else { throw ImageAssetError.storedLimit }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw ImageAssetError.unsupportedImage }
        guard width <= ImageAssetLimits.edge, height <= ImageAssetLimits.edge,
              width <= ImageAssetLimits.pixels / height else { throw ImageAssetError.pixelLimit }
    }

    public static func png(_ input: Data, cancelled: () -> Bool = { false }) throws -> Data {
        guard !cancelled() else { throw ImageAssetError.cancelled }
        guard !input.isEmpty, input.count <= ImageAssetLimits.encodedBytes else { throw ImageAssetError.encodedLimit }
        guard let source = CGImageSourceCreateWithData(input as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier].contains(type),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw ImageAssetError.unsupportedImage }
        guard width <= ImageAssetLimits.edge, height <= ImageAssetLimits.edge,
              width <= ImageAssetLimits.pixels / height else { throw ImageAssetError.pixelLimit }
        // Transform orientation without reducing resolution. Decode only after
        // dimensions/frame count are admitted. No input metadata is forwarded.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { throw ImageAssetError.unsupportedImage }
        guard !cancelled() else { throw ImageAssetError.cancelled }
        let orientation = (properties[kCGImagePropertyOrientation] as? Int) ?? 1
        let swap = (5...8).contains(orientation)
        guard image.width == (swap ? height : width), image.height == (swap ? width : height) else {
            throw ImageAssetError.unsupportedImage
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw ImageAssetError.unsupportedImage
        }
        // CGImage retains its color space; ImageIO emits the required profile.
        // Explicit orientation is now up; EXIF/GPS/source dictionaries are absent.
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 1] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageAssetError.unsupportedImage }
        guard output.length <= ImageAssetLimits.storedBytes else { throw ImageAssetError.storedLimit }
        guard !cancelled() else { throw ImageAssetError.cancelled }
        return output as Data
    }
}
