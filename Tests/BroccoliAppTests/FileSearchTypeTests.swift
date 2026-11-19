import Foundation
import XCTest
@testable import BroccoliApp

final class FileSearchTypeTests: XCTestCase {
    func testOldPreferencesSearchAllTypesAndNewChoicesRoundTrip() throws {
        let legacy = try JSONDecoder().decode(FileSearchPreferences.self, from: Data(#"{"enabled":true}"#.utf8))
        XCTAssertEqual(legacy.typeFilter, FileSearchTypeFilter())

        var preferences = legacy
        preferences.typeFilter = .init(mode: .selected, extensions: ["PNG", ".jpg", "jpg", "*"], includesFolders: false)
        let roundTrip = try PropertyListDecoder().decode(
            FileSearchPreferences.self, from: PropertyListEncoder().encode(preferences)
        )
        XCTAssertEqual(roundTrip.typeFilter, .init(mode: .selected, extensions: ["jpg", "png"], includesFolders: false))
    }

    func testExtensionListNormalizesInputAndMatchesWholeExtensions() {
        let extensions = FileSearchTypeFilter.parse(" .PNG, jpeg jpg\nMP4, docx, ppt, PPTX, *pdf, a/b")
        XCTAssertEqual(extensions, ["docx", "jpeg", "jpg", "mp4", "png", "ppt", "pptx"])
        let filter = FileSearchTypeFilter(mode: .selected, extensions: extensions, includesFolders: false)
        XCTAssertTrue(filter.includes(fileExtension: "JPG", isDirectory: false))
        XCTAssertFalse(filter.includes(fileExtension: "jpgg", isDirectory: false))
        XCTAssertFalse(filter.includes(fileExtension: "jpg", isDirectory: true))
        XCTAssertFalse(filter.includes(fileExtension: "", isDirectory: false))
    }

    func testFoldersAreIndependentOfSelectedExtensions() {
        var filter = FileSearchTypeFilter(mode: .selected, extensions: ["png", "pdf"])
        XCTAssertTrue(filter.includes(fileExtension: "", isDirectory: true))
        XCTAssertFalse(filter.includes(fileExtension: "", isDirectory: false))
        filter.extensions = []
        XCTAssertTrue(filter.includes(fileExtension: "png", isDirectory: true))
        XCTAssertFalse(filter.includes(fileExtension: "png", isDirectory: false))
    }

    func testOrdinarySearchRequiresANameAndLeavesDependencyMatchesToExplicitSearch() {
        let candidate = [
            NSMetadataItemFSNameKey: "package.js",
            NSMetadataItemPathKey: "/Users/test/project/node_modules/package.js",
        ]
        XCTAssertFalse(FileSearchMetadataPredicate.make(text: "project", kind: .ordinary)
            .evaluate(with: candidate))
        XCTAssertTrue(FileSearchMetadataPredicate.make(text: "project", kind: .dedicated)
            .evaluate(with: candidate))
        let url = URL(fileURLWithPath: candidate[NSMetadataItemPathKey]!)
        XCTAssertFalse(FileSearchRequestKind.ordinary.includes(path: url, text: "package"))
        XCTAssertTrue(FileSearchRequestKind.ordinary.includes(path: url, text: "project/node_modules"))
        XCTAssertTrue(FileSearchRequestKind.dedicated.includes(path: url, text: "package"))
        let cache = URL(fileURLWithPath: "/Users/test/project/__pycache__/avatar.pyc")
        XCTAssertFalse(FileSearchRequestKind.ordinary.includes(path: cache, text: "av"))
        XCTAssertTrue(FileSearchRequestKind.dedicated.includes(path: cache, text: "av"))
    }

    func testMetadataSearchIncludesDocumentContentsInBothModes() {
        let document = [
            NSMetadataItemFSNameKey: "report.pdf",
            NSMetadataItemTextContentKey: "An orchard near the river",
        ]
        for kind in [FileSearchRequestKind.ordinaryContent, .dedicatedContent] {
            XCTAssertTrue(FileSearchMetadataPredicate.make(text: "orchard", kind: kind).evaluate(with: document))
            XCTAssertFalse(FileSearchMetadataPredicate.make(text: "report", kind: kind).evaluate(with: document))
            XCTAssertFalse(FileSearchMetadataPredicate.make(text: "absent", kind: kind).evaluate(with: document))
        }
    }

    func testOrdinaryFilesMatchAtWordStarts() {
        func rank(_ name: String, query: String = "ave") -> Int? {
            FileSearchRequestKind.ordinaryNameScore(name, query: query, compactQuery: query)
        }
        XCTAssertNil(rank("composer-draft-saved.png"))
        XCTAssertEqual(rank("Avec", query: "avec"), 1_000)
        XCTAssertEqual(rank("Avec notes.pdf"), 800)
        XCTAssertEqual(rank("release-avec-notes.pdf"), 650)
        XCTAssertNil(rank("report.docx", query: "por"))
    }
}
