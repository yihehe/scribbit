import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ImagePreview: Sendable {
    public let png: Data
    public let width: Int
    public let height: Int
    public var decodedCost: Int { width * height * 4 }
}

/// Serial bounded thumbnail work, independent of the text-session worker. The
/// LRU holds encoded PNGs, charged for encoded bytes or decoded RGBA size,
/// whichever is larger.
/// No full-sized decoded image is retained. Cache hits still verify the original
/// immutable file so external deletion/replacement never becomes read authority.
public actor ImagePreviewRenderer {
    private struct Entry { let preview: ImagePreview; let cost: Int; var used: UInt64 }
    private var entries: [String: Entry] = [:]
    private var clock: UInt64 = 0
    private var cost = 0
    public init() {}
    public func clear() { entries.removeAll(); cost = 0 }
    public var cachedCost: Int { cost }
    public func thumbnail(_ reference: ManagedImageReference, authorizedParent: URL, generation: String) throws -> ImagePreview {
        guard !Task.isCancelled else { throw ImageAssetError.cancelled }
        let directory = try ImageAssetDirectory(authorizedParent: authorizedParent)
        let data = try directory.verifiedData(for: reference)
        let key = generation + "\n" + authorizedParent.path + "\n" + reference.source
        clock &+= 1
        if var entry = entries[key] { entry.used = clock; entries[key] = entry; return entry.preview }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= ImageAssetLimits.edge, height <= ImageAssetLimits.edge,
              width <= ImageAssetLimits.pixels / height else { throw ImageAssetError.unsupportedImage }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: ImageAssetLimits.thumbnailEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary), image.width <= ImageAssetLimits.thumbnailEdge, image.height <= ImageAssetLimits.thumbnailEdge else {
            throw ImageAssetError.unsupportedImage
        }
        guard !Task.isCancelled else { throw ImageAssetError.cancelled }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw ImageAssetError.unsupportedImage
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), output.length <= ImageAssetLimits.storedBytes else {
            throw ImageAssetError.storedLimit
        }
        guard !Task.isCancelled else { throw ImageAssetError.cancelled }
        let preview = ImagePreview(png: output as Data, width: image.width, height: image.height)
        // Encoded profile/compression overhead can exceed a tiny image's RGBA
        // allocation. Charge the larger value, and don't retain oversized output.
        let charge = max(preview.decodedCost, preview.png.count)
        guard charge <= ImageAssetLimits.previewCacheBytes else { return preview }
        while cost + charge > ImageAssetLimits.previewCacheBytes,
              let oldest = entries.min(by: { $0.value.used < $1.value.used }) {
            cost -= oldest.value.cost
            entries.removeValue(forKey: oldest.key)
        }
        entries[key] = Entry(preview: preview, cost: charge, used: clock)
        cost += charge
        return preview
    }
}
