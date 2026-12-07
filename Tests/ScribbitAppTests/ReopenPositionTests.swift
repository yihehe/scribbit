import CryptoKit
import Foundation
import Testing
@testable import Scribbit
import ScribbitCore

private final class PositionStore: NoteStore {
    var bytes = Data("hello".utf8)
    var failSave = false
    var failRead = false
    func read(_ url: URL) throws -> Data {
        if failRead { throw CocoaError(.fileReadNoPermission) }
        return bytes
    }
    func save(_ data: Data, to url: URL, replacing baseline: Data) throws {
        if failSave { throw CocoaError(.fileWriteNoPermission) }
        guard bytes == baseline else { throw NoteError.conflict }
        bytes = data
    }
}

/// The note model owns the user's place for both editors. These rules decide
/// what a reopened note may restore; the editors only apply what they are given.
struct ReopenPositionTests {
    private let url = URL(fileURLWithPath: "/example/note.md")
    private func position(_ source: String, scroll: Double = 640) -> RichEditorPosition {
        var position = RichEditorPosition(snapshot: [
            "scroll": scroll, "selection": ["type": "text", "anchor": 12, "head": 7],
        ])!
        position.source = Data(SHA256.hash(data: Data(source.utf8)))
        return position
    }

    @Test @MainActor func richPositionSurvivesHiddenSourceReleaseAndUnchangedReopen() async {
        let store = PositionStore()
        let model = NoteModel(session: NoteSession(store: store))
        #expect(model.richPosition == nil)
        // Nothing is open yet, so there is no note for a place to belong to.
        model.rememberRichPosition(position("hello"))
        #expect(model.richPosition == nil)
        #expect(await model.open(url))
        // The rich editor reports its place from inside the settlement that
        // captured it, while the model's busy gate is held.
        model.captureEditor = { [weak model] inspection in
            guard !inspection else { return nil }
            #expect(model?.isBusy == true)
            model?.rememberRichPosition(self.position("edited"))
            return "edited"
        }
        #expect(await model.close(keepPresentation: true))
        model.clearClosedPresentation()
        #expect(model.text.isEmpty)
        #expect(model.richPosition == position("edited"))
        #expect(store.bytes == Data("edited".utf8))
        // A late report after close cannot replace the place that was saved.
        model.rememberRichPosition(position("edited", scroll: 1))
        #expect(model.richPosition == position("edited"))
        model.captureEditor = nil
        #expect(await model.open(url))
        #expect(model.text == "edited")
        #expect(model.richPosition == position("edited"))
    }

    @Test @MainActor func bothViewportsFollowTheSameIdentityAndByteRules() async {
        let store = PositionStore()
        let model = NoteModel(session: NoteSession(store: store))
        let origin = CGPoint(x: 0, y: 230)
        func place() {
            model.rememberEditorSelection(NSRange(location: 3, length: 0))
            model.rememberEditorScrollOrigin(origin)
            model.rememberRichPosition(position("hello"))
        }
        #expect(await model.open(url))
        place()
        // Failed operations keep the whole place.
        store.failSave = true
        model.text = "unsaved"
        #expect(await !model.close())
        #expect(model.editorScrollOrigin == origin && model.richPosition == position("hello"))
        store.failSave = false
        model.text = "hello"
        #expect(await model.close())
        store.failRead = true
        #expect(await !model.open(url))
        #expect(model.editorScrollOrigin == origin && model.richPosition == position("hello"))
        store.failRead = false

        // A same-length external edit keeps the clamped caret, drops both viewports.
        store.bytes = Data("world".utf8)
        #expect(await model.open(url))
        #expect(model.editorSelection.location == 3)
        #expect(model.editorScrollOrigin == nil && model.richPosition == nil)

        // Explicit reload: identical bytes keep them, changed bytes drop them.
        place()
        await model.reload()
        #expect(model.editorScrollOrigin == origin && model.richPosition == position("hello"))
        store.bytes = Data("other".utf8)
        await model.reload()
        #expect(model.editorScrollOrigin == nil && model.richPosition == nil)

        // Another file inherits nothing, not even the caret.
        place()
        #expect(await model.close())
        #expect(await model.open(URL(fileURLWithPath: "/example/other.md")))
        #expect(model.editorSelection == NSRange(location: 0, length: 0))
        #expect(model.editorScrollOrigin == nil && model.richPosition == nil)

        // Reset forgets everything.
        place()
        #expect(await model.resetDiscardingEdits())
        #expect(model.editorSelection == NSRange(location: 0, length: 0))
        #expect(model.editorScrollOrigin == nil && model.richPosition == nil)
    }

    @Test @MainActor func untitledDraftKeepsItsPlaceUntilDiscardedOrReplaced() async throws {
        let model = NoteModel(session: NoteSession(store: PositionStore()))
        model.openUntitled()
        model.text = "draft"
        model.rememberEditorSelection(NSRange(location: 2, length: 0))
        model.rememberEditorScrollOrigin(CGPoint(x: 0, y: 90))
        model.rememberRichPosition(position("draft"))
        // Hover dismissal and reopening keep the RAM draft and its place.
        #expect(await model.close())
        model.openUntitled()
        #expect(model.text == "draft")
        #expect(model.editorSelection.location == 2)
        #expect(model.editorScrollOrigin == CGPoint(x: 0, y: 90) && model.richPosition == position("draft"))

        // Saving the draft to a file is the same note: its place carries over.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("scribbit-position-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let saved = NoteModel()
        saved.openUntitled()
        saved.text = "draft"
        saved.rememberRichPosition(position("draft"))
        saved.rememberEditorSelection(NSRange(location: 2, length: 0))
        #expect(await saved.saveUntitled(to: directory.appendingPathComponent("Saved.md")))
        #expect(saved.richPosition == position("draft") && saved.editorSelection.location == 2)
        #expect(await saved.close())

        // Explicit discard forgets it.
        model.discardUntitled()
        #expect(model.editorSelection == NSRange(location: 0, length: 0))
        #expect(model.editorScrollOrigin == nil && model.richPosition == nil)

        // Returning to the untitled notepad from a file starts fresh.
        let file = NoteModel(session: NoteSession(store: PositionStore()))
        #expect(await file.open(url))
        file.rememberEditorSelection(NSRange(location: 4, length: 0))
        file.rememberRichPosition(position("hello"))
        #expect(await file.close())
        file.openUntitled()
        #expect(file.editorSelection == NSRange(location: 0, length: 0) && file.richPosition == nil)
    }

    @Test @MainActor func leavingRichModeRecordsItsPlaceForTheWayBack() async {
        let model = NoteModel(session: NoteSession(store: PositionStore()))
        #expect(await model.open(url))
        model.captureEditor = { [weak model] _ in
            model?.rememberRichPosition(self.position("hello"))
            return "hello"
        }
        var activatedSource = false
        #expect(await model.changeEditorMode(toRich: false, importRich: { _, _ in false },
                                             activateSource: { activatedSource = true }))
        #expect(activatedSource && model.richPosition == position("hello"))
        // The file baseline did not move and nothing became dirty.
        #expect(!model.isDirty)
    }

    @Test func snapshotPositionsAcceptOnlyTheBoundedEditorShape() {
        let caret = RichEditorPosition(snapshot: ["scroll": 12.5, "selection": ["type": "text", "anchor": 9, "head": 3]])
        #expect(caret?.scroll == 12.5)
        #expect(caret?.selection == .init(type: "text", offsets: ["anchor": 9, "head": 3]))
        // Structural kinds are kept, with only the offsets ProseMirror defines.
        let node = RichEditorPosition(snapshot: ["scroll": 0, "selection": ["type": "node", "anchor": 4, "extra": 9]])
        #expect(node?.selection == .init(type: "node", offsets: ["anchor": 4]))
        #expect(RichEditorPosition(snapshot: ["scroll": 3, "selection": ["type": "all"]])?.selection
                == .init(type: "all", offsets: [:]))
        // A negative offset is dropped; a negative scroll is floored.
        let floored = RichEditorPosition(snapshot: ["scroll": -40.0, "selection": ["type": "text", "anchor": -1, "head": 2]])
        #expect(floored?.scroll == 0 && floored?.selection == .init(type: "text", offsets: ["head": 2]))
        // No usable scroll offset means no position at all.
        for body: [String: Any] in [[:], ["scroll": "12"], ["scroll": Double.nan], ["scroll": Double.infinity],
                                    ["selection": ["type": "text", "anchor": 1, "head": 1]]] {
            #expect(RichEditorPosition(snapshot: body) == nil)
        }
        // A malformed selection is dropped without discarding the viewport.
        for selection: Any in ["text", ["anchor": 1], ["type": 7], ["type": ""], ["type": "text; drop"],
                               ["type": String(repeating: "a", count: 17)]] {
            let position = RichEditorPosition(snapshot: ["scroll": 5, "selection": selection])
            #expect(position?.scroll == 5 && position?.selection == nil)
        }
    }

    @Test func positionPayloadRoundTripsAndNamesItsExactSource() async {
        let body: [String: Any] = ["scroll": 321.5, "selection": ["type": "cell", "anchor": 30, "head": 44]]
        let source = "# Title\r\n\r\ncafé 🐸\r\n"
        var position = RichEditorPosition(snapshot: body)!
        #expect(position.source.isEmpty)
        position.source = await RichEditorPosition.fingerprint(source)
        #expect(position.source == Data(SHA256.hash(data: Data(source.utf8))))
        // Canonically equal text with different bytes is a different source.
        #expect(await RichEditorPosition.fingerprint("cafe\u{301}") != RichEditorPosition.fingerprint("café"))
        let payload = position.payload
        #expect(payload["scroll"] as? Double == 321.5)
        #expect(RichEditorPosition(snapshot: payload, source: position.source) == position)
        var bare = position
        bare.selection = nil
        #expect(bare.payload["selection"] == nil && bare.payload["scroll"] as? Double == 321.5)
    }
}
