import Foundation

/// UI-independent lifecycle. Failed reads/writes never destroy the current buffer.
/// Decodes note bytes the same way on every macOS release. Foundation's
/// String(data:encoding:) strips a leading UTF-8 BOM on newer systems but
/// keeps it as U+FEFF on macOS 15, so validate with Foundation and decode
/// without it. Exactly one encoding BOM is removed; NoteSession re-adds it
/// on save and copy from the byte baseline.
public enum NoteText {
    public static let utf8BOM = Data([0xEF, 0xBB, 0xBF])

    public static func decode(_ bytes: Data) -> String? {
        guard String(data: bytes, encoding: .utf8) != nil else { return nil }
        let body = bytes.starts(with: utf8BOM) ? bytes.dropFirst(utf8BOM.count) : bytes[...]
        // Valid UTF-8, so this decode is lossless and never strips a BOM.
        return String(decoding: body, as: UTF8.self)
    }
}

public final class NoteSession {
    public private(set) var url: URL?
    public private(set) var isOpen = false
    public var text = ""
    private var baseline = Data()
    private var decodedBaseline = ""
    private let store: NoteStore
    public var isDirty: Bool { isOpen && !text.utf8.elementsEqual(decodedBaseline.utf8) }

    public init(store: NoteStore = DiskNoteStore()) { self.store = store }

    /// Call only after the old session has successfully closed.
    /// expectedBytes is used only when adopting a newly created draft file.
    /// Validate raw bytes before decoding; NoteText strips one encoding BOM.
    public func open(_ url: URL, expectedBytes: Data? = nil) throws {
        guard !isOpen else { return }
        let bytes = try store.read(url)
        if let expectedBytes, bytes != expectedBytes { throw NoteError.conflict }
        guard let decoded = NoteText.decode(bytes) else { throw NoteError.invalidUTF8 }
        self.url = url
        baseline = bytes
        text = decoded
        decodedBaseline = decoded
        isOpen = true
    }

    /// Explicit discard action; reads first so a failed reload preserves edits.
    public func reloadDiscardingEdits() throws {
        guard let url, isOpen else { throw NoteError.notOpen }
        store.invalidateCache()
        let bytes = try store.read(url)
        guard let decoded = NoteText.decode(bytes) else { throw NoteError.invalidUTF8 }
        baseline = bytes
        text = decoded
        decodedBaseline = decoded
    }

    public func save() throws {
        guard isOpen, let url else { throw NoteError.notOpen }
        // Don't touch externally modified files when we have nothing to save.
        guard isDirty else { return }
        var bytes = Data(text.utf8)
        // NoteText.decode drops an encoding BOM from the editable text. Keep the
        // original byte baseline for conflicts and preserve its BOM on edits.
        let bom = Data([0xEF, 0xBB, 0xBF])
        if baseline.starts(with: bom), !bytes.starts(with: bom) { bytes = bom + bytes }
        // A newly adopted BOM draft may retain the marker in its UI string,
        // while NoteText decoded the session baseline without it. Equal
        // serialized bytes are a clean no-op, not an atomic rewrite.
        if bytes == baseline {
            decodedBaseline = text
            return
        }
        try store.save(bytes, to: url, replacing: baseline)
        baseline = bytes
        decodedBaseline = text
    }

    /// Export a captured CURRENT text buffer using this session's encoding
    /// marker, without reading/writing or moving its conflict baseline. Image-
    /// bearing portable copies need the raw BOM even though UTF-8 decoding
    /// removed it from the editable String. Asset ownership stays elsewhere.
    public func copyBytes(for source:String) throws -> Data {
        guard isOpen else { throw NoteError.notOpen }
        var bytes=Data(source.utf8)
        let bom=Data([0xEF,0xBB,0xBF])
        if baseline.starts(with:bom), !bytes.starts(with:bom) {bytes=bom+bytes}
        guard bytes.count <= DiskNoteStore.maximumBytes else {throw NoteError.tooLarge}
        return bytes
    }

    public func close() throws {
        guard isOpen else { return }
        try save()
        isOpen = false
        text = ""
        baseline = Data()
        decodedBaseline = ""
    }
    /// Explicitly confirmed app reset only. No reads, writes or file deletion.
    public func resetDiscardingEdits() {
        store.invalidateCache()
        url = nil
        isOpen = false
        text = ""
        baseline = Data()
        decodedBaseline = ""
    }

}
