import XCTest
@testable import BroccoliApp

@MainActor
final class SettingsNavigationTests: XCTestCase {
    func testPreviewSearchRevealsTheInlineAppearancePreview() throws {
        let shell = SettingsShellModel(initialSection: .files)
        shell.searchQuery = "launcher preview"
        let result = try XCTUnwrap(shell.searchResults.first)
        shell.openSearchResult(result)
        XCTAssertEqual(shell.destination, .section(.appearance))
        XCTAssertEqual(shell.destination.title, "Appearance")
        XCTAssertEqual(shell.revealedSetting, "Launcher Preview")
        shell.goBack()
        XCTAssertEqual(shell.searchQuery, "launcher preview")
        XCTAssertTrue(shell.isSearching)
    }

    func testSidebarNavigationTraversesVisitedPanes() {
        let shell = SettingsShellModel()
        shell.selectSection(.files)
        shell.selectSection(.calculator)
        XCTAssertTrue(shell.canGoBack)
        shell.goBack()
        XCTAssertEqual(shell.destination, .section(.files))
        shell.goBack()
        XCTAssertEqual(shell.destination, .section(.general))
        XCTAssertFalse(shell.canGoBack)
        shell.goForward()
        XCTAssertEqual(shell.destination, .section(.files))
        shell.goForward()
        XCTAssertEqual(shell.destination, .section(.calculator))
        XCTAssertFalse(shell.canGoForward)
    }

    func testSearchResultRoundTripRestoresQuerySelectionAndTarget() throws {
        let shell = SettingsShellModel(initialSection: .files)
        shell.searchQuery = "home currency"
        let result = try XCTUnwrap(shell.searchResults.first)
        XCTAssertEqual(result.id, "home-currency")
        shell.openSearchResult(result)
        XCTAssertEqual(shell.destination, .section(.calculator))
        XCTAssertEqual(shell.revealedSetting, "Home Currency")
        XCTAssertTrue(shell.isSearching)
        XCTAssertEqual(shell.searchQuery, "home currency")
        shell.goBack()
        XCTAssertEqual(shell.destination, .section(.files))
        XCTAssertEqual(shell.searchQuery, "home currency")
        XCTAssertEqual(shell.selectedSearchResultID, result.id)
        XCTAssertTrue(shell.isSearching)
        shell.goBack()
        XCTAssertEqual(shell.destination, .section(.files))
        XCTAssertFalse(shell.isSearching)
        shell.goForward()
        XCTAssertEqual(shell.searchQuery, "home currency")
        shell.goForward()
        XCTAssertEqual(shell.destination, .section(.calculator))
        XCTAssertEqual(shell.revealedSetting, "Home Currency")
    }

    func testBackFromSearchChangesTheVisiblePresentation() {
        let shell = SettingsShellModel()
        shell.navigate(to: .excludedLocations)
        shell.searchQuery = "currency"
        shell.goBack()
        XCTAssertFalse(shell.isSearching)
        XCTAssertEqual(shell.destination, .excludedLocations)
        shell.goBack()
        XCTAssertEqual(shell.destination, .section(.general))
    }

    func testTypingDoesNotAddOneHistoryEntryPerCharacter() {
        let shell = SettingsShellModel()
        for query in ["c", "cu", "cur", "currency"] { shell.searchQuery = query }
        XCTAssertEqual(shell.backHistory.count, 1)
        shell.goBack()
        XCTAssertFalse(shell.isSearching)
        shell.goForward()
        XCTAssertEqual(shell.searchQuery, "currency")
    }

    func testNewNavigationAfterBackDiscardsOnlyForwardHistory() {
        let shell = SettingsShellModel()
        shell.selectSection(.files)
        shell.selectSection(.calculator)
        shell.goBack()
        shell.selectSection(.clipboard)
        XCTAssertFalse(shell.canGoForward)
        shell.goBack()
        XCTAssertEqual(shell.destination, .section(.files))
        shell.goBack()
        XCTAssertEqual(shell.destination, .section(.general))
    }

    func testTypingKeepsCurrentPaneUntilAResultIsOpenedAndClearingRestoresSections() throws {
        let shell = SettingsShellModel(initialSection: .files)
        shell.searchQuery = "currency"
        XCTAssertEqual(shell.destination, .section(.files))
        shell.moveSearchSelection(by: 1)
        XCTAssertEqual(shell.destination, .section(.files))
        let result = try XCTUnwrap(shell.searchResults.first { $0.id == shell.selectedSearchResultID })
        shell.openSelectedSearchResult()
        XCTAssertEqual(shell.destination, result.destination)
        XCTAssertEqual(shell.searchQuery, "currency")
        shell.searchQuery = ""
        XCTAssertFalse(shell.isSearching)
        XCTAssertEqual(shell.sidebarSelection, result.destination.section)
    }

    func testKeyboardSelectionOpensTheSelectedSearchResult() throws {
        let shell = SettingsShellModel()
        shell.searchQuery = "ignored applications"
        XCTAssertGreaterThanOrEqual(shell.searchResults.count, 2)
        shell.moveSearchSelection(by: 1)
        let selected = try XCTUnwrap(shell.searchResults.first { $0.id == shell.selectedSearchResultID })
        shell.openSelectedSearchResult()
        XCTAssertEqual(shell.destination, selected.destination)
        XCTAssertEqual(shell.revealedSetting, selected.anchor)
        XCTAssertTrue(shell.isSearching)
    }

    func testEmptySearchCannotOpenOrMoveSelection() {
        let shell = SettingsShellModel()
        shell.searchQuery = "no-such-setting-789xyz"
        shell.moveSearchSelection(by: 1)
        shell.openSelectedSearchResult()
        XCTAssertNil(shell.selectedSearchResultID)
        XCTAssertTrue(shell.isSearching)
        XCTAssertEqual(shell.destination, .section(.general))
        shell.dismissSearch()
        XCTAssertFalse(shell.isSearching)
    }

    func testRepeatedPaneSelectionDoesNotAddDuplicateHistory() {
        let shell = SettingsShellModel()
        shell.selectSection(.general)
        XCTAssertFalse(shell.canGoBack)
        shell.selectSection(.files)
        shell.selectSection(.files)
        XCTAssertEqual(shell.backHistory.count, 1)
    }
}
