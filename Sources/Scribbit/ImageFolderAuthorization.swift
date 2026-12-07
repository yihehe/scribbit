import Foundation

/// Separate from the selected-note bookmark. Only an explicit directory choice
/// may create this grant. A lease balances security-scoped access for worker I/O
/// and never owns/deletes user files. Not wired to import until lifecycle gates.
/// When opening a note should ask for its folder grant. Notes that already
/// reference managed images require it; otherwise it is offered once per note
/// and session on an explicit open, and insertion asks on demand after a decline.
enum ImageFolderOpenRequest: Equatable {
    case none, optional, required
    static func decide(hasGrant: Bool, hasImages: Bool, explicitOpen: Bool, declinedThisSession: Bool) -> Self {
        if hasGrant { return .none }
        if hasImages { return .required }
        return explicitOpen && !declinedThisSession ? .optional : .none
    }
}

final class ImageFolderAuthorization {
    final class Lease {
        let url: URL
        private let scoped: Bool
        init(url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
        deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
    }
    /// Compare folders by resolved path so a note reached through a symlinked
    /// directory (such as /tmp) matches the grant the user just made.
    static func canonicalPath(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
    static func bookmark(forChosenDirectory directory: URL, note: URL) throws -> Data {
        guard directory.isFileURL, note.isFileURL, canonicalPath(directory) == canonicalPath(note.deletingLastPathComponent()) else {
            throw CocoaError(.fileReadNoPermission)
        }
        let lease = Lease(url: directory)
        return try withExtendedLifetime(lease) {
            try lease.url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }
    static func resolve(_ bookmark: Data, note: URL) throws -> Lease {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, url.isFileURL, note.isFileURL, canonicalPath(url) == canonicalPath(note.deletingLastPathComponent()) else {
            throw CocoaError(.fileReadNoPermission)
        }
        return Lease(url: url)
    }
    /// Keep at most one grant per folder: replace any grant for the same folder,
    /// drop stale ones, keep unreachable ones (e.g. an unmounted volume), and cap
    /// the list so resolution on note open stays cheap.
    static func merged(_ existing: [Data], adding bookmark: Data, directory: URL, limit: Int = 32) -> [Data] {
        let path = canonicalPath(directory)
        let kept = existing.filter { data in
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else { return true }
            return !stale && canonicalPath(url) != path
        }
        return Array((kept + [bookmark]).suffix(limit))
    }
}
