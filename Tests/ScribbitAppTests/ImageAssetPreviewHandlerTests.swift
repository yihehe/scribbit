import Foundation
import WebKit
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
import Testing
import ScribbitCore
@testable import Scribbit

/// Handler/worker tests, NOT WKWebView or OS scheme-delivery acceptance. No Web
/// view, application window, clipboard, note preference or real file is opened.
@MainActor
final class ImageAssetPreviewHandlerTests {
    final class Request: NSObject, WKURLSchemeTask {
        let request: URLRequest
        var responses: [URLResponse] = []
        var data = Data()
        var error: Error?
        var finished = false
        init(_ url: String) { request = URLRequest(url: URL(string: url)!) }
        func didReceive(_ response: URLResponse) { responses.append(response) }
        func didReceive(_ data: Data) { self.data.append(data) }
        func didFinish() { finished = true }
        func didFailWithError(_ error: Error) { self.error = error }
    }
    let directory: URL
    init() throws {
        directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("build/image-preview-handler-fixtures/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
    func image() throws -> (ManagedImageReference, Data) {
        let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let bytes = NSMutableData()
        let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        let data = bytes as Data
        return (try ImageAssetDirectory(authorizedParent: directory).publish(png: data, root: "Original.assets"), data)
    }
    func settle(_ request: Request) async throws {
        for _ in 0..<200 {
            if request.finished || request.error != nil { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        Issue.record("Handler worker did not settle")
    }
    @Test func opaqueCapabilitiesRenderOnlyNativeInstalledReferences() async throws {
        let (reference, _) = try image(), handler = ImageAssetPreviewHandler()
        let inventory = await handler.configure(references: [reference], lease: ImageFolderAuthorization.Lease(url: directory))
        let url = try #require(inventory[reference.source])
        #expect(!url.contains("assets") && !url.contains(reference.hash) && !url.contains(directory.path))
        let request = Request(url)
        handler.start(request)
        try await settle(request)
        #expect(request.finished && request.error == nil)
        #expect(request.responses.first?.mimeType == "image/png")
        #expect(CGImageSourceCreateWithData(request.data as CFData, nil) != nil)
        for bad in [url + "?path=private", url + "#x", url.replacingOccurrences(of: "preview/", with: "other/"),
                    "scribbit-asset://preview/" + UUID().uuidString.lowercased(),
                    "scribbit-asset://preview/Note.assets/" + reference.filename] {
            let unknown = Request(bad)
            handler.start(unknown)
            #expect(unknown.error != nil && unknown.data.isEmpty)
        }
        handler.invalidate()
    }
    @Test func stoppedAndRevokedTasksNeverDeliverLateData() async throws {
        let (reference, _) = try image(), handler = ImageAssetPreviewHandler()
        let lease = ImageFolderAuthorization.Lease(url: directory)
        let first = await handler.configure(references: [reference], lease: lease)
        let firstURL = try #require(first[reference.source]), stopped = Request(firstURL)
        handler.start(stopped); handler.stop(stopped)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(stopped.data.isEmpty && stopped.responses.isEmpty && !stopped.finished && stopped.error == nil)
        let second = await handler.configure(references: [reference], lease: lease)
        #expect(second[reference.source] != firstURL)
        let stale = Request(firstURL); handler.start(stale)
        #expect(stale.error != nil)
        let pending = Request(try #require(second[reference.source]))
        handler.start(pending); handler.invalidate()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(pending.responses.isEmpty && pending.data.isEmpty && !pending.finished)
    }
    @Test func missingAndReplacedAssetsDoNotUseCachedPreviewAsAuthority() async throws {
        let (reference, _) = try image(), handler = ImageAssetPreviewHandler()
        let urls = await handler.configure(references: [reference], lease: ImageFolderAuthorization.Lease(url: directory))
        let url = try #require(urls[reference.source])
        let first = Request(url); handler.start(first); try await settle(first)
        #expect(first.finished)
        let asset = directory.appendingPathComponent(reference.source)
        try FileManager.default.removeItem(at: asset)
        let missing = Request(url); handler.start(missing); try await settle(missing)
        #expect(missing.error != nil && missing.data.isEmpty)
        try Data("replaced".utf8).write(to: asset)
        let replaced = Request(url); handler.start(replaced); try await settle(replaced)
        #expect(replaced.error != nil && replaced.data.isEmpty)
        handler.invalidate()
    }
    @Test func absentGrantMintsNoCapabilities() async throws {
        let (reference, _) = try image(), handler = ImageAssetPreviewHandler()
        #expect(await handler.configure(references: [reference], lease: nil).isEmpty)
        handler.invalidate()
    }
}

extension ImageAssetPreviewHandlerTests {
    @Test func incrementalInventoryKeepsRemovedImagesForUndoUntilInvalidated() async throws {
        let (reference,_)=try image(),handler=ImageAssetPreviewHandler(),lease=ImageFolderAuthorization.Lease(url:directory)
        let first=await handler.configure(references:[reference],lease:lease)
        let initial=try #require(first[reference.source])
        let other=try ManagedImageReference(root:"Other.assets",hash:String(repeating:"b",count:64))
        let updated=handler.update(references:[reference,other],lease:lease,aliases:["alias":reference])
        #expect(updated[reference.source] == initial && updated["alias"] == initial)
        let request=Request(initial);handler.start(request);try await settle(request)
        #expect(request.finished)
        // Deleting the image then importing another must not revoke it: Undo
        // brings the reference back and it should still render.
        let afterImport=handler.update(references:[other],lease:lease)
        #expect(afterImport[reference.source] == initial)
        let undone=Request(initial);handler.start(undone);try await settle(undone)
        #expect(undone.finished)
        handler.invalidate()
        let revoked=Request(initial);handler.start(revoked)
        #expect(revoked.error != nil)
    }
}

extension ImageAssetPreviewHandlerTests {
    @Test func previewLimitAlsoPrunesPreviouslyAdmittedButNowOutOfBudgetCapabilities() async throws {
        let (original,_)=try image(),handler=ImageAssetPreviewHandler(),lease=ImageFolderAuthorization.Lease(url:directory)
        let initial=await handler.configure(references:[original],lease:lease)
        let oldURL=try #require(initial[original.source])
        var references:Set<ManagedImageReference>=[original]
        for index in 0..<50 {references.insert(try ManagedImageReference(root:"A\(index).assets",hash:String(repeating:"b",count:64)))}
        let map=handler.update(references:references,lease:lease)
        #expect(Set(map.values).count == ImageAssetLimits.referencedCount)
        #expect(map[original.source] == nil)
        let stale=Request(oldURL);handler.start(stale)
        #expect(stale.error != nil && stale.data.isEmpty)
        handler.invalidate()
    }
}
