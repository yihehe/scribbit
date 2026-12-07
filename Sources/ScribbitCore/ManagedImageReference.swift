import Foundation

public enum ImageAssetError: LocalizedError, Equatable {
    case invalidReference, invalidFolder, unsupportedImage, encodedLimit, pixelLimit, storedLimit
    case unsafeFile, contentMismatch, io(Int32), cancelled, importQuota, destinationExists, copyQuota
    public var errorDescription: String? {
        switch self {
        case .invalidReference: return "Image references must name a direct .assets folder and a lowercase SHA-256 PNG file."
        case .invalidFolder: return "The note is not in a local folder, so images cannot be stored next to it."
        case .unsupportedImage: return "Choose one static PNG, JPEG or TIFF image."
        case .encodedLimit: return "The input image exceeds 16 MiB. Export a smaller image and try again."
        case .pixelLimit: return "The image exceeds 16 megapixels or 8192 pixels per edge. Resize it and try again."
        case .storedLimit: return "The normalized PNG exceeds 32 MiB. Resize the image and try again."
        case .unsafeFile: return "The image location is not a regular file in a safe sidecar folder."
        case .contentMismatch: return "The stored image does not match its hash. No existing file was overwritten."
        case .io: return "The image could not be read or published. The document was not changed."
        case .copyQuota: return "Portable copy requires at most 50 verified images and 256 MiB of referenced assets. Restore missing images or reduce the copy before retrying. No new note was written."
        case .destinationExists: return "An image-bearing copy requires a new filename. No existing note was overwritten."
        case .importQuota: return "Further image imports require fewer than 50 verified images and at most 256 MiB of referenced images. Existing references and text are retained."
        case .cancelled: return "Image import was cancelled."
        }
    }
}

/// Decode the root component exactly once, then pass the validated component
/// directly to openat. Never decode a filesystem component a second time.
public struct ManagedImageReference: Hashable, Sendable {
    public let root: String
    public let hash: String
    public let source: String
    public var filename: String { hash + ".png" }
    public init(_ source: String) throws {
        guard source.utf8.count <= 2048, !source.contains("\\"),
              !source.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw ImageAssetError.invalidReference
        }
        let parts = source.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].contains(":"), !parts[0].contains("?"), !parts[0].contains("#"),
              let root = String(parts[0]).removingPercentEncoding else { throw ImageAssetError.invalidReference }
        let file = String(parts[1])
        guard Self.validRoot(root), file.count == 68, file.hasSuffix(".png") else { throw ImageAssetError.invalidReference }
        let hash = String(file.dropLast(4))
        guard hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw ImageAssetError.invalidReference
        }
        self.root = root; self.hash = hash; self.source = source
    }
    /// Newly generated references encode reserved root characters. Existing
    /// Markdown keeps its original source spelling independently of path access.
    public init(root: String, hash: String) throws {
        guard Self.validRoot(root) else { throw ImageAssetError.invalidReference }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/%:?#\\")
        guard let encoded = root.addingPercentEncoding(withAllowedCharacters: allowed) else { throw ImageAssetError.invalidReference }
        try self.init(encoded + "/" + hash + ".png")
    }
    public static func root(forNoteStem stem: String) throws -> String {
        let result = stem + ".assets"
        guard validRoot(result) else { throw ImageAssetError.invalidReference }
        return result
    }
    private static func validRoot(_ value: String) -> Bool {
        guard value.utf8.count <= 255, value.hasSuffix(".assets"), value != ".assets",
              !value.contains("/"), !value.contains("\\"),
              !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return false }
        return true
    }
    /// Cheap pre-check for Save a Copy: every managed reference contains its
    /// 64-character lowercase hex hash literally (Markdown backslash escapes
    /// apply only to punctuation). Text without such a run cannot reference a
    /// managed image, so it keeps the ordinary copy path. Hiding a hash behind
    /// HTML character references is not supported and is not detected.
    public static func mayAppear(in source: String) -> Bool {
        var run = 0
        for byte in source.utf8 {
            if (48...57).contains(byte) || (97...102).contains(byte) {
                run += 1
                if run >= 64 { return true }
            } else { run = 0 }
        }
        return false
    }
    /// Open-time check: does this source contain something shaped like a
    /// managed image reference ("<root>assets/<64 lowercase hex>.png")? Used to
    /// require the folder grant before opening. A false positive only asks for
    /// access; it never grants or creates anything.
    public static func appearsManaged(in source: String) -> Bool {
        let bytes = Array(source.utf8), suffix = Array("assets/".utf8), png = Array(".png".utf8)
        func isHex(_ byte: UInt8) -> Bool { (48...57).contains(byte) || (97...102).contains(byte) }
        var index = suffix.count
        while index + 64 + png.count <= bytes.count {
            if bytes[index - 1] == 47, bytes[(index - suffix.count)..<index].elementsEqual(suffix),
               bytes[index..<(index + 64)].allSatisfy(isHex),
               bytes[(index + 64)..<(index + 64 + png.count)].elementsEqual(png) { return true }
            index += 1
        }
        return false
    }
    public static func == (left: Self, right: Self) -> Bool { left.root == right.root && left.hash == right.hash }
    public func hash(into hasher: inout Hasher) { hasher.combine(root); hasher.combine(hash) }
}

public enum ImageAssetLimits {
    public static let encodedBytes = 16 * 1024 * 1024
    public static let storedBytes = 32 * 1024 * 1024
    public static let pixels = 16_000_000
    public static let edge = 8192
    public static let referencedCount = 50
    public static let referencedBytes = 256 * 1024 * 1024
    public static let thumbnailEdge = 1600
    public static let previewCacheBytes = 24 * 1024 * 1024
}
