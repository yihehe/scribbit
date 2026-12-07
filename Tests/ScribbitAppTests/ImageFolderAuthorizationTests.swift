import Foundation
import Testing
@testable import Scribbit

struct ImageFolderAuthorizationTests {
    @Test func fileBookmarkCannotSubstituteForExplicitParentChoice() throws {
        let parent = URL(fileURLWithPath: "/synthetic-fixture/parent", isDirectory: true)
        let note = parent.appendingPathComponent("Note.md")
        // Rejected before bookmark creation or filesystem access.
        #expect(throws: CocoaError.self) {
            try ImageFolderAuthorization.bookmark(forChosenDirectory: note, note: note)
        }
        #expect(throws: CocoaError.self) {
            try ImageFolderAuthorization.bookmark(forChosenDirectory: parent.appendingPathComponent("other"), note: note)
        }
        #expect(throws: (any Error).self) {
            try ImageFolderAuthorization.resolve(Data("not a bookmark".utf8), note: note)
        }
    }
}

extension ImageFolderAuthorizationTests {
    @Test func syntheticDirectoryBookmarkRoundTripsThroughPublicSDKWithoutPreferences() throws {
        let directory=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/image-grant-fixtures/\(UUID().uuidString)",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:directory)}
        let note=directory.appendingPathComponent("Note.md")
        try Data("synthetic".utf8).write(to:note)
        let bookmark=try ImageFolderAuthorization.bookmark(forChosenDirectory:directory,note:note)
        let lease=try ImageFolderAuthorization.resolve(bookmark,note:note)
        #expect(lease.url.standardizedFileURL.path == directory.standardizedFileURL.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath:directory.path) == ["Note.md"])
        #expect(throws:(any Error).self) {
            try ImageFolderAuthorization.resolve(bookmark,note:directory.appendingPathComponent("other/Note.md"))
        }
        // This is public SDK serialization/scope lifetime, NOT a user picker or
        // sandbox permission-grant/revocation acceptance test.
        withExtendedLifetime(lease){}
    }
}

extension ImageFolderAuthorizationTests {
    @Test func openTimeRequestIsRequiredForImageNotesAndOfferedOnceOtherwise() {
        typealias R = ImageFolderOpenRequest
        // An existing grant never prompts.
        #expect(R.decide(hasGrant: true, hasImages: true, explicitOpen: true, declinedThisSession: false) == .none)
        // Notes with images require the grant on every open, even hover reopen or after a decline.
        #expect(R.decide(hasGrant: false, hasImages: true, explicitOpen: false, declinedThisSession: true) == .required)
        // Image-free notes: offered on an explicit open, not after a decline, not on reopen.
        #expect(R.decide(hasGrant: false, hasImages: false, explicitOpen: true, declinedThisSession: false) == .optional)
        #expect(R.decide(hasGrant: false, hasImages: false, explicitOpen: true, declinedThisSession: true) == .none)
        #expect(R.decide(hasGrant: false, hasImages: false, explicitOpen: false, declinedThisSession: false) == .none)
    }
}
