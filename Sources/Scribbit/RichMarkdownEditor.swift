import AppKit
import Combine
import CryptoKit
import SwiftUI
import WebKit
import ScribbitCore

enum EditorSettlementOutcome: Equatable { case saved, closed, retained }

/// Only a native-requested page boot/recovery may replace the editor document.
/// Matching the resource path alone would also admit user links and reloads,
/// destroying a live unsaved WebKit document.
struct RichEditorPageLoad {
    private(set) var pendingURL: URL?
    mutating func arm(_ url: URL) { pendingURL = url }
    mutating func admit(_ url: URL?, isMainFrame: Bool, isProgrammatic: Bool) -> Bool {
        guard isMainFrame, isProgrammatic, let url,
              RichMarkdownPolicy.documentURL(url), url == pendingURL else { return false }
        pendingURL = nil
        return true
    }
}

enum RichMarkdownPolicy {
    static let scheme = "scribbit-milkdown"
    static let host = "editor"
    static let maximumSourceBytes = 1 * 1_024 * 1_024
    static let maximumExportSourceBytes = DiskNoteStore.maximumBytes
    static let maximumDocumentBytes = 2 * 1_024 * 1_024
    static func documentURL(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == scheme && url.host == host && url.path == "/MilkdownIndex.html"
            && url.user == nil && url.password == nil && url.port == nil
    }
    static func eligibility(source: String, url: URL?) -> String? {
        if let url, url.pathExtension.lowercased() != "md" { return "Plain-text files remain in the native source editor." }
        if source.utf8.count > maximumSourceBytes { return "Files larger than 1 MiB open in the native source editor." }
        return nil
    }
    static func failure(_ message: String) -> NSError {
        NSError(domain: "ScribbitRichMarkdown", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
    static func validateJSON(_ value: Any, imagesEnabled: Bool = false) throws -> [String: Any] {
        guard let doc = value as? [String: Any], doc["type"] as? String == "doc" else { throw failure("Invalid rich document.") }
        var allowed = Set(["doc", "paragraph", "text", "heading", "blockquote", "bullet_list", "ordered_list",
                           "list_item", "code_block", "hardbreak", "hr", "table", "table_header_row", "table_row", "table_header", "table_cell"])
        if imagesEnabled { allowed.insert("image") }
        func check(_ node: [String: Any], depth: Int) throws {
            guard depth < 100, let type = node["type"] as? String, allowed.contains(type) else { throw failure("Unsupported rich node.") }
            if type == "image" {
                guard let attrs = node["attrs"] as? [String: Any], Set(attrs.keys) == Set(["src", "alt", "title"]),
                      let src = attrs["src"] as? String, let alt = attrs["alt"] as? String, let title = attrs["title"] as? String,
                      alt.utf8.count <= 8192, title.utf8.count <= 8192,
                      (node["content"] as? [Any] ?? []).isEmpty else { throw failure("Malformed image node.") }
                // Marks on an image (bold or link across it) are bounded by the
                // shared allow-list below; the editor proves their round trip.
                _ = try ManagedImageReference(src)
            }
            if type == "text", node["text"] as? String == nil { throw failure("Malformed rich text.") }
            if let value = node["marks"] {
                guard let marks = value as? [[String: Any]] else { throw failure("Malformed rich marks.") }
                guard marks.allSatisfy({ ["strong", "emphasis", "strike_through", "inlineCode", "link"].contains($0["type"] as? String ?? "") }) else { throw failure("Unsupported rich mark.") }
            }
            if let value = node["content"] {
                guard let children = value as? [[String: Any]] else { throw failure("Malformed rich content.") }
                for child in children { try check(child, depth: depth + 1) }
            }
        }
        try check(doc, depth: 0)
        let bytes = try JSONSerialization.data(withJSONObject: doc, options: [.withoutEscapingSlashes])
        guard bytes.count <= maximumDocumentBytes else { throw failure("Rich document exceeds its 2 MiB canonical JSON bound.") }
        return doc
    }
    /// Only native's own exact committed tree authorizes reusing source bytes.
    /// A browser hint, missing source, or revision number alone is insufficient.
    static func snapshotSource(document: [String: Any], committedDocument: Data?,
                               originalSource: String, serializedSource: Any?,
                               sourceHasBOM: Bool, sourceUsesCRLF: Bool, imagesEnabled: Bool = false) throws -> (source: String, document: Data) {
        let doc = try validateJSON(document, imagesEnabled: imagesEnabled)
        let data = try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys, .withoutEscapingSlashes])
        let unchanged = committedDocument != nil && data == committedDocument
        var source: String
        if unchanged { source = originalSource }
        else {
            guard let serialized = serializedSource as? String,
                  serialized.utf8.count <= maximumExportSourceBytes else { throw failure("Invalid rich source snapshot. The draft is retained.") }
            if serialized.isEmpty {
                let empty: [String: Any] = ["type": "doc", "content": [["type": "paragraph"]]]
                guard data == (try JSONSerialization.data(withJSONObject: empty, options: [.sortedKeys, .withoutEscapingSlashes])) else {
                    throw failure("Empty Markdown cannot replace a nonempty rich document. The draft is retained.")
                }
            }
            source = serialized
            if sourceUsesCRLF { source = source.replacingOccurrences(of: "\n", with: "\r\n") }
            if sourceHasBOM { source = "\u{FEFF}" + source }
        }
        guard source.utf8.count <= maximumExportSourceBytes else {
            throw failure("Edited source exceeds the 64 MiB file limit. The rich draft is retained; Undo the last edit.")
        }
        return (source, data)
    }
}

/// Where the user was in a rich document. ProseMirror positions cannot be
/// remapped onto different Markdown, so a position names the exact source it
/// was measured against; an import of any other bytes starts at the top.
struct RichEditorPosition: Equatable {
    /// ProseMirror's own selection JSON: a kind and its integer offsets.
    struct Selection: Equatable {
        var type: String
        var offsets: [String: Int]
    }
    /// SHA-256 of the Markdown this position describes.
    var source: Data
    var selection: Selection?
    var scroll: Double

    /// Accepts only the bounded shape the editor reports with a snapshot.
    init?(snapshot body: [String: Any], source: Data = Data()) {
        guard let scroll = (body["scroll"] as? NSNumber)?.doubleValue, scroll.isFinite else { return nil }
        self.source = source
        self.scroll = max(0, scroll)
        if let json = body["selection"] as? [String: Any], let type = json["type"] as? String,
           (1...16).contains(type.count), type.allSatisfy({ $0.isASCII && $0.isLetter }) {
            var offsets: [String: Int] = [:]
            for key in ["anchor", "head", "pos"] {
                if let offset = json[key] as? Int, offset >= 0 { offsets[key] = offset }
            }
            selection = Selection(type: type, offsets: offsets)
        }
    }
    var payload: [String: Any] {
        guard let selection else { return ["scroll": scroll] }
        var json: [String: Any] = selection.offsets
        json["type"] = selection.type
        return ["scroll": scroll, "selection": json]
    }
    static func fingerprint(_ source: String) async -> Data {
        await Task.detached(priority: .userInitiated) { Data(SHA256.hash(data: Data(source.utf8))) }.value
    }
}

/// Concrete editor integration at the existing native/web boundary, not a
/// replacement for NoteSession or NoteStore. It never reads or writes files.
@MainActor
final class RichMarkdownEditor: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    let imagesEnabled: Bool
    init(imagesEnabled: Bool = ImageFeaturePolicy.enabled) { self.imagesEnabled = imagesEnabled; super.init() }
    @Published private(set) var importingImage = false
    var imageFolderGrant: ((URL, Bool, Bool) async throws -> ImageFolderAuthorization.Lease?)?
    var imageChooser: (() async -> ImageFolderAuthorization.Lease?)?
    var imageDescription: ((String) async -> String?)?
    var imageSaveFirst: (() async -> Void)?
    private let imageWorker = ImageAssetWorker()
    private var imageTask: Task<Void, Never>?
    private var imagePermissionTask: Task<Void,Never>?
    private var imagePermissionRequest: UUID?
    private var imageDescriptionRequest: UUID?
    private enum ImageRequestPhase { case preflight, bytes, importing, published }
    private var imageRequest: (id: String, generation: String, phase: ImageRequestPhase)?
    private var imageLease: ImageFolderAuthorization.Lease?
    private var publishedImage: (reference:ManagedImageReference,id:String,generation:String,lease:ImageFolderAuthorization.Lease)?
    private var imageAliases: [String: ManagedImageReference] = [:]
    private var noteURL: URL?
    @Published private(set) var active = false
    @Published private(set) var fallbackReason: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var needsRecovery = false
    var changed: (Bool) -> Void = { _ in }
    var failed: (String) -> Void = { _ in }
    /// Reports the user's place with every accepted snapshot. The note model
    /// owns it; this editor keeps no position of its own between documents.
    var positionCaptured: (RichEditorPosition) -> Void = { _ in }
    private(set) var web: WKWebView!
    private let imagePreviews = ImageAssetPreviewHandler()
    private var token = UUID().uuidString
    private var pageLoad = RichEditorPageLoad()
    private var generation = UUID().uuidString
    private var revision = 0
    private var originalSource = ""
    private var sourceHasBOM = false
    private var sourceUsesCRLF = false
    private var pageReady = false
    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var restoreRequest: UUID?
    private var loadWaiter: CheckedContinuation<Bool, Never>?
    private var flushWaiter: CheckedContinuation<String?, Error>?
    private var flushID: String?
    private var flushInspection = false
    private var timer: Task<Void, Never>?
    private var mirror: [String: Any]?
    private var mirrorRevision = 0
    private var committedDocument: Data?
    private var capturedDocument: Data?
    private var readOnly = false
    private var snapshotPosition: RichEditorPosition?

    func createView() -> WKWebView {
        if let web { return web }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(RichResourceHandler(bundle: BrandAssets.resourceBundle), forURLScheme: RichMarkdownPolicy.scheme)
        config.setURLSchemeHandler(imagePreviews, forURLScheme: ImageAssetPreviewHandler.scheme)
        config.userContentController.add(self, name: "richEditor")
        // Once it exists the view stays in the note hierarchy, so say so.
        objectWillChange.send()
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.setAccessibilityLabel("Rich Markdown note")
        loadPage()
        return web
    }
    private func loadPage() {
        cancelNativeImageImport()
        cancelImageAuxiliary()
        imagePreviews.invalidate()
        pageReady = false
        // A fresh page nonce also rejects messages queued by the old process
        // after a crash; note generations change only for explicit note actions.
        token = UUID().uuidString
        let url = URL(string: "\(RichMarkdownPolicy.scheme)://editor/MilkdownIndex.html?token=\(token)")!
        pageLoad.arm(url)
        web.load(URLRequest(url: url))
    }
    private func waitForPage() async throws {
        if pageReady { return }
        try await withCheckedThrowingContinuation { continuation in
            readyWaiter = continuation
            let expectedGeneration = generation
            timer = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                guard let self, self.generation == expectedGeneration, self.readyWaiter != nil else { return }
                self.abort(RichMarkdownPolicy.failure("Rich editor did not become ready. Use the native source editor."))
            }
        }
    }
    /// `position` is applied inside the import itself, so the document is
    /// already at its caret and scroll offset when this returns, before any
    /// caller shows the view. It is ignored unless it describes these bytes.
    func prepare(source: String, url: URL?, position: RichEditorPosition? = nil) async {
        invalidate()
        fallbackReason = RichMarkdownPolicy.eligibility(source: source, url: url)
        guard fallbackReason == nil else { return }
        let preparing = generation
        var restored: RichEditorPosition?
        if let position, await RichEditorPosition.fingerprint(source) == position.source { restored = position }
        guard generation == preparing else { return }
        noteURL = url
        // A prepared document starts editable so it can take the keyboard at
        // once. The hosting view narrows this on its next update if it must.
        readOnly = false
        originalSource = source
        sourceHasBOM = source.hasPrefix("\u{FEFF}")
        sourceUsesCRLF = source.contains("\r\n")
        revision = 0; mirrorRevision = 0
        _ = createView()
        do {
            try await waitForPage()
            let currentGeneration = generation
            let clean = sourceHasBOM ? String(source.dropFirst()) : source
            var previews: [String: String] = [:]
            if imagesEnabled {
                let references = try await analyzeImageReferences(clean)
                guard generation == currentGeneration else { return }
                imageAliases = try Self.imageAliases(references)
                if let url, !references.isEmpty { imageLease = try? await imageFolderGrant?(url, false, false) }
                guard generation == currentGeneration else { return }
                previews = await imagePreviews.configure(references: Set(imageAliases.values), lease: imageLease, aliases: imageAliases)
                guard generation == currentGeneration else { return }
            }
            let accepted: Bool = await withCheckedContinuation { continuation in
                loadWaiter = continuation
                timeoutLoad()
                web.callAsyncJavaScript("window.scribbit.load(payload)", arguments: ["payload": [
                    "source": clean, "generation": currentGeneration, "readOnly": readOnly,
                    "position": restored?.payload ?? [:], "imagesEnabled": imagesEnabled, "previews": previews
                ]], in: nil, in: .page) { [weak self] result in
                    guard let self, self.generation == currentGeneration, self.loadWaiter != nil else { return }
                    if case .failure(let error) = result { self.abort(error) }
                }
            }
            guard currentGeneration == generation else { return }
            active = accepted
            if !accepted {
                // A rejected/timed-out import must not leave hidden source or
                // permit late browser changes to dirty the native fallback.
                let reason = fallbackReason
                invalidate()
                fallbackReason = reason
            }
        } catch {
            fallbackReason = error.localizedDescription
            let reason = fallbackReason
            invalidate()
            fallbackReason = reason
        }
    }
    private func timeoutLoad() {
        timer?.cancel()
        let expectedGeneration = generation
        timer = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            guard let self, self.generation == expectedGeneration, self.loadWaiter != nil else { return }
            self.abort(RichMarkdownPolicy.failure("Rich import timed out; the original source is retained."))
        }
    }
    /// Called from NoteModel's one settlement seam, after it owns the busy gate.
    /// No current snapshot is synthesized from the last change notification.
    func capture(inspectionOnly: Bool = false) async throws -> String? {
        guard active else { return nil }
        guard !importingImage else { throw RichMarkdownPolicy.failure("Finish or cancel image import before saving, closing or copying.") }
        if inspectionOnly && needsRecovery { changed(true); return nil }
        guard !needsRecovery else { throw RichMarkdownPolicy.failure("Restore the rich editor or explicitly discard its draft before closing.") }
        guard flushWaiter == nil else { throw RichMarkdownPolicy.failure("An editor snapshot is already pending.") }
        let id = UUID().uuidString
        flushID = id
        flushInspection = inspectionOnly
        let expectedGeneration = generation
        let committedTree = committedDocument.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let committed: Any
        if let committedTree { committed = ["generation": expectedGeneration, "document": committedTree] }
        else { committed = NSNull() }
        let capturedSource: String? = try await withCheckedThrowingContinuation { continuation in
            flushWaiter = continuation
            timer?.cancel()
            timer = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                guard let self, self.generation == expectedGeneration, self.flushID == id else { return }
                self.abort(RichMarkdownPolicy.failure("Editor snapshot timed out. Finish composition and retry; no file was written."))
            }
            web.callAsyncJavaScript("window.scribbit.flush(id, inspect, committed)", arguments: ["id": id, "inspect": inspectionOnly, "committed": committed], in: nil, in: .page) { [weak self] result in
                guard let self, self.generation == expectedGeneration, self.flushID == id else { return }
                if case .failure(let error) = result { self.abort(error) }
            }
        }
        if let capturedSource, var position = snapshotPosition {
            position.source = await RichEditorPosition.fingerprint(capturedSource)
            positionCaptured(position)
        }
        return capturedSource
    }
    func finish(_ outcome: EditorSettlementOutcome, source: String) {
        guard active else { return }
        if outcome == .saved || outcome == .closed {
            if let capturedDocument { committedDocument = capturedDocument }
            originalSource = source
        }
        capturedDocument = nil
        if outcome != .closed { web?.evaluateJavaScript("window.scribbit?.unlock()", completionHandler: nil) }
    }
    func releaseClosedDocument() { invalidate() }
    func adoptIdentity(_ url: URL) { noteURL = url }
    func invalidate() {
        cancelNativeImageImport()
        cancelImageAuxiliary()
        imageLease = nil; noteURL = nil; imageAliases.removeAll()
        imagePreviews.invalidate()
        let previousGeneration = generation
        timer?.cancel(); timer = nil
        let cancellation = RichMarkdownPolicy.failure("The editor document changed.")
        readyWaiter?.resume(throwing: cancellation); readyWaiter = nil
        loadWaiter?.resume(returning: false); loadWaiter = nil
        flushWaiter?.resume(throwing: cancellation); flushWaiter = nil
        flushID = nil
        restoreRequest = nil
        generation = UUID().uuidString
        active = false; canUndo = false; canRedo = false
        needsRecovery = false
        mirror = nil; originalSource = ""; snapshotPosition = nil
        committedDocument = nil; capturedDocument = nil
        web?.callAsyncJavaScript("window.scribbit?.clear(expected)", arguments: ["expected": previousGeneration], in: nil, in: .page, completionHandler: nil)
    }
    func deactivateToSource() {
        invalidate()
        fallbackReason = nil
    }
    func focus() { guard active, !needsRecovery else { return }; web.evaluateJavaScript("window.scribbit?.focus()", completionHandler: nil) }
    func undo() { guard active else { return }; web.evaluateJavaScript("window.scribbit?.undo()", completionHandler: nil) }
    func redo() { guard active else { return }; web.evaluateJavaScript("window.scribbit?.redo()", completionHandler: nil) }
    func find(_ text: String) {
        guard active, !text.isEmpty else { return }
        let configuration = WKFindConfiguration()
        configuration.wraps = true
        web.find(text, configuration: configuration, completionHandler: { _ in })
    }
    func setReadOnly(_ value: Bool) {
        guard value != readOnly else { return }; readOnly = value
        let expectedGeneration=generation, expectedToken=token
        web?.callAsyncJavaScript("window.scribbit?.readOnly(value)", arguments: ["value": value], in: nil, in: .page) { [weak self] result in
            guard let self, self.generation == expectedGeneration, self.token == expectedToken,
                  !value, !self.readOnly, let published=self.publishedImage else { return }
            self.publishedImage=nil
            self.imageTask=Task {
                switch result {
                case .success: await self.finishImage(published.reference,id:published.id,expected:published.generation,lease:published.lease)
                case .failure: await self.imageFailure("Cannot resume image insertion. Cancel or repeat insertion.",id:published.id,expected:published.generation)
                }
            }
        }
    }
    func restore() {
        guard needsRecovery, restoreRequest == nil else { return }
        let request = UUID()
        restoreRequest = request
        let recoveryGeneration = generation
        _ = createView()
        Task {
            do {
                try await waitForPage()
                guard needsRecovery, generation == recoveryGeneration, restoreRequest == request else { return }
                generation = UUID().uuidString
                let restorationGeneration = generation
                if let mirror {
                    var previews: [String:String] = [:]
                    if imagesEnabled {
                        imageAliases = try Self.imageAliases(document: mirror)
                        previews = await imagePreviews.configure(references: Set(imageAliases.values), lease: imageLease, aliases: imageAliases)
                        guard generation == restorationGeneration, restoreRequest == request else { return }
                    }
                    timer?.cancel()
                    timer = Task { [weak self] in
                        do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                        guard let self, self.restoreRequest == request,
                              self.generation == restorationGeneration else { return }
                        self.abort(RichMarkdownPolicy.failure("Rich checkpoint restore timed out. Retry Restore or explicitly discard the draft."))
                    }
                    web.callAsyncJavaScript("window.scribbit.restore(payload)", arguments: ["payload": [
                        "generation": generation, "document": mirror, "revision": mirrorRevision,
                        "imagesEnabled":imagesEnabled,"previews":previews
                    ]], in: nil, in: .page) { [weak self] result in
                        guard let self, self.generation == restorationGeneration, self.needsRecovery else { return }
                        if case .failure(let error) = result { self.abort(error) }
                    }
                } else {
                    restoreRequest = nil
                    failed("No acknowledged rich checkpoint is available. Copy any recoverable text, or explicitly discard the rich draft to use the retained Markdown source.")
                }
            } catch {
                if generation == recoveryGeneration, needsRecovery, restoreRequest == request {
                    restoreRequest = nil
                    failed(error.localizedDescription)
                }
            }
        }
    }
    private func abort(_ error: Error) {
        timer?.cancel(); timer = nil
        restoreRequest = nil
        readyWaiter?.resume(throwing: error); readyWaiter = nil
        loadWaiter?.resume(returning: false); loadWaiter = nil
        flushWaiter?.resume(throwing: error); flushWaiter = nil
        flushID = nil
        web?.evaluateJavaScript("window.scribbit?.unlock()", completionHandler: nil)
        fallbackReason = error.localizedDescription
        failed(error.localizedDescription)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web, message.frameInfo.isMainFrame,
              RichMarkdownPolicy.documentURL(message.frameInfo.request.url),
              message.frameInfo.securityOrigin.protocol == RichMarkdownPolicy.scheme,
              message.frameInfo.securityOrigin.host == RichMarkdownPolicy.host,
              let body = message.body as? [String: Any], body["token"] as? String == token,
              let type = body["type"] as? String else { return }
        if type == "ready" {
            guard !pageReady else { return }
            pageReady = true; timer?.cancel(); timer = nil
            readyWaiter?.resume(); readyWaiter = nil
            return
        }
        guard body["generation"] as? String == generation else { return }
        switch type {
        case "imagePreflight": beginImageRequest(body)
        case "imageBytes": receiveImageBytes(body)
        case "imageCancel":
            if body["id"] as? String == imageRequest?.id { cancelNativeImageImport() }
        case "imagePermission": authorizeImages(renew:false)
        case "loaded":
            guard loadWaiter != nil else { return }
            timer?.cancel(); timer = nil
            var accepted = body["accepted"] as? Bool == true
            if accepted {
                if let value = body["document"], let document = try? RichMarkdownPolicy.validateJSON(value, imagesEnabled: imagesEnabled),
                   let data = try? JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .withoutEscapingSlashes]) {
                    committedDocument = data
                    if imagesEnabled { imageAliases = (try? Self.imageAliases(document: document)) ?? [:] }
                } else { accepted = false }
            }
            fallbackReason = accepted ? nil : body["reason"] as? String ?? "Unsupported Markdown; using source mode."
            loadWaiter?.resume(returning: accepted); loadWaiter = nil
        case "changed":
            guard let next = body["revision"] as? Int, next > revision else { return }
            revision = next
            let undo = body["canUndo"] as? Bool ?? false
            let redo = body["canRedo"] as? Bool ?? false
            if canUndo != undo { canUndo = undo }
            if canRedo != redo { canRedo = redo }
            changed(true)
        case "checkpoint":
            guard let next = body["revision"] as? Int, next >= mirrorRevision, next <= revision,
                  let value = body["document"], let doc = try? RichMarkdownPolicy.validateJSON(value, imagesEnabled: imagesEnabled) else { return }
            mirror = doc; mirrorRevision = next
            if imagesEnabled { imageAliases = (try? Self.imageAliases(document: doc)) ?? imageAliases }
        case "snapshot":
            guard let id = body["id"] as? String, id == flushID,
                  let next = body["revision"] as? Int, next >= revision else { return }
            let doc: [String: Any]
            do {
                doc = try RichMarkdownPolicy.validateJSON(body["document"] ?? NSNull(), imagesEnabled: imagesEnabled)
            } catch {
                // This is a matching response, not an unrelated/stale message.
                // Fail the waiting request now rather than leaving it to time out.
                abort(error)
                return
            }
            timer?.cancel(); timer = nil
            if flushInspection {
                mirror = doc; mirrorRevision = next; revision = next
                let data = try? JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys, .withoutEscapingSlashes])
                let unchanged = data != nil && data == committedDocument
                changed(!unchanged)
                flushID = nil
                flushWaiter?.resume(returning: unchanged ? originalSource : nil); flushWaiter = nil
                return
            }
            let acceptedSource: String
            let data: Data
            do {
                let accepted = try RichMarkdownPolicy.snapshotSource(document: doc, committedDocument: committedDocument,
                    originalSource: originalSource, serializedSource: body["source"],
                    sourceHasBOM: sourceHasBOM, sourceUsesCRLF: sourceUsesCRLF, imagesEnabled: imagesEnabled)
                acceptedSource = accepted.source
                data = accepted.document
            } catch {
                abort(error); return
            }
            mirror = doc; mirrorRevision = next; revision = next
            capturedDocument = data
            snapshotPosition = RichEditorPosition(snapshot: body)
            flushID = nil
            flushWaiter?.resume(returning: acceptedSource); flushWaiter = nil
        case "flushError":
            if body["id"] as? String == flushID { abort(RichMarkdownPolicy.failure(body["message"] as? String ?? "Unsafe Markdown conversion.")) }
        case "restored":
            guard needsRecovery, restoreRequest != nil, let restoredRevision = body["revision"] as? Int,
                  restoredRevision == mirrorRevision else { return }
            timer?.cancel(); timer = nil
            restoreRequest = nil
            revision = restoredRevision; canUndo = false; canRedo = false
            needsRecovery = false; changed(true)
            failed("Restored the last acknowledged rich checkpoint. The latest edits/preedit may be missing; review before saving.")
        case "error": failed(body["message"] as? String ?? "Rich editor error.")
        default: break
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allowed = webView === web && pageLoad.admit(navigationAction.request.url,
            isMainFrame: navigationAction.targetFrame?.isMainFrame == true,
            isProgrammatic: navigationAction.navigationType == .other)
        decisionHandler(allowed ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === web else { return }
        if active {
            needsRecovery = true
            changed(true)
            abort(RichMarkdownPolicy.failure("The web editor stopped. Unsaved rich state is retained only through the last acknowledged RAM checkpoint. Restore or explicitly discard it; nothing was written."))
        } else {
            // Source editing and a released/hidden document have no live rich
            // draft. A background WebKit eviction must not dirty either one or
            // offer recovery controls for an editor that is not active.
            invalidate()
        }
        pageReady = false
        loadPage()
    }
}

struct RichMarkdownView: NSViewRepresentable {
    @ObservedObject var editor: RichMarkdownEditor
    var readOnly: Bool
    func makeNSView(context: Context) -> WKWebView { editor.createView() }
    func updateNSView(_ view: WKWebView, context: Context) { editor.setReadOnly(readOnly) }
}

private final class RichResourceHandler: NSObject, WKURLSchemeHandler {
    private let bundle: Bundle
    private var active = Set<ObjectIdentifier>()
    init(bundle: Bundle) { self.bundle = bundle }
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let key = ObjectIdentifier(task); active.insert(key)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result: Result<(URL, Data, String), Error>
            do {
                guard let url = task.request.url, url.scheme == RichMarkdownPolicy.scheme,
                      url.host == RichMarkdownPolicy.host else { throw RichMarkdownPolicy.failure("Blocked resource.") }
                let names = ["MilkdownIndex.html": "text/html", "MilkdownEditor.js": "text/javascript", "MilkdownStyle.css": "text/css"]
                let name = String(url.path.dropFirst())
                guard let mime = names[name], url.path == "/" + name,
                      let file = bundle.url(forResource: name, withExtension: nil) else { throw RichMarkdownPolicy.failure("Blocked resource.") }
                result = .success((url, try Data(contentsOf: file), mime))
            } catch { result = .failure(error) }
            DispatchQueue.main.async { [self] in
                guard active.remove(key) != nil else { return }
                switch result {
                case let .success((url, data, mime)):
                    task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: "utf-8"))
                    task.didReceive(data); task.didFinish()
                case .failure(let error): task.didFailWithError(error)
                }
            }
        }
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { active.remove(ObjectIdentifier(task)) }
}

extension RichMarkdownEditor {
    private func imageJS(_ script: String, payload: [String: Any] = [:]) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            var completed=false
            let timeout=Task { @MainActor in
                do { try await Task.sleep(nanoseconds:8_000_000_000) } catch { return }
                guard !completed else { return }; completed=true
                continuation.resume(throwing:RichMarkdownPolicy.failure("Image editor bridge did not respond. The draft is retained."))
            }
            web.callAsyncJavaScript(script,arguments:["payload":payload],in:nil,in:.page) { result in
                guard !completed else { return }; completed=true; timeout.cancel()
                continuation.resume(with:result)
            }
        }
    }
    private static func imageAliases(_ sources: [String]) throws -> [String: ManagedImageReference] {
        var result: [String: ManagedImageReference] = [:]
        for source in sources { result[source] = try ManagedImageReference(source) }
        return result
    }
    private static func imageAliases(document: [String: Any]) throws -> [String: ManagedImageReference] {
        var pending = [document], sources: [String] = []
        while let node = pending.popLast() {
            if node["type"] as? String == "image", let attrs = node["attrs"] as? [String:Any], let source = attrs["src"] as? String { sources.append(source) }
            pending.append(contentsOf: node["content"] as? [[String:Any]] ?? [])
        }
        return try imageAliases(sources)
    }
    private func analyzeImageReferences(_ source: String,forCopy:Bool=false) async throws -> [String] {
        // A structured public-JS result avoids relying on undocumented WebKit
        // NSError userInfo keys or exposing parser exception/source contents.
        let envelope=try await imageJS("""
            try {return {references:window.scribbit.analyzeImages(payload.source)};}
            catch {return {unsupported:true};}
            """,payload:["source":source]) as? [String:Any]
        guard let result=envelope?["references"] as? [String] else {
            throw RichMarkdownPolicy.failure(forCopy
                ? "Cannot verify a portable image inventory from the current source. Use bounded inline managed references; reference-style images and opaque HTML/extensions are not supported. No copy was written."
                : "These image/source constructs require Source. Only bounded inline managed PNG references are supported; reference-style images and opaque HTML/extensions are preserved without conversion.")
        }
        _ = try Self.imageAliases(result)
        return result
    }
    /// The menu command renews the grant explicitly. The placeholder Retry
    /// button reuses a still-valid grant and prompts only when none resolves;
    /// either way, previews are rebuilt so files are checked afresh.
    func authorizeImages(renew:Bool = true) {
        guard imagesEnabled, active, !importingImage, !readOnly, !needsRecovery, imagePermissionRequest == nil, imageDescriptionRequest == nil else { return }
        let expected=generation, request=UUID()
        imagePermissionRequest=request
        imagePermissionTask=Task { [weak self] in
            guard let self, generation == expected, imagePermissionRequest == request, active, !needsRecovery, !Task.isCancelled else { return }
            defer { if imagePermissionRequest == request { imagePermissionRequest=nil;imagePermissionTask=nil } }
            guard let url=noteURL else { await imageSaveFirst?(); return }
            do {
                let lease=try await imageFolderGrant?(url,true,renew)
                guard generation == expected, active, imagePermissionRequest == request, !Task.isCancelled else { return }
                imageLease=lease
                let previews=await imagePreviews.configure(references:Set(imageAliases.values),lease:lease,aliases:imageAliases)
                guard generation == expected, imagePermissionRequest == request, !Task.isCancelled else { return }
                _=try await imageJS("window.scribbit.imagePreviews(payload)",payload:["generation":expected,"previews":previews])
            } catch { if generation == expected { failed(error.localizedDescription) } }
        }
    }
    func chooseImage() {
        guard imagesEnabled, active, !readOnly, !needsRecovery, imagePermissionRequest == nil, imageDescriptionRequest == nil else { failed("Finish the current image action or switch to supported editable rich Markdown."); return }
        web.evaluateJavaScript("window.scribbit.beginImageImport()", completionHandler: nil)
    }
    func cancelImageImport() {
        cancelNativeImageImport()
        web?.evaluateJavaScript("window.scribbit.cancelImageImport()", completionHandler: nil)
    }
    func cancelPendingImageImport() async {
        cancelNativeImageImport()
        _ = try? await imageJS("return window.scribbit.cancelImageImport()")
    }
    private func cancelImageAuxiliary() {
        imagePermissionTask?.cancel();imagePermissionTask=nil;imagePermissionRequest=nil;imageDescriptionRequest=nil
    }
    private func cancelNativeImageImport() {
        imageTask?.cancel(); imageTask = nil; imageRequest = nil; publishedImage=nil; importingImage = false
    }
    private func imageFailure(_ message: String, id: String, expected: String) async {
        guard generation == expected, imageRequest?.id == id else { return }
        imageTask = nil; imageRequest = nil; publishedImage=nil; importingImage = false
        _ = try? await imageJS("return window.scribbit.imageFailed(payload)", payload: ["id":id,"generation":expected,"message":message])
    }
    private func beginImageRequest(_ body: [String:Any]) {
        guard let id = body["id"] as? String, UUID(uuidString:id) != nil,
              let origin = body["origin"] as? String, ["paste","chooser","sameNote"].contains(origin) else { return }
        let expected = generation
        func reject(_ message:String) {
            Task { _ = try? await imageJS("return window.scribbit.imageFailed(payload)",payload:["id":id,"generation":expected,"message":message]) }
        }
        guard imagesEnabled, active, !readOnly, !needsRecovery, imagePermissionRequest == nil, imageDescriptionRequest == nil else {
            reject("Finish the current editor operation, then repeat image insertion. Nothing was changed."); return
        }
        guard !importingImage else {
            // Never cancel an existing import for a second ID, but settle the
            // matching browser request rather than leaving a stranded spinner.
            if imageRequest?.id != id { reject("Finish or cancel the current image import first.") }
            return
        }
        do {
            let document = try RichMarkdownPolicy.validateJSON(body["document"] ?? NSNull(), imagesEnabled:true)
            imageAliases = try Self.imageAliases(document:document)
        } catch {
            let message = error.localizedDescription
            Task { _ = try? await imageJS("return window.scribbit.imageFailed(payload)",payload:["id":id,"generation":expected,"message":message]) }
            return
        }
        imageRequest = (id,expected,.preflight); importingImage = true
        imageTask = Task { [weak self] in
            guard let self, generation == expected, imageRequest?.id == id, active, !Task.isCancelled else { return }
            guard let url = noteURL, url.pathExtension.lowercased() == "md" else {
                await imageFailure("Save this note as Markdown, then repeat image insertion.",id:id,expected:expected)
                if generation == expected, noteURL == nil, !importingImage, active, !needsRecovery { await imageSaveFirst?() }
                return
            }
            do {
                guard let lease = try await imageFolderGrant?(url,origin != "sameNote",false) else {
                    await imageFailure(origin == "sameNote"
                        ? "Authorize this note's image folder, then copy and paste the image again. Nothing was inserted."
                        : "Image folder access was not granted, so the image was not inserted. Text and selection are unchanged.",id:id,expected:expected); return
                }
                guard imageRequest?.id == id, generation == expected, !Task.isCancelled else { return }
                imageLease = lease
                defer { withExtendedLifetime(lease) {} }
                if origin == "sameNote" {
                    let references=try Self.sameNoteClipboardReferences(body["references"])
                    let verified=try await imageWorker.inventory(references,authorizedParent:lease.url)
                    guard imageRequest?.id == id, generation == expected, !Task.isCancelled else { return }
                    guard verified.allAvailable else { throw RichMarkdownPolicy.failure("Copied images are missing, unauthorized or exceed the copy limit. Authorize or restore them, then copy again. Nothing was inserted.") }
                    let previews=imagePreviews.update(references:Set(imageAliases.values).union(references),lease:lease,aliases:imageAliases)
                    let inserted=try await imageJS("return window.scribbit.imageComplete(payload)",payload:["id":id,"generation":expected,"previews":previews]) as? Bool == true
                    if generation == expected, imageRequest?.id == id {
                        cancelNativeImageImport()
                        if !inserted { failed("Image paste target changed or its Markdown cannot round-trip safely. Nothing was inserted.") }
                    }
                    return
                }
                let preflight=try await imageWorker.inventory(Set(imageAliases.values),authorizedParent:lease.url)
                guard imageRequest?.id == id, generation == expected, !Task.isCancelled else { return }
                guard preflight.canAttemptImport else { throw ImageAssetError.importQuota }
                if origin == "paste" {
                    imageRequest = (id,expected,.bytes)
                    _ = try await imageJS("return window.scribbit.imagePreflight(payload)", payload:["id":id,"generation":expected,"accepted":true])
                } else {
                    guard let input = await imageChooser?() else {
                        await imageFailure("Image selection cancelled. Nothing was inserted.",id:id,expected:expected); return
                    }
                    defer { withExtendedLifetime(input) {} }
                    guard imageRequest?.id == id, generation == expected, !Task.isCancelled else { return }
                    imageRequest = (id,expected,.importing)
                    let references = Set(imageAliases.values)
                    let root = try ManagedImageReference.root(forNoteStem:url.deletingPathExtension().lastPathComponent)
                    let reference = try await imageWorker.importImageFile(input.url, root:root,references:references,authorizedParent:lease.url)
                    await finishImage(reference,id:id,expected:expected,lease:lease)
                }
            } catch { await imageFailure(error.localizedDescription,id:id,expected:expected) }
        }
    }
    /// The retained clipboard Slice may hold images cut or deleted from the
    /// note since copying, so membership in the current document is not
    /// required. Authority is the managed-reference format plus the inventory's
    /// hash/PNG verification under this note's existing folder grant.
    static func sameNoteClipboardReferences(_ value:Any?) throws -> Set<ManagedImageReference> {
        guard let sources=value as? [String], !sources.isEmpty, sources.count <= ImageAssetLimits.referencedCount else {
            throw RichMarkdownPolicy.failure("Invalid same-note image clipboard inventory.")
        }
        return try Set(sources.map {try ManagedImageReference($0)})
    }
    private func receiveImageBytes(_ body: [String:Any]) {
        guard imagesEnabled, active, let id = body["id"] as? String,
              imageRequest?.id == id, imageRequest?.phase == .bytes, let lease = imageLease, let url = noteURL else { return }
        let expected = generation
        imageRequest = (id,expected,.importing) // one-shot, before any allocation/work
        imageTask = Task { [weak self] in
            guard let self, generation == expected, imageRequest?.id == id, active, !Task.isCancelled else { return }
            do {
                defer { withExtendedLifetime(lease) {} }
                let input = try ImagePastePayload.validate(body)
                let document = try RichMarkdownPolicy.validateJSON(body["document"] ?? NSNull(),imagesEnabled:true)
                imageAliases = try Self.imageAliases(document:document)
                let references = Set(imageAliases.values)
                let root = try ManagedImageReference.root(forNoteStem:url.deletingPathExtension().lastPathComponent)
                let reference = try await imageWorker.importImageBase64(input.encoded,declaredSize:input.size,root:root,references:references,authorizedParent:lease.url)
                await finishImage(reference,id:id,expected:expected,lease:lease)
            } catch { await imageFailure(error.localizedDescription,id:id,expected:expected) }
        }
    }
    private func finishImage(_ reference: ManagedImageReference,id:String,expected:String,lease:ImageFolderAuthorization.Lease) async {
        guard imageRequest?.id == id, generation == expected, !Task.isCancelled, active else { return }
        // Native settlement briefly locks the view. A rejected Save/Close while
        // importing must not cancel the import merely because chrome is busy.
        if readOnly {
            imageRequest=(id,expected,.published)
            publishedImage=(reference,id,expected,lease)
            return
        }
        imageAliases[reference.source] = reference
        let previews = imagePreviews.update(references:Set(imageAliases.values),lease:lease,aliases:imageAliases)
        guard imageRequest?.id == id, generation == expected, !Task.isCancelled else { return }
        do {
            let inserted = try await imageJS("return window.scribbit.imageComplete(payload)",payload:[
                "generation":expected,"id":id,"source":reference.source,"alt":"","title":"","previews":previews]) as? Bool == true
            if generation == expected, imageRequest?.id == id {
                cancelNativeImageImport()
                if !inserted { failed("The target changed, the import was cancelled, or its Markdown could not round-trip safely. No reference was inserted. The published image is retained for recovery.") }
            }
        } catch { await imageFailure(error.localizedDescription,id:id,expected:expected) }
    }
    func describeSelectedImage() async {
        guard imagesEnabled, active, !importingImage, !readOnly, !needsRecovery, imageDescriptionRequest == nil, imagePermissionRequest == nil else { failed("Finish or cancel the current image action first."); return }
        let expected = generation, request=UUID()
        imageDescriptionRequest=request
        defer { if imageDescriptionRequest == request { imageDescriptionRequest=nil } }
        do {
            guard var payload = try await imageJS("try {return window.scribbit.selectedImage();} catch {return null;}") as? [String:Any],
                  let attrs = payload["attrs"] as? [String:Any], let alt = attrs["alt"] as? String else { throw RichMarkdownPolicy.failure("Select an image first.") }
            guard generation == expected, active, imageDescriptionRequest == request, !readOnly else { return }
            guard let description = await imageDescription?(alt) else { return }
            guard generation == expected, imageDescriptionRequest == request, description.utf8.count <= 8192 else { throw RichMarkdownPolicy.failure("Image description is too long or the note changed.") }
            payload["alt"] = description
            guard try await imageJS("return window.scribbit.describeImage(payload)",payload:payload) as? Bool == true else {
                throw RichMarkdownPolicy.failure("The selected image changed or its description cannot round-trip safely. Nothing was replaced. Reselect the image or use a shorter single-line description.")
            }
        } catch { if generation == expected { failed(error.localizedDescription) } }
    }
    /// Analyze CURRENT source, including Source mode, not a stale rich mirror.
    /// Returns false only for a proven image-free note so old copy semantics stay.
    func portableImageCopy(source:String,origin:URL,destination:URL) async throws -> Bool {
        guard imagesEnabled else { return false }
        // Proven-absence fast path: no literal 64-hex hash, no managed reference.
        // Otherwise use the bounded Markdown AST, including Source mode.
        guard ManagedImageReference.mayAppear(in: source) else { return false }
        guard !importingImage else { throw RichMarkdownPolicy.failure("Finish or cancel image import before copying.") }
        // Parsing cost grows quickly with size; beyond the rich-editor bound the
        // bridge could time out. Refuse rather than copy without the images.
        guard source.utf8.count <= RichMarkdownPolicy.maximumSourceBytes else {
            throw RichMarkdownPolicy.failure("This note is too large to verify its image references for a portable copy. Copy the note and its .assets folder in Finder instead. No copy was written.")
        }
        _ = createView(); try await waitForPage()
        let references = Set(try Self.imageAliases(try await analyzeImageReferences(source,forCopy:true)).values)
        guard !references.isEmpty else { return false }
        guard references.count <= ImageAssetLimits.referencedCount else {throw ImageAssetError.copyQuota}
        guard destination.pathExtension.lowercased() == "md" else { throw RichMarkdownPolicy.failure("Save an image-bearing copy as a new .md file.") }
        guard let sourceLease = try await imageFolderGrant?(origin,true,false),
              let destinationLease = try await imageFolderGrant?(destination,true,false) else {
            throw RichMarkdownPolicy.failure("Portable image copy needs both parent-folder grants. No new note was written.")
        }
        defer { withExtendedLifetime((sourceLease,destinationLease)) {} }
        try await imageWorker.copyNote(source, references:references,sourceParent:sourceLease.url,destination:destination)
        return true
    }
}

enum ImagePastePayload {
    static func validate(_ body:[String:Any]) throws -> (encoded:String,size:Int) {
        let maximum = ((ImageAssetLimits.encodedBytes + 2) / 3) * 4
        guard let encoded = body["bytes"] as? String, encoded.utf8.count <= maximum,
              let declared = body["encodedSize"] as? Int, declared > 0, declared <= ImageAssetLimits.encodedBytes else { throw ImageAssetError.encodedLimit }
        return (encoded,declared)
    }
}
