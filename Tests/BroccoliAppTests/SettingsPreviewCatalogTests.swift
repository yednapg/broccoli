import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class SettingsPreviewCatalogTests: XCTestCase {
    func testNativeSidebarCannotShrinkOrCollapse() {
        let split = NSSplitViewController()
        let item = NSSplitViewItem(sidebarWithViewController: NSViewController())
        split.addSplitViewItem(item)
        SettingsSidebarWidthPolicy.configure(in: split)
        XCTAssertEqual(item.minimumThickness, SettingsShellLayout.sidebarWidth)
        XCTAssertEqual(item.maximumThickness, SettingsShellLayout.sidebarWidth)
        XCTAssertFalse(item.canCollapse)
    }

    func testPreviewFindsRealCatalogEntriesOutsideTheSample() throws {
        let application = CachedApplication(path: "/Applications/Notes.app",
            bundleIdentifier: "com.apple.Notes", displayName: "Notes", modifiedAt: nil).searchEntry
        let snapshot = SearchSnapshot(entries: [application])
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: true, increasesContrast: false, resolvedAppearance: .light)
        })
        renderer.updateSearchSnapshot(snapshot)
        let configuration = renderer.interactiveConfiguration(for: .defaults(design: .liquidGlass))
        let host = LauncherInteractivePreviewHostView(configuration: configuration, interactive: true, fillsWidth: true)
        let content = try XCTUnwrap(host.content)
        content.setInteractiveQuery("notes")
        XCTAssertEqual(content.displayedResultIDs, [application.id])
        renderer.updateSearchSnapshot(.empty)
        host.update(configuration: renderer.interactiveConfiguration(for: .defaults(design: .liquidGlass)),
                    interactive: true, fillsWidth: true)
        XCTAssertTrue(host.content === content)
        XCTAssertEqual(content.interactiveQuery, "notes")
        XCTAssertTrue(content.displayedResultIDs.isEmpty)
        XCTAssertNil(host.window)
    }
}
