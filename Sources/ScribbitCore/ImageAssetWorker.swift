import Foundation
import Darwin

public struct ImageAssetInventory: Sendable {
    public let references: Set<ManagedImageReference>
    public let availableBytes: Int
    public let unavailable: Set<ManagedImageReference>
    /// Set when verification stopped early because the note is over budget; the
    /// unchecked remainder is then reported unavailable without being missing.
    public internal(set) var exceedsBudget = false
    /// New imports: a missing or unauthorized existing image does not block
    /// adding another; only the reference-count and byte budgets do.
    public var canAttemptImport: Bool {
        !exceedsBudget && references.count <= ImageAssetLimits.referencedCount
            && availableBytes <= ImageAssetLimits.referencedBytes
    }
    /// Portable copy and same-note paste need every referenced file present.
    public var allAvailable: Bool { unavailable.isEmpty && canAttemptImport }
    public var permitsImport: Bool {
        !exceedsBudget && references.count < ImageAssetLimits.referencedCount
            && availableBytes < ImageAssetLimits.referencedBytes
    }
}

/// One executor owns decoding and filesystem work. Neither Markdown storage nor
/// the text session moves here. Security-scoped grants remain caller-owned and
/// must outlive each awaited operation. There are no filesystem paths in browser
/// capabilities; every candidate reference is parsed natively before using it.
public actor ImageAssetWorker {
    public init() {}
    public func inventory(_ references: Set<ManagedImageReference>, authorizedParent: URL) throws -> ImageAssetInventory {
        let directory = try ImageAssetDirectory(authorizedParent: authorizedParent)
        var bytes = 0, unavailable = Set<ManagedImageReference>(), checked=Set<ManagedImageReference>()
        // Bound resource work even for externally edited oversized notes. Keep
        // references intact, but disable import rather than blocking text saves.
        guard references.count <= ImageAssetLimits.referencedCount else {
            return ImageAssetInventory(references: references, availableBytes: 0, unavailable: references, exceedsBudget: true)
        }
        for reference in references {
            guard !Task.isCancelled else { throw ImageAssetError.cancelled }
            do {
                let data = try directory.verifiedData(for: reference)
                bytes += data.count
            } catch { unavailable.insert(reference) }
            checked.insert(reference)
            if bytes >= ImageAssetLimits.referencedBytes, checked.count < references.count {
                return ImageAssetInventory(references:references,availableBytes:bytes,unavailable:unavailable.union(references.subtracting(checked)),exceedsBudget:true)
            }
        }
        return ImageAssetInventory(references: references, availableBytes: bytes, unavailable: unavailable)
    }
    public func importImage(_ input: Data, root: String, references: Set<ManagedImageReference>, authorizedParent: URL) throws -> ManagedImageReference {
        let directory = try ImageAssetDirectory(authorizedParent: authorizedParent)
        let current = try inventory(references, authorizedParent: authorizedParent)
        guard current.canAttemptImport else { throw ImageAssetError.importQuota }
        let png = try ImageNormalizer.png(input, cancelled: { Task.isCancelled })
        let candidate = try ManagedImageReference(root: root, hash: ImageAssetDirectory.hash(png))
        // Repeated insertion reuses one unique asset and does not double count.
        if !references.contains(candidate) {
            guard references.count < ImageAssetLimits.referencedCount,
                  current.availableBytes <= ImageAssetLimits.referencedBytes - png.count else { throw ImageAssetError.importQuota }
        }
        return try directory.publish(png: png, root: root, cancelled: { Task.isCancelled })
    }
    /// Assets first, only the exact enumerated references. The caller still
    /// creates a new destination note LAST using exclusive creation; never call
    /// this a transaction across note and assets or remove published orphans.
    public func copyAssets(_ references: Set<ManagedImageReference>, sourceParent: URL, destinationParent: URL) throws {
        let source = try ImageAssetDirectory(authorizedParent: sourceParent)
        let destination = try ImageAssetDirectory(authorizedParent: destinationParent)
        for reference in references.sorted(by: { $0.source < $1.source }) {
            guard !Task.isCancelled else { throw ImageAssetError.cancelled }
            let data = try source.verifiedData(for: reference)
            let copied = try destination.publish(png: data, root: reference.root, cancelled: { Task.isCancelled })
            guard copied == reference else { throw ImageAssetError.contentMismatch }
        }
    }
    public func importImageBase64(_ encoded:String,declaredSize:Int,root:String,references:Set<ManagedImageReference>,authorizedParent:URL) throws -> ManagedImageReference {
        guard !Task.isCancelled else { throw ImageAssetError.cancelled }
        guard encoded.utf8.count <= ((ImageAssetLimits.encodedBytes + 2) / 3) * 4,
              declaredSize > 0, declaredSize <= ImageAssetLimits.encodedBytes,
              let data = Data(base64Encoded:encoded), data.count == declaredSize else { throw ImageAssetError.encodedLimit }
        return try importImage(data,root:root,references:references,authorizedParent:authorizedParent)
    }
    public func importImageFile(_ url:URL,root:String,references:Set<ManagedImageReference>,authorizedParent:URL) throws -> ManagedImageReference {
        guard url.isFileURL, !url.path.unicodeScalars.contains(where:{$0.value == 0}) else { throw ImageAssetError.unsupportedImage }
        let fd = Darwin.open(url.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw ImageAssetError.unsafeFile }
        defer { Darwin.close(fd) }
        var before = stat()
        guard fstat(fd,&before) == 0, before.st_mode & S_IFMT == S_IFREG,
              before.st_size > 0, before.st_size <= ImageAssetLimits.encodedBytes else { throw ImageAssetError.encodedLimit }
        var data = Data(), buffer = [UInt8](repeating:0,count:65536)
        while true {
            guard !Task.isCancelled else { throw ImageAssetError.cancelled }
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress,$0.count) }
            if count < 0 { if errno == EINTR { continue }; throw ImageAssetError.io(errno) }
            if count == 0 { break }
            guard data.count <= ImageAssetLimits.encodedBytes-count else { throw ImageAssetError.encodedLimit }
            data.append(contentsOf:buffer.prefix(count))
        }
        var after = stat()
        guard fstat(fd,&after) == 0, before.st_size == after.st_size, data.count == before.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw ImageAssetError.contentMismatch }
        return try importImage(data,root:root,references:references,authorizedParent:authorizedParent)
    }
    public func copyNote(_ source:String,references:Set<ManagedImageReference>,sourceParent:URL,destination:URL) throws {
        guard destination.isFileURL else { throw ImageAssetError.invalidGrant }
        let sourceInventory=try inventory(references,authorizedParent:sourceParent)
        guard sourceInventory.allAvailable else {throw ImageAssetError.copyQuota}
        // The directory walker refuses every symlinked component, so resolve the
        // user-chosen destination folder (e.g. /tmp) once, here, as the grant did.
        let destinationParent=destination.deletingLastPathComponent().resolvingSymlinksInPath()
        try copyAssets(references,sourceParent:sourceParent,destinationParent:destinationParent)
        guard !Task.isCancelled else { throw ImageAssetError.cancelled }
        try ImageAssetDirectory(authorizedParent:destinationParent).publishNewNote(Data(source.utf8),filename:destination.lastPathComponent)
    }

}
