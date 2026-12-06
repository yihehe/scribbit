import Foundation
import WebKit
import ScribbitCore

/// Dedicated scheme authority. Browser requests carry ONLY an opaque token;
/// relative references and directory leases are installed by native code.
/// Registration alone does not enable image admission or import.
@MainActor
final class ImageAssetPreviewHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "scribbit-asset"
    private struct Capability {
        let reference: ManagedImageReference
        let lease: ImageFolderAuthorization.Lease
    }
    private let renderer = ImagePreviewRenderer()
    private var capabilities: [String: Capability] = [:]
    private var assetURLs: [ManagedImageReference:String] = [:]
    private var generation = UUID()
    private var pending: [ObjectIdentifier: Task<Void, Never>] = [:]

    /// The caller must reconstruct references from the CURRENT native-validated
    /// document, never accept a persisted browser manifest as filesystem access.
    func configure(references: Set<ManagedImageReference>, lease: ImageFolderAuthorization.Lease?, aliases: [String: ManagedImageReference] = [:]) async -> [String: String] {
        invalidate()
        let expected = generation
        await renderer.clear()
        guard generation == expected else { return [:] }
        return update(references:references,lease:lease,aliases:aliases)
    }
    /// Additive within one note generation: an image deleted before an import
    /// keeps its preview so Undo restores it rather than a placeholder. Only
    /// references outside the current document are evicted, and only at the cap.
    /// configure()/invalidate() start a fresh generation on note switch/reset.
    func update(references:Set<ManagedImageReference>,lease:ImageFolderAuthorization.Lease?,aliases:[String:ManagedImageReference] = [:]) -> [String:String] {
        guard let lease else { invalidate(); return [:] }
        let limit=ImageAssetLimits.referencedCount
        let current=references.sorted(by:{$0.source < $1.source}).prefix(limit)
        let currentSet=Set(current)
        for reference in current where assetURLs[reference] == nil {
            if assetURLs.count >= limit,
               let stale=assetURLs.keys.filter({ !currentSet.contains($0) }).min(by:{$0.source < $1.source}),
               let url=assetURLs.removeValue(forKey:stale), let token=URL(string:url)?.lastPathComponent {
                capabilities.removeValue(forKey:token)
            }
            guard assetURLs.count < limit else { break }
            let token=UUID().uuidString.lowercased()
            capabilities[token]=Capability(reference:reference,lease:lease)
            assetURLs[reference]="\(Self.scheme)://preview/\(token)"
        }
        var result: [String:String] = [:]
        for (reference,url) in assetURLs { result[reference.source]=url }
        for (source,reference) in aliases { if let url=assetURLs[reference] { result[source]=url } }
        return result
    }
    func invalidate() {
        generation = UUID()
        capabilities.removeAll(); assetURLs.removeAll()
        for task in pending.values { task.cancel() }
        pending.removeAll()
        let renderer = renderer
        Task { await renderer.clear() }
    }
    private func capability(_ url: URL?) -> Capability? {
        guard let url, url.scheme == Self.scheme, url.host == "preview", url.port == nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.count == 37, url.path.first == "/" else { return nil }
        let token = String(url.path.dropFirst())
        guard UUID(uuidString: token)?.uuidString.lowercased() == token,
              url.absoluteString == "\(Self.scheme)://preview/\(token)" else { return nil }
        return capabilities[token]
    }
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) { start(task) }
    func start(_ task: WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        guard pending[key] == nil else { return }
        guard pending.count < ImageAssetLimits.referencedCount, let capability = capability(task.request.url), let url = task.request.url else {
            task.didFailWithError(Self.unavailable()); return
        }
        let expected = generation
        pending[key] = Task { [weak self] in
            guard let self else { return }
            defer { withExtendedLifetime(capability.lease) {} }
            let result: Result<ImagePreview, Error>
            do {
                result = .success(try await renderer.thumbnail(capability.reference,
                    authorizedParent: capability.lease.url, generation: expected.uuidString))
            } catch { result = .failure(error) }
            guard !Task.isCancelled, generation == expected, pending.removeValue(forKey: key) != nil else { return }
            guard self.capability(url) != nil else { task.didFailWithError(Self.unavailable()); return }
            switch result {
            case .success(let preview):
                task.didReceive(URLResponse(url: url, mimeType: "image/png", expectedContentLength: preview.png.count, textEncodingName: nil))
                task.didReceive(preview.png)
                task.didFinish()
            case .failure:
                task.didFailWithError(Self.unavailable())
            }
        }
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { stop(task) }
    func stop(_ task: WKURLSchemeTask) {
        pending.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
    private static func unavailable() -> NSError {
        NSError(domain: "ScribbitImagePreview", code: 1, userInfo: [NSLocalizedDescriptionKey: "Image unavailable. Authorize its folder or choose Retry."])
    }
}
