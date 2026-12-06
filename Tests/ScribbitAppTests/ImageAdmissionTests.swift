import Foundation
import Testing
import ScribbitCore
@testable import Scribbit

struct ImageAdmissionTests {
    @Test @MainActor func sameNoteClipboardInventoryRequiresBoundedManagedReferences() throws {
        let source="Original.assets/" + String(repeating:"a",count:64) + ".png"
        let reference=try ManagedImageReference(source)
        #expect(try RichMarkdownEditor.sameNoteClipboardReferences([source]) == [reference])
        for value:Any in [[],[String(repeating:"x",count:2049)],["https://example.invalid/x.png"],
                           Array(repeating:"x",count:51).enumerated().map {"N\($0.offset).assets/" + String(repeating:"a",count:64) + ".png"},
                           ["../x.png"],123] {
            #expect(throws:(any Error).self) {try RichMarkdownEditor.sameNoteClipboardReferences(value)}
        }
    }
    let source = "Original.assets/" + String(repeating:"a",count:64) + ".png"
    func document(_ attrs:[String:Any]) -> [String:Any] {
        ["type":"doc","content":[["type":"paragraph","content":[["type":"image","attrs":attrs]]]]]
    }
    @Test func onlyExplicitImageCandidateEnablesTheFeature() {
        #expect(!ImageFeaturePolicy.enabled(info:nil))
        #expect(!ImageFeaturePolicy.enabled(info:["ScribbitImageCandidate":true]))
        #expect(!ImageFeaturePolicy.enabled(info:["ScribbitMilkdownCandidate":true]))
        #expect(!ImageFeaturePolicy.enabled(info:["ScribbitMilkdownCandidate":true,"ScribbitImageCandidate":"true"]))
        #expect(ImageFeaturePolicy.enabled(info:["ScribbitMilkdownCandidate":true,"ScribbitImageCandidate":true]))
    }
    @Test func imageAdmissionIsExplicitAndIndependentlyBounded() throws {
        let attrs:[String:Any] = ["src":source,"alt":"猫 🐸","title":"Independent title"]
        let doc = document(attrs)
        #expect(throws:(any Error).self) { try RichMarkdownPolicy.validateJSON(doc) }
        #expect(try RichMarkdownPolicy.validateJSON(doc,imagesEnabled:true)["type"] as? String == "doc")
        for invalid in ["https://example.invalid/x.png","file:///private/x.png","data:image/png;base64,AA", "scribbit-asset://preview/1234", "../x.png",
                        "Original.assets%2foutside/" + String(repeating:"a",count:64) + ".png"] {
            #expect(throws:(any Error).self) { try RichMarkdownPolicy.validateJSON(document(["src":invalid,"alt":"","title":""]),imagesEnabled:true) }
        }
        for key in ["alt","title"] {
            var oversized=attrs;oversized[key]=String(repeating:"x",count:8193)
            #expect(throws:(any Error).self) { try RichMarkdownPolicy.validateJSON(document(oversized),imagesEnabled:true) }
        }
        var unknown=attrs;unknown["preview"]="private"
        #expect(throws:(any Error).self) { try RichMarkdownPolicy.validateJSON(document(unknown),imagesEnabled:true) }
        for marks in [[["type":"strong"]],[["type":"link","attrs":["href":"https://example.invalid","title":NSNull()]]]] {
            let marked:[String:Any]=["type":"doc","content":[["type":"paragraph","content":[["type":"image","attrs":attrs,"marks":marks]]]]]
            #expect(try RichMarkdownPolicy.validateJSON(marked,imagesEnabled:true)["type"] as? String == "doc")
        }
        let unknownMark:[String:Any]=["type":"doc","content":[["type":"paragraph","content":[["type":"image","attrs":attrs,"marks":[["type":"underline"]]]]]]]
        #expect(throws:(any Error).self) { try RichMarkdownPolicy.validateJSON(unknownMark,imagesEnabled:true) }
        var nonString=attrs;nonString["alt"]=3
        #expect(throws:(any Error).self) { try RichMarkdownPolicy.validateJSON(document(nonString),imagesEnabled:true) }
    }
    @Test func imageSnapshotRetainsOriginalBytesAndRequiresSourceForEdits() throws {
        let doc=document(["src":source,"alt":"alt","title":"title"])
        let bytes=try JSONSerialization.data(withJSONObject:doc,options:[.sortedKeys,.withoutEscapingSlashes])
        let original="\u{FEFF}![alt]("+source+" 'title')\r\n"
        let unchanged=try RichMarkdownPolicy.snapshotSource(document:doc,committedDocument:bytes,originalSource:original,serializedSource:nil,
            sourceHasBOM:true,sourceUsesCRLF:true,imagesEnabled:true)
        #expect(unchanged.source.utf8.elementsEqual(original.utf8))
        let changed=document(["src":source,"alt":"new description","title":"title"])
        #expect(throws:(any Error).self) { try RichMarkdownPolicy.snapshotSource(document:changed,committedDocument:bytes,originalSource:original,
            serializedSource:nil,sourceHasBOM:true,sourceUsesCRLF:true,imagesEnabled:true) }
        let serialized="![new description]("+source+" \"title\")\n"
        let accepted=try RichMarkdownPolicy.snapshotSource(document:changed,committedDocument:bytes,originalSource:original,
            serializedSource:serialized,sourceHasBOM:true,sourceUsesCRLF:true,imagesEnabled:true)
        #expect(accepted.source == "\u{FEFF}" + serialized.replacingOccurrences(of:"\n",with:"\r\n"))
    }
    @Test func pasteEnvelopeRejectsBoundsAndMalformedTypesBeforeDecode() throws {
        #expect(try ImagePastePayload.validate(["bytes":"AQIDBA==","encodedSize":4]).size == 4)
        for body:[String:Any] in [["bytes":123,"encodedSize":4],["bytes":"AA==","encodedSize":0],
                                  ["bytes":"AA==","encodedSize":ImageAssetLimits.encodedBytes+1],
                                  ["bytes":String(repeating:"A",count:((ImageAssetLimits.encodedBytes+2)/3)*4+1),"encodedSize":1]] {
            #expect(throws:ImageAssetError.encodedLimit) { try ImagePastePayload.validate(body) }
        }
    }
}
