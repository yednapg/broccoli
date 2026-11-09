import Foundation
import XCTest
@testable import BroccoliApp

final class FilesSettingsFolderSelectionTests: XCTestCase {
    private let original = FileSearchFolder(path: "/Users/example/Original", bookmark: Data([1]))
    private let replacement = FileSearchFolder(path: "/Users/example/Replacement", bookmark: Data([2]))

    func testAddingFolderPreservesEitherScope() {
        for scope in FileSearchScope.allCases {
            let preferences = FileSearchPreferences(enabled: false, scope: scope, folders: [original])
            let updated = FileSearchSettingsPresentation.adding([replacement], to: preferences)
            XCTAssertEqual(updated.scope, scope)
            XCTAssertFalse(updated.enabled)
            XCTAssertEqual(updated.folders, [original, replacement])
        }
    }

    func testRecoveryReplacesFolderWithoutChangingEitherScope() {
        for scope in FileSearchScope.allCases {
            let preferences = FileSearchPreferences(scope: scope, folders: [original])
            let updated = FileSearchSettingsPresentation.adding(
                [replacement], replacing: original.path, to: preferences
            )
            XCTAssertEqual(updated.scope, scope)
            XCTAssertEqual(updated.folders, [replacement])
        }
    }

    func testCancelledRecoveryPreservesFolderAndScope() {
        let preferences = FileSearchPreferences(scope: .selectedFolders, folders: [original])
        XCTAssertEqual(
            FileSearchSettingsPresentation.adding([], replacing: original.path, to: preferences),
            preferences
        )
    }
}
