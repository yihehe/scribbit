import Foundation
import Testing
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
import Darwin
@testable import ScribbitCore

/// Synthetic pixels only. Every file stays in disposable project-local build.
final class ImageAssetTests {
    let directory: URL
    init() throws {
        directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("build/image-unit-fixtures/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
    func encoded(_ type: UTType = .png, width: Int = 3, height: Int = 2, frames: Int = 1, orientation: Int = 1) throws -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0.25, blue: 0, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData(), image = context.makeImage()!
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil)!
        for _ in 0..<frames {
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation,
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "strip this metadata"]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
    @Test func referencePolicyRejectsHostilePaths() throws {
        let hash = String(repeating: "a", count: 64)
        for value in ["/Note.assets/\(hash).png", "../\(hash).png", "Note.assets/../\(hash).png", "Note.assets//\(hash).png",
                      "Note.assets%2fother/\(hash).png", "Note.assets/\(hash).PNG",
                      "Note.assets/\(hash.uppercased()).png", "Note.assets/\(hash).png?x", "Note.assets/\(hash).png#x",
                      "Note.assets\\\(hash).png", "file:///Note.assets/\(hash).png", "Note.assets/\(hash).png\0",
                      "https://x/Note.assets/\(hash).png", ".assets/\(hash).png"] {
            #expect(throws: ImageAssetError.invalidReference) { try ManagedImageReference(value) }
        }
        let reference = try ManagedImageReference("猫 photo.assets/\(hash).png")
        #expect(reference.root == "猫 photo.assets")
        #expect(try ManagedImageReference("My%20Note.assets/\(hash).png").root == "My Note.assets")
        #expect(try ManagedImageReference(root: "100% #?.assets", hash: hash).root == "100% #?.assets")
        #expect(try ManagedImageReference("My%20Note.assets/\(hash).png") == ManagedImageReference("My Note.assets/\(hash).png"))
        // Percent is decoded ONCE. A nested escape names a literal percent file,
        // never a slash and never a traversal component.
        #expect(try ManagedImageReference("Literal%252f.assets/\(hash).png").root == "Literal%2f.assets")
        #expect(reference.source == "猫 photo.assets/\(hash).png")
        #expect(try ManagedImageReference.root(forNoteStem: "Original") == "Original.assets")
    }
    @Test func normalizesStaticFormatsAndStripsMetadata() throws {
        for type: UTType in [.png, .jpeg, .tiff] {
            let png = try ImageNormalizer.png(encoded(type))
            let source = CGImageSourceCreateWithData(png as CFData, nil)!
            #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
            #expect(CGImageSourceGetCount(source) == 1)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == 3)
            #expect(properties[kCGImagePropertyPixelHeight] as? Int == 2)
            #expect(properties[kCGImagePropertyGPSDictionary] == nil)
            let exif = properties[kCGImagePropertyExifDictionary] as? NSDictionary
            #expect(exif?[kCGImagePropertyExifUserComment] == nil)
        }
    }
    @Test func transformsOrientationWithoutDownsampling() throws {
        for orientation in 1...8 {
            let png = try ImageNormalizer.png(encoded(.tiff, orientation: orientation))
            let source = CGImageSourceCreateWithData(png as CFData, nil)!
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == ((5...8).contains(orientation) ? 2 : 3))
            #expect(properties[kCGImagePropertyPixelHeight] as? Int == ((5...8).contains(orientation) ? 3 : 2))
        }
    }
    @Test func rejectsSignaturesFramesDimensionsAndEncodedBounds() throws {
        #expect(throws: ImageAssetError.unsupportedImage) { try ImageNormalizer.png(Data("not an image".utf8)) }
        #expect(throws: ImageAssetError.unsupportedImage) { try ImageNormalizer.png(encoded(.tiff, frames: 2)) }
        #expect(throws: ImageAssetError.unsupportedImage) { try ImageNormalizer.png(encoded(.gif)) }
        #expect(throws: ImageAssetError.encodedLimit) { try ImageNormalizer.png(Data(repeating: 0, count: ImageAssetLimits.encodedBytes + 1)) }
        #expect(throws: ImageAssetError.pixelLimit) { try ImageNormalizer.png(encoded(width: 8193, height: 1)) }
        #expect(throws: ImageAssetError.cancelled) { try ImageNormalizer.png(encoded(), cancelled: { true }) }
    }
    @Test func publishesAndReusesExactImmutableContent() throws {
        let store = try ImageAssetDirectory(authorizedParent: directory), png = try ImageNormalizer.png(encoded())
        let reference = try store.publish(png: png, root: "Original.assets")
        #expect(reference.hash == ImageAssetDirectory.hash(png))
        #expect(try store.verifiedData(for: reference) == png)
        #expect(try store.publish(png: png, root: reference.root) == reference)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent(reference.root).path) == [reference.filename])
        // Reference remains Original.assets even when another note has a new stem.
        let copy = directory.appendingPathComponent("Renamed.md")
        try Data("![alt](\(reference.source))".utf8).write(to: copy)
        #expect(try store.verifiedData(for: reference) == png)
    }
    @Test func mismatchNeverOverwritesExistingFile() throws {
        let store = try ImageAssetDirectory(authorizedParent: directory), png = try ImageNormalizer.png(encoded())
        let reference = try store.publish(png: png, root: "Note.assets")
        let file = directory.appendingPathComponent(reference.source), damaged = Data("do not overwrite".utf8)
        try damaged.write(to: file)
        #expect(throws: ImageAssetError.contentMismatch) { try store.publish(png: png, root: reference.root) }
        #expect(try Data(contentsOf: file) == damaged)
        #expect(throws: ImageAssetError.contentMismatch) { try store.verifiedData(for: reference) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == [reference.filename])
    }
    @Test func rejectsSymlinkRootFileAndParent() throws {
        let store = try ImageAssetDirectory(authorizedParent: directory), png = try ImageNormalizer.png(encoded())
        let outside = directory.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let root = directory.appendingPathComponent("Note.assets")
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: outside)
        #expect(throws: ImageAssetError.unsafeFile) { try store.publish(png: png, root: "Note.assets") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(throws: ImageAssetError.unsafeFile) { try ImageAssetDirectory(authorizedParent: root) }
        try FileManager.default.removeItem(at: root)
        let reference = try store.publish(png: png, root: "Note.assets")
        let file = directory.appendingPathComponent(reference.source)
        try FileManager.default.removeItem(at: file)
        let target = outside.appendingPathComponent("private.png"); try png.write(to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        #expect(throws: ImageAssetError.unsafeFile) { try store.verifiedData(for: reference) }
        #expect(throws: ImageAssetError.unsafeFile) { try store.publish(png: png, root: reference.root) }
        #expect(try Data(contentsOf: target) == png)
    }
    @Test func rejectsNonregularFilesWithoutBlocking() throws {
        let store = try ImageAssetDirectory(authorizedParent: directory), png = try ImageNormalizer.png(encoded())
        let reference = try store.publish(png: png, root: "Note.assets"), file = directory.appendingPathComponent(reference.source)
        try FileManager.default.removeItem(at: file)
        #expect(mkfifo(file.path, 0o600) == 0)
        #expect(throws: ImageAssetError.unsafeFile) { try store.verifiedData(for: reference) }
        #expect(throws: ImageAssetError.unsafeFile) { try store.publish(png: png, root: reference.root) }
    }
    @Test func cancellationCleansOnlyUnpublishedStaging() throws {
        let store = try ImageAssetDirectory(authorizedParent: directory), png = try ImageNormalizer.png(encoded())
        var checks = 0
        #expect(throws: ImageAssetError.cancelled) {
            try store.publish(png: png, root: "Note.assets", cancelled: { checks += 1; return checks == 3 })
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("Note.assets").path).isEmpty)
        let reference = try store.publish(png: png, root: "Note.assets")
        checks = 0
        #expect(throws: ImageAssetError.cancelled) {
            try store.publish(png: png, root: "Note.assets", cancelled: { checks += 1; return checks == 4 })
        }
        #expect(try store.verifiedData(for: reference) == png)
        checks = 0
        #expect(throws: ImageAssetError.cancelled) {
            try store.publish(png: png, root: "PublishedOrphan.assets", cancelled: { checks += 1; return checks == 4 })
        }
        let orphan = try ManagedImageReference(root: "PublishedOrphan.assets", hash: ImageAssetDirectory.hash(png))
        #expect(try store.verifiedData(for: orphan) == png)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent(orphan.root).path) == [orphan.filename])
    }
    @Test func anchoredParentResistsReplacementRedirection() throws {
        let parent = directory.appendingPathComponent("parent")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let store = try ImageAssetDirectory(authorizedParent: parent), png = try ImageNormalizer.png(encoded())
        let moved = directory.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: parent, to: moved)
        let target = directory.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: target)
        #expect(throws: ImageAssetError.unsafeFile) { try store.publish(png: png, root: "Note.assets") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)
    }
}

extension ImageAssetTests {
    @Test func workerPortableCopyKeepsOriginalRootsAndFailsBeforeNewNote() async throws {
        let source = directory.appendingPathComponent("source"), destination = directory.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let worker = ImageAssetWorker(), bytes = try encoded()
        let reference = try await worker.importImage(bytes, root: "Original.assets", references: [], authorizedParent: source)
        let inventory = try await worker.inventory([reference], authorizedParent: source)
        #expect(inventory.permitsImport && inventory.unavailable.isEmpty)
        try await worker.copyAssets([reference], sourceParent: source, destinationParent: destination)
        let copied = try ImageAssetDirectory(authorizedParent: destination).verifiedData(for: reference)
        #expect(copied == (try ImageNormalizer.png(bytes)))
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("Copy.md").path))
        let root = destination.appendingPathComponent(reference.root), file = root.appendingPathComponent(reference.filename)
        try Data("mismatch".utf8).write(to: file)
        await #expect(throws: ImageAssetError.contentMismatch) {
            try await worker.copyAssets([reference], sourceParent: source, destinationParent: destination)
        }
        #expect(try Data(contentsOf: file) == Data("mismatch".utf8))
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("Copy.md").path))
    }
    @Test func missingImagesBlockCopyNotImportWhileOverBudgetBlocksBoth() async throws {
        let worker = ImageAssetWorker(), bytes = try encoded()
        let reference = try await worker.importImage(bytes, root: "Note.assets", references: [], authorizedParent: directory)
        try FileManager.default.removeItem(at: directory.appendingPathComponent(reference.source))
        let missing = try await worker.inventory([reference], authorizedParent: directory)
        #expect(missing.references == [reference] && missing.unavailable == [reference])
        #expect(missing.canAttemptImport && missing.permitsImport && !missing.allAvailable)
        // Importing republishes the identical content-addressed asset.
        let again = try await worker.importImage(bytes, root: "Note.assets", references: [reference], authorizedParent: directory)
        #expect(again == reference)
        let references = try Set((0...50).map { try ManagedImageReference("Note.assets/" + String(format: "%064x", $0) + ".png") })
        let over = try await worker.inventory(references, authorizedParent: directory)
        #expect(over.references == references && over.exceedsBudget && !over.permitsImport && !over.canAttemptImport && !over.allAvailable)
    }
    @Test func cancelledWorkerCreatesNoReferenceOrAsset() async throws {
        let worker = ImageAssetWorker(), input = try encoded(), parent = directory
        let task = Task {
            try await worker.importImage(input, root: "Cancelled.assets", references: [], authorizedParent: parent)
        }
        task.cancel()
        await #expect(throws: ImageAssetError.cancelled) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("Cancelled.assets").path))
    }
}

extension ImageAssetTests {
    @Test func losslessPNGNormalizationPreservesRGBAAndSRGBProfile() throws {
        let original = try encoded(.png), normalized = try ImageNormalizer.png(original)
        func rgba(_ data: Data) throws -> ([UInt8], String?) {
            let source = CGImageSourceCreateWithData(data as CFData, nil)!
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let bytes = Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
            return (bytes, image.colorSpace?.name as String?)
        }
        let before = try rgba(original), after = try rgba(normalized)
        #expect(after.0 == before.0)
        #expect(after.1 == before.1)
        #expect(after.0[3] == 128)
        #expect(after.0[0] == 128)
        #expect(after.0[2] == 0)
    }
    @Test func preflightRejectsPixelCountBeforeFullDecode() throws {
        // A compressible 16,004,000-pixel fixture, under the 8192 edge cap.
        let input = try encoded(.png, width: 4001, height: 4000)
        #expect(input.count < ImageAssetLimits.encodedBytes)
        #expect(throws: ImageAssetError.pixelLimit) { try ImageNormalizer.png(input) }
    }
    @Test func exclusivePublicationSurvivesConcurrentSameContentWriters() async throws {
        let input = try encoded(), png = try ImageNormalizer.png(input), parent = directory
        let results = try await withThrowingTaskGroup(of: ManagedImageReference.self) { group in
            for _ in 0..<32 {
                group.addTask {
                    try ImageAssetDirectory(authorizedParent: parent).publish(png: png, root: "Shared.assets")
                }
            }
            var references = Set<ManagedImageReference>()
            for try await reference in group { references.insert(reference) }
            return references
        }
        #expect(results.count == 1)
        let reference = try #require(results.first)
        #expect(try ImageAssetDirectory(authorizedParent: parent).verifiedData(for: reference) == png)
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.appendingPathComponent(reference.root).path) == [reference.filename])
    }
}

extension ImageAssetTests {
    @Test func thumbnailsAreBoundedAndCacheReleaseIsExplicit() async throws {
        let png = try ImageNormalizer.png(encoded(width: 2400, height: 1200))
        let store = try ImageAssetDirectory(authorizedParent: directory)
        let reference = try store.publish(png: png, root: "Large.assets"), renderer = ImagePreviewRenderer()
        let preview = try await renderer.thumbnail(reference, authorizedParent: directory, generation: "fixture")
        #expect(preview.width == 1600 && preview.height == 800)
        #expect(preview.decodedCost == 1600 * 800 * 4)
        #expect(await renderer.cachedCost == preview.decodedCost)
        let again = try await renderer.thumbnail(reference, authorizedParent: directory, generation: "fixture")
        #expect(again.png == preview.png)
        #expect(await renderer.cachedCost == preview.decodedCost)
        await renderer.clear()
        #expect(await renderer.cachedCost == 0)
    }
    @Test func thumbnailLRUEvictsByDecodedCost() async throws {
        let store = try ImageAssetDirectory(authorizedParent: directory), renderer = ImagePreviewRenderer()
        let png = try ImageNormalizer.png(encoded(width: 1600, height: 1600))
        let reference = try store.publish(png: png, root: "LRU.assets")
        for generation in ["one", "two", "three", "four"] {
            _ = try await renderer.thumbnail(reference, authorizedParent: directory, generation: generation)
            #expect(await renderer.cachedCost <= ImageAssetLimits.previewCacheBytes)
        }
        #expect(await renderer.cachedCost == 2 * 1600 * 1600 * 4)
        await renderer.clear()
        #expect(await renderer.cachedCost == 0)
    }
}

extension ImageAssetTests {
    @Test func orientationPixelsFollowEXIFNotJustSwappedDimensions() throws {
        // Six opaque, distinct colors in row-major top-to-bottom order.
        let colors: [[UInt8]] = [[255,0,0,255], [0,255,0,255], [0,0,255,255],
                                [0,255,255,255], [255,0,255,255], [255,255,0,255]]
        let pixels = Data(colors.flatMap { $0 })
        let provider = CGDataProvider(data: pixels as CFData)!
        let image = CGImage(width: 3, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        // Independent orientation expectations, index into the ORIGINAL rows.
        let expected = [[0,1,2,3,4,5], [2,1,0,5,4,3], [5,4,3,2,1,0], [3,4,5,0,1,2],
                        [0,3,1,4,2,5], [3,0,4,1,5,2], [5,2,4,1,3,0], [2,5,1,4,0,3]]
        for orientation in 1...8 {
            let input = NSMutableData()
            let destination = CGImageDestinationCreateWithData(input, UTType.tiff.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            #expect(CGImageDestinationFinalize(destination))
            let png = try ImageNormalizer.png(input as Data)
            let source = CGImageSourceCreateWithData(png as CFData, nil)!
            let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            let context = CGContext(data: nil, width: decoded.width, height: decoded.height, bitsPerComponent: 8,
                bytesPerRow: decoded.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(decoded, in: CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
            let actual = Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 24))
            #expect(actual == expected[orientation - 1].flatMap { colors[$0] }, "EXIF orientation \(orientation)")
        }
    }
}

extension ImageAssetTests {
    @Test func matchingHashDoesNotAuthorizeNonPNGContent() throws {
        let data = Data("hash-valid but not PNG".utf8), hash = ImageAssetDirectory.hash(data)
        let store = try ImageAssetDirectory(authorizedParent: directory)
        #expect(throws: ImageAssetError.unsupportedImage) { try store.publish(png: data, root: "Note.assets") }
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("Note.assets").path))
        let root = directory.appendingPathComponent("Note.assets")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let reference = try ManagedImageReference(root: "Note.assets", hash: hash)
        try data.write(to: root.appendingPathComponent(reference.filename))
        #expect(throws: ImageAssetError.unsupportedImage) { try store.verifiedData(for: reference) }
    }
    @Test func encodedRootRefersToExactlyOneLiteralDirectoryComponent() throws {
        let png = try ImageNormalizer.png(encoded()), store = try ImageAssetDirectory(authorizedParent: directory)
        let root = try ManagedImageReference.root(forNoteStem: "100% #? 猫")
        let reference = try store.publish(png: png, root: root)
        #expect(reference.source.contains("%25") && reference.source.contains("%23") && reference.source.contains("%3F"))
        #expect(try store.verifiedData(for: ManagedImageReference(reference.source)) == png)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [root])
        let nested = try store.publish(png: png, root: "Literal%2f.assets")
        #expect(nested.source.contains("%252f"))
        #expect(try store.verifiedData(for: nested) == png)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Literal%2f.assets").path))
    }
}

extension ImageAssetTests {
    @Test func portableCopyPublishesNewNoteLastAndNeverOverwritesExistingNote() async throws {
        let sourceParent=directory.appendingPathComponent("source"), destinationParent=directory.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at:sourceParent,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:destinationParent,withIntermediateDirectories:true)
        let worker=ImageAssetWorker(), input=try encoded()
        let reference=try await worker.importImage(input,root:"Original.assets",references:[],authorizedParent:sourceParent)
        let source="\u{FEFF}- ![description](\(reference.source) \"title\")\r\n", destination=destinationParent.appendingPathComponent("Renamed.md")
        try await worker.copyNote(source,references:[reference],sourceParent:sourceParent,destination:destination)
        #expect(try Data(contentsOf:destination) == Data(source.utf8))
        #expect(try ImageAssetDirectory(authorizedParent:destinationParent).verifiedData(for:reference) == (try ImageNormalizer.png(input)))
        let session=NoteSession(store:DiskNoteStore());try session.open(destination)
        #expect(session.text == String(source.dropFirst()))
        await #expect(throws:ImageAssetError.destinationExists) {
            try await worker.copyNote("replacement",references:[reference],sourceParent:sourceParent,destination:destination)
        }
        #expect(try Data(contentsOf:destination) == Data(source.utf8))
        let sameParent=sourceParent.appendingPathComponent("Same Parent Copy.md")
        try await worker.copyNote(source,references:[reference],sourceParent:sourceParent,destination:sameParent)
        #expect(try Data(contentsOf:sameParent) == Data(source.utf8))
        try FileManager.default.removeItem(at:sourceParent.appendingPathComponent(reference.source))
        let missingCopy=destinationParent.appendingPathComponent("Missing.md")
        await #expect(throws:(any Error).self) { try await worker.copyNote(source,references:[reference],sourceParent:sourceParent,destination:missingCopy) }
        #expect(!FileManager.default.fileExists(atPath:missingCopy.path))
    }
    @Test func chooserAndBase64ImportsShareNormalizationAndStrictBounds() async throws {
        let input=try encoded(.tiff), file=directory.appendingPathComponent("selected.tiff"), worker=ImageAssetWorker()
        try input.write(to:file)
        let selected=try await worker.importImageFile(file,root:"Note.assets",references:[],authorizedParent:directory)
        let pasted=try await worker.importImageBase64(input.base64EncodedString(),declaredSize:input.count,root:"Note.assets",references:[],authorizedParent:directory)
        #expect(selected == pasted)
        for invalid in ["%%%", "AA=="] {
            await #expect(throws:ImageAssetError.encodedLimit) {
                try await worker.importImageBase64(invalid,declaredSize:input.count,root:"Note.assets",references:[],authorizedParent:directory)
            }
        }
        let link=directory.appendingPathComponent("selected-link.tiff")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:file)
        await #expect(throws:ImageAssetError.unsafeFile) { try await worker.importImageFile(link,root:"Note.assets",references:[],authorizedParent:directory) }
        let fifo=directory.appendingPathComponent("pipe.tiff");#expect(mkfifo(fifo.path,0o600) == 0)
        await #expect(throws:ImageAssetError.encodedLimit) { try await worker.importImageFile(fifo,root:"Note.assets",references:[],authorizedParent:directory) }
    }
}

extension ImageAssetTests {
    @Test func jpegExpansionRejectsOversizedPNGWithoutDownsampling() throws {
        let width=4000,height=4000
        var state:UInt32=0x51cbb17
        var pixels=[UInt8](repeating:255,count:width*height*4)
        for offset in stride(from:0,to:pixels.count,by:4) {
            state=1664525 &* state &+ 1013904223
            pixels[offset]=UInt8(truncatingIfNeeded:state >> 24)
            state=1664525 &* state &+ 1013904223
            pixels[offset+1]=UInt8(truncatingIfNeeded:state >> 24)
            state=1664525 &* state &+ 1013904223
            pixels[offset+2]=UInt8(truncatingIfNeeded:state >> 24)
        }
        let provider=CGDataProvider(data:Data(pixels) as CFData)!
        let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
            provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
        let bytes=NSMutableData(), destination=CGImageDestinationCreateWithData(bytes,UTType.jpeg.identifier as CFString,1,nil)!
        CGImageDestinationAddImage(destination,image,[kCGImageDestinationLossyCompressionQuality:0.75] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        #expect(bytes.length <= ImageAssetLimits.encodedBytes)
        let start=ProcessInfo.processInfo.systemUptime
        #expect(throws:ImageAssetError.storedLimit) {try ImageNormalizer.png(bytes as Data)}
        print("IMAGE_EXPANSION_COMPONENT_FIXTURE: JPEG input \(bytes.length) bytes, 16MP, normalization \(ProcessInfo.processInfo.systemUptime-start) seconds; output rejected without downsampling. Not app/WebKit memory evidence.")
    }
}

extension ImageAssetTests {
    @Test func duplicateAssetAtUniqueCountLimitDoesNotConsumeAnotherQuotaSlot() async throws {
        let input=try encoded(),png=try ImageNormalizer.png(input),store=try ImageAssetDirectory(authorizedParent:directory)
        var references=Set<ManagedImageReference>()
        for index in 0..<50 {references.insert(try store.publish(png:png,root:"Note\(index).assets"))}
        let worker=ImageAssetWorker(),inventory=try await worker.inventory(references,authorizedParent:directory)
        #expect(!inventory.permitsImport && inventory.canAttemptImport)
        let duplicate=try await worker.importImage(input,root:"Note0.assets",references:references,authorizedParent:directory)
        #expect(references.contains(duplicate))
        await #expect(throws:ImageAssetError.importQuota) {
            try await worker.importImage(input,root:"NewUnique.assets",references:references,authorizedParent:directory)
        }
        #expect(!FileManager.default.fileExists(atPath:directory.appendingPathComponent("NewUnique.assets").path))
    }
}

extension ImageAssetTests {
    @Test func partialWritesAndEINTRCompleteBeforeFinalAssetBecomesVisible() throws {
        let png=try ImageNormalizer.png(encoded()), hash=ImageAssetDirectory.hash(png)
        let final=directory.appendingPathComponent("Partial.assets/\(hash).png")
        var io=ImageAssetIO.live,calls=0,earlyFinal=false
        io.write={fd,buffer,count in
            calls += 1;earlyFinal = earlyFinal || FileManager.default.fileExists(atPath:final.path)
            if calls == 1 {errno=EINTR;return -1}
            return Darwin.write(fd,buffer,min(count,7))
        }
        let store=try ImageAssetDirectory(authorizedParent:directory,io:io)
        let reference=try store.publish(png:png,root:"Partial.assets")
        #expect(calls > 2 && !earlyFinal)
        #expect(try ImageAssetDirectory(authorizedParent:directory).verifiedData(for:reference) == png)
    }
    @Test func injectedWriteSyncAndLinkFailuresLeaveNoPrematureFinalOrStaging() throws {
        let png=try ImageNormalizer.png(encoded())
        for fault in ["write","zero-write","sync","link"] {
            var io=ImageAssetIO.live,writes=0
            if fault == "write" {io.write={fd,buffer,count in writes += 1;if writes == 1{return Darwin.write(fd,buffer,min(count,5))};errno=ENOSPC;return -1}}
            if fault == "zero-write" {io.write={_,_,_ in 0}}
            if fault == "sync" {io.sync={_ in errno=EIO;return -1}}
            if fault == "link" {io.link={_,_,_,_ in errno=EACCES;return -1}}
            let root="\(fault).assets",store=try ImageAssetDirectory(authorizedParent:directory,io:io)
            #expect(throws:(any Error).self) {try store.publish(png:png,root:root)}
            #expect(try FileManager.default.contentsOfDirectory(atPath:directory.appendingPathComponent(root).path).isEmpty)
        }
    }
    @Test func replacementOfStagingNameCannotAuthorizeWrongContentOrDeleteReplacement() throws {
        let png=try ImageNormalizer.png(encoded()), attacker=Data("not the staged PNG".utf8)
        var io=ImageAssetIO.live,replacedPath:URL?
        io.link={fromFD,from,toFD,to in
            #expect(unlinkat(fromFD,from,0) == 0)
            let path=self.directory.appendingPathComponent("StageRace.assets").appendingPathComponent(from)
            replacedPath=path
            do {try attacker.write(to:path,options:.withoutOverwriting)} catch {Issue.record(error);errno=EIO;return -1}
            return linkat(fromFD,from,toFD,to,0)
        }
        let store=try ImageAssetDirectory(authorizedParent:directory,io:io)
        #expect(throws:ImageAssetError.contentMismatch) {try store.publish(png:png,root:"StageRace.assets")}
        let replacement=try #require(replacedPath)
        #expect(try Data(contentsOf:replacement) == attacker)
        let final=directory.appendingPathComponent("StageRace.assets/\(ImageAssetDirectory.hash(png)).png")
        #expect(try Data(contentsOf:final) == attacker)
        // No reference was returned. A future read rejects the contaminated
        // hash name, and private cleanup did not delete the replaced inode.
        #expect(throws:ImageAssetError.contentMismatch) {
            try ImageAssetDirectory(authorizedParent:directory).verifiedData(for:ManagedImageReference(root:"StageRace.assets",hash:ImageAssetDirectory.hash(png)))
        }
    }
    @Test func sidecarReplacementBetweenValidationAndLinkNeverRedirectsWrites() throws {
        let png=try ImageNormalizer.png(encoded()), root=directory.appendingPathComponent("RootRace.assets")
        let moved=directory.appendingPathComponent("Moved.assets"),outside=directory.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at:outside,withIntermediateDirectories:true)
        var io=ImageAssetIO.live
        io.link={fromFD,from,toFD,to in
            do {
                try FileManager.default.moveItem(at:root,to:moved)
                try FileManager.default.createSymbolicLink(at:root,withDestinationURL:outside)
            } catch {Issue.record(error);errno=EIO;return -1}
            return linkat(fromFD,from,toFD,to,0)
        }
        #expect(throws:ImageAssetError.unsafeFile) {try ImageAssetDirectory(authorizedParent:directory,io:io).publish(png:png,root:"RootRace.assets")}
        #expect(try FileManager.default.contentsOfDirectory(atPath:outside.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath:moved.path) == [ImageAssetDirectory.hash(png)+".png"])
    }
    @Test func parentReplacementAfterPrecheckCannotPublishIntoNewNamespace() throws {
        let parent=directory.appendingPathComponent("parent"),moved=directory.appendingPathComponent("moved")
        try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true)
        let png=try ImageNormalizer.png(encoded());var io=ImageAssetIO.live
        io.link={fromFD,from,toFD,to in
            do {
                try FileManager.default.moveItem(at:parent,to:moved)
                try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true)
            } catch {Issue.record(error);errno=EIO;return -1}
            return linkat(fromFD,from,toFD,to,0)
        }
        #expect(throws:ImageAssetError.unsafeFile) {try ImageAssetDirectory(authorizedParent:parent,io:io).publish(png:png,root:"Note.assets")}
        #expect(try FileManager.default.contentsOfDirectory(atPath:parent.path).isEmpty)
    }
    @Test func partialNoteWritesStayPrivateAndFailureNeverExposesPartialCopy() throws {
        let bytes=Data("\u{FEFF}![alt](Note.assets/\(String(repeating:"a",count:64)).png)\r\n".utf8)
        let final=directory.appendingPathComponent("Copy.md");var io=ImageAssetIO.live,calls=0,earlyFinal=false
        io.write={fd,buffer,count in calls += 1;earlyFinal = earlyFinal || FileManager.default.fileExists(atPath:final.path);return Darwin.write(fd,buffer,min(count,3))}
        try ImageAssetDirectory(authorizedParent:directory,io:io).publishNewNote(bytes,filename:"Copy.md")
        #expect(calls > 1 && !earlyFinal)
        #expect(try Data(contentsOf:final) == bytes)
        var failing=ImageAssetIO.live;failing.write={_,_,_ in errno=ENOSPC;return -1}
        #expect(throws:(any Error).self) {try ImageAssetDirectory(authorizedParent:directory,io:failing).publishNewNote(bytes,filename:"Failed.md")}
        #expect(try FileManager.default.contentsOfDirectory(atPath:directory.path) == ["Copy.md"])
    }
}

extension ImageAssetTests {
    @Test func postPublicationSyncFailureRetainsPublishedAssetsAndNotes() throws {
        let png=try ImageNormalizer.png(encoded());var syncs=0,io=ImageAssetIO.live
        io.sync={fd in syncs += 1;if syncs == 2{errno=EIO;return -1};return Darwin.fsync(fd)}
        let store=try ImageAssetDirectory(authorizedParent:directory,io:io)
        #expect(throws:ImageAssetError.io(EIO)) {try store.publish(png:png,root:"Published.assets")}
        let reference=try ManagedImageReference(root:"Published.assets",hash:ImageAssetDirectory.hash(png))
        #expect(try ImageAssetDirectory(authorizedParent:directory).verifiedData(for:reference) == png)
        #expect(try FileManager.default.contentsOfDirectory(atPath:directory.appendingPathComponent(reference.root).path) == [reference.filename])
        syncs=0
        let bytes=Data("complete published note".utf8)
        #expect(throws:ImageAssetError.io(EIO)) {try store.publishNewNote(bytes,filename:"Published.md")}
        #expect(try Data(contentsOf:directory.appendingPathComponent("Published.md")) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath:directory.path).allSatisfy{!$0.hasPrefix(".scribbit-")})
    }
}

extension ImageAssetTests {
    @Test func oversizedExternalInventoryRefusesPortableCopyBeforeDestinationPublication() async throws {
        let worker=ImageAssetWorker(),target=directory.appendingPathComponent("MustNotExist.md")
        let references=try Set((0...50).map{try ManagedImageReference(root:"Note\($0).assets",hash:String(repeating:"a",count:64))})
        await #expect(throws:ImageAssetError.copyQuota) {
            try await worker.copyNote("synthetic oversized external inventory",references:references,sourceParent:directory,destination:target)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath:directory.path).isEmpty)
    }
}

extension ImageAssetTests {
    @Test func portableCopyPrecheckRequiresALiteralManagedHash() throws {
        let hash=String(repeating:"a",count:64)
        #expect(ManagedImageReference.mayAppear(in:"before ![x](Note.assets/\(hash).png) after"))
        #expect(ManagedImageReference.mayAppear(in:"<img src=\"Note%2Eassets/\(hash).png\">"))
        for imageFree in ["plain **bold**!", "<details><b>x</b></details>", "![x](https://example.invalid/a.png)",
                          "![x][ref]\n\n[ref]: pics/a.png", String(repeating:"a",count:63) + "g" + String(repeating:"a",count:63),
                          String(repeating:"A",count:64)] {
            #expect(!ManagedImageReference.mayAppear(in:imageFree))
        }
    }
}

extension ImageAssetTests {
    @Test func openTimeScanFindsManagedImageReferences() {
        let hash=String(repeating:"a",count:64)
        #expect(ManagedImageReference.appearsManaged(in:"x ![a](Note.assets/\(hash).png) y"))
        #expect(ManagedImageReference.appearsManaged(in:"<img src=\"My%20Note.assets/\(hash).png\">"))
        for plain in ["plain text", "commit \(hash)", "![a](pics/\(hash).png)", "![a](Note.assets/\(hash).jpg)",
                      "![a](Note.assets/\(String(repeating:"A",count:64)).png)", "Note.assets/\(String(hash.dropLast())).png"] {
            #expect(!ManagedImageReference.appearsManaged(in:plain))
        }
    }
}

extension ImageAssetTests {
    @Test func resolvedFolderLetsSymlinkedNoteFoldersStoreImages() throws {
        let real = directory.appendingPathComponent("real-notes")
        let link = directory.appendingPathComponent("linked-notes")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(throws: (any Error).self) { _ = try ImageAssetDirectory(authorizedParent: link) }
        let resolved = ImageAssetDirectory.resolvedFolder(link)
        #expect(!resolved.path.contains("linked-notes") && resolved.path.hasSuffix("/real-notes"))
        let store = try ImageAssetDirectory(authorizedParent: resolved)
        let png = try ImageNormalizer.png(try encoded())
        let reference = try store.publish(png: png, root: "Note.assets")
        #expect(try store.verifiedData(for: reference) == png)
        #expect(FileManager.default.fileExists(atPath: real.appendingPathComponent(reference.source).path))
        let missing = directory.appendingPathComponent("no-such-folder")
        #expect(ImageAssetDirectory.resolvedFolder(missing) == missing.standardizedFileURL)
    }
}
