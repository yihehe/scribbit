import Foundation
import CryptoKit
import Darwin

/// Narrow syscall seam for deterministic partial-write and replacement-race
/// tests. The app's public initializer always uses the real public POSIX APIs.
struct ImageAssetIO {
    var write: (Int32,UnsafeRawPointer?,Int)->Int = {Darwin.write($0,$1,$2)}
    var sync: (Int32)->Int32 = {Darwin.fsync($0)}
    var link: (Int32,String,Int32,String)->Int32 = {linkat($0,$1,$2,$3,0)}
    static var live: ImageAssetIO {ImageAssetIO()}
}

/// Owns a directory FD opened component-by-component without following symlinks.
/// The parent is the note's own folder, passed already symlink-resolved.
/// Scribbit is not sandboxed, so no separate folder grant is involved.
/// This type does no bookmark lookup, no recursive enumeration and no deletion
/// except its own private unpublished staging file. Use from one serial worker.
public final class ImageAssetDirectory {
    private let parent: Int32
    private let location: URL
    private let io: ImageAssetIO
    public convenience init(authorizedParent url: URL) throws {try self.init(authorizedParent:url,io:.live)}
    /// The real path of a note's folder, as this walker needs it: every
    /// component resolved, including /tmp -> /private/tmp. URL's
    /// resolvingSymlinksInPath strips /private again, which would leave the
    /// /tmp symlink for openParent to refuse. Falls back to the standardized
    /// URL when the folder cannot be resolved; opening it then fails safely.
    public static func resolvedFolder(_ url: URL) -> URL {
        guard url.isFileURL, let real = realpath(url.path, nil) else { return url.standardizedFileURL }
        defer { free(real) }
        return URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }
    init(authorizedParent url:URL,io:ImageAssetIO) throws {
        parent=try Self.openParent(url);location=url;self.io=io
    }
    private static func openParent(_ url: URL) throws -> Int32 {
        guard url.isFileURL, url.path.hasPrefix("/"), url.query == nil, url.fragment == nil else { throw ImageAssetError.invalidFolder }
        let components = url.path.split(separator: "/", omittingEmptySubsequences: true)
        var fd = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw ImageAssetError.io(errno) }
        do {
            for component in components {
                guard component != ".", component != ".." else { throw ImageAssetError.invalidFolder }
                let next = openat(fd, String(component), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw ImageAssetError.unsafeFile }
                Darwin.close(fd); fd = next
            }
            return fd
        } catch { Darwin.close(fd); throw error }
    }
    private func parentStillLinked() throws {
        let named = try Self.openParent(location)
        defer { Darwin.close(named) }
        var heldStat = stat(), namedStat = stat()
        guard fstat(parent, &heldStat) == 0, fstat(named, &namedStat) == 0,
              heldStat.st_dev == namedStat.st_dev, heldStat.st_ino == namedStat.st_ino else {
            throw ImageAssetError.unsafeFile
        }
    }
    deinit { Darwin.close(parent) }
    private func directory(_ root: String, create: Bool) throws -> Int32 {
        try parentStillLinked()
        // Reuse the strict parser so roots cannot become arbitrary openat paths.
        _ = try ManagedImageReference(root: root, hash: String(repeating: "0", count: 64))
        if create, mkdirat(parent, root, 0o700) != 0, errno != EEXIST { throw ImageAssetError.io(errno) }
        let fd = openat(parent, root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw ImageAssetError.unsafeFile }
        return fd
    }
    private func stillLinked(_ fd: Int32, root: String) throws {
        try parentStillLinked()
        var held = stat(), named = stat()
        guard fstat(fd, &held) == 0, fstatat(parent, root, &named, AT_SYMLINK_NOFOLLOW) == 0,
              held.st_dev == named.st_dev, held.st_ino == named.st_ino,
              named.st_mode & S_IFMT == S_IFDIR else { throw ImageAssetError.unsafeFile }
    }
    public static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func read(_ reference: ManagedImageReference, from directory: Int32) throws -> Data {
        let fd = openat(directory, reference.filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw ImageAssetError.unsafeFile }
        defer { Darwin.close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              before.st_size > 0, before.st_size <= ImageAssetLimits.storedBytes else { throw ImageAssetError.unsafeFile }
        var result = Data(), buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count < 0 { if errno == EINTR { continue }; throw ImageAssetError.io(errno) }
            if count == 0 { break }
            guard result.count <= ImageAssetLimits.storedBytes - count else { throw ImageAssetError.storedLimit }
            result.append(contentsOf: buffer.prefix(count))
        }
        var after = stat()
        // Concurrent identical publishers remove their private staging hardlink
        // after linking the final inode. That changes ctime/link count, not data.
        // Keep bounded size/mtime checks and exact content hash as authority.
        guard fstat(fd, &after) == 0, before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              result.count == before.st_size,
              Self.hash(result) == reference.hash else { throw ImageAssetError.contentMismatch }
        try ImageNormalizer.validateStoredPNG(result)
        return result
    }
    public func verifiedData(for reference: ManagedImageReference) throws -> Data {
        let fd = try directory(reference.root, create: false)
        defer { Darwin.close(fd) }
        let data = try read(reference, from: fd)
        try stillLinked(fd, root: reference.root)
        return data
    }
    /// Immutable publication via linkat: POSIX link creation fails with EEXIST,
    /// unlike rename, and never exposes a partially written final filename.
    /// Existing files are reused only after bounded exact-byte verification.
    /// Cancellation after publication deliberately leaves the published orphan.
    public func publish(png: Data, root: String, cancelled: () -> Bool = { false }) throws -> ManagedImageReference {
        guard !cancelled() else { throw ImageAssetError.cancelled }
        try ImageNormalizer.validateStoredPNG(png)
        let reference = try ManagedImageReference(root: root, hash: Self.hash(png))
        let dir = try directory(root, create: true)
        defer { Darwin.close(dir) }
        let temporary = ".scribbit-" + UUID().uuidString
        let fd = openat(dir, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ImageAssetError.io(errno) }
        defer {
            // Do not clean up a different entry moved over our staging name.
            var held = stat(), named = stat()
            if fstat(fd, &held) == 0, fstatat(dir, temporary, &named, AT_SYMLINK_NOFOLLOW) == 0,
               held.st_dev == named.st_dev, held.st_ino == named.st_ino {
                unlinkat(dir, temporary, 0)
            }
            Darwin.close(fd)
        }
        try png.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                guard !cancelled() else { throw ImageAssetError.cancelled }
                let count = io.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 { if errno == EINTR { continue }; throw ImageAssetError.io(errno) }
                guard count > 0 else { throw ImageAssetError.io(EIO) }
                offset += count
            }
        }
        guard io.sync(fd) == 0 else { throw ImageAssetError.io(errno) }
        guard !cancelled() else { throw ImageAssetError.cancelled }
        try stillLinked(dir, root: root)
        if io.link(dir,temporary,dir,reference.filename) != 0 {
            guard errno == EEXIST else { throw ImageAssetError.io(errno) }
        }
        // Also verify a newly linked name. A hostile writer can replace the
        // staging pathname between write and linkat, or mutate the destination;
        // neither case may authorize a document reference from the held writer FD.
        guard try read(reference, from: dir) == png else { throw ImageAssetError.contentMismatch }
        guard io.sync(dir) == 0 else { throw ImageAssetError.io(errno) }
        try stillLinked(dir, root: root)
        guard !cancelled() else { throw ImageAssetError.cancelled }
        return reference
    }
}

extension ImageAssetDirectory {
    /// New image-bearing note LAST. Never overwrite an existing destination,
    /// even if a Save panel previously offered Replace. Source bytes are exact.
    public func publishNewNote(_ bytes: Data, filename: String) throws {
        guard bytes.count <= DiskNoteStore.maximumBytes, !filename.isEmpty, filename.utf8.count <= 255,
              filename != ".", filename != "..", !filename.contains("/"), !filename.contains("\\"),
              !filename.unicodeScalars.contains(where: {$0.value < 32 || $0.value == 127}) else { throw ImageAssetError.invalidReference }
        try parentStillLinked()
        let staging = ".scribbit-note-" + UUID().uuidString
        // 0666 minus umask matches the permissions of an ordinary Save a Copy.
        let fd = openat(parent,staging,O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o666)
        guard fd >= 0 else { throw ImageAssetError.io(errno) }
        defer {
            var held = stat(), named = stat()
            if fstat(fd,&held) == 0, fstatat(parent,staging,&named,AT_SYMLINK_NOFOLLOW) == 0,
               held.st_dev == named.st_dev, held.st_ino == named.st_ino { unlinkat(parent,staging,0) }
            Darwin.close(fd)
        }
        try bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                guard !Task.isCancelled else { throw ImageAssetError.cancelled }
                let count = io.write(fd,buffer.baseAddress!.advanced(by:offset),buffer.count-offset)
                if count < 0 { if errno == EINTR { continue }; throw ImageAssetError.io(errno) }
                guard count > 0 else { throw ImageAssetError.io(EIO) }; offset += count
            }
        }
        guard !Task.isCancelled else { throw ImageAssetError.cancelled }
        guard io.sync(fd) == 0 else { throw ImageAssetError.io(errno) }
        try parentStillLinked()
        guard io.link(parent,staging,parent,filename) == 0 else {
            if errno == EEXIST { throw ImageAssetError.destinationExists }
            throw ImageAssetError.io(errno)
        }
        let readFD = openat(parent,filename,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard readFD >= 0 else { throw ImageAssetError.unsafeFile }
        defer { Darwin.close(readFD) }
        var info = stat()
        guard fstat(readFD,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == bytes.count else { throw ImageAssetError.contentMismatch }
        var actual = Data(), buffer = [UInt8](repeating:0,count:65536)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(readFD,$0.baseAddress,$0.count) }
            if count < 0 { if errno == EINTR { continue }; throw ImageAssetError.io(errno) }
            if count == 0 { break }
            guard actual.count <= DiskNoteStore.maximumBytes - count else { throw NoteError.tooLarge }
            actual.append(contentsOf:buffer.prefix(count))
        }
        guard actual == bytes else { throw ImageAssetError.contentMismatch }
        guard io.sync(parent) == 0 else { throw ImageAssetError.io(errno) }
        try parentStillLinked()
    }
}
