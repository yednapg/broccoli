import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherPreviewAnchorTests: XCTestCase {
    func testDeletingBackToMatchesKeepsResultsInsideThePreviewStage() throws {
        for design in LauncherDesign.allCases {
            let entries = (1...8).map { index in
                CachedApplication(path: "/Applications/Notes\(index).app",
                    bundleIdentifier: "test.notes\(index)", displayName: "Notes \(index)", modifiedAt: nil).searchEntry
            }
            let renderer = LauncherPreviewRenderer(environmentProvider: {
                .init(reducesTransparency: true, increasesContrast: false, resolvedAppearance: .light)
            })
            // Settings can appear before the real catalog finishes loading.
            renderer.updateSearchSnapshot(.empty)
            var preferences = LauncherAppearancePreferences.defaults(design: design)
            preferences.visibleResultCount = 10
            let host = LauncherInteractivePreviewHostView(configuration:
                renderer.interactiveConfiguration(for: preferences), interactive: true, fillsWidth: true)
            renderer.updateSearchSnapshot(SearchSnapshot(entries: entries))
            host.update(configuration: renderer.interactiveConfiguration(for: preferences),
                        interactive: true, fillsWidth: true)
            let content = try XCTUnwrap(host.content)
            let field = content.previewSearchField
            // Exercise the native text-change callback, including deletion back to matches.
            for query in ["notes", "notes xyz", "notes xy", "notes x", "notes", "note", ""] {
                field.stringValue = query
                content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
                content.layoutSubtreeIfNeeded()
                let surface = try XCTUnwrap(content.subviews.first)
                XCTAssertGreaterThanOrEqual(surface.frame.minY, -0.01, query)
                XCTAssertLessThanOrEqual(surface.frame.maxY, content.bounds.maxY + 0.01, query)
                XCTAssertLessThanOrEqual(content.displayedResultIDs.count, 3, query)
                if query == "notes" || query == "note" {
                    XCTAssertEqual(content.displayedResultIDs.count, 3, query)
                }
            }
            XCTAssertEqual(renderer.interactiveConfiguration(for: preferences).descriptor.visibleResultCount, 3)
            XCTAssertEqual(preferences.visibleResultCount, 10)
            XCTAssertNil(host.window)
        }
    }

    func testDeletionHidesCompletionUntilTypingResumes() throws {
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: true, increasesContrast: false, resolvedAppearance: .light)
        })
        let host = LauncherInteractivePreviewHostView(configuration:
            renderer.interactiveConfiguration(for: .defaults(design: .liquidGlass)),
            interactive: true, fillsWidth: true)
        let content = try XCTUnwrap(host.content)
        let field = try XCTUnwrap(content.previewSearchField as? LauncherNativeSearchField)
        field.stringValue = ""
        content.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification, object: field))
        field.stringValue = "notes"
        content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertFalse(field.suppressCompletion)
        field.stringValue = "note"
        content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertTrue(field.suppressCompletion)
        field.stringValue = "notes"
        content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertFalse(field.suppressCompletion)
    }

    func testTabAndShiftTabCyclePreviewCategories() throws {
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: true, increasesContrast: false, resolvedAppearance: .light)
        })
        let config = renderer.interactiveConfiguration(for: .defaults(design: .liquidGlass))
        let host = LauncherInteractivePreviewHostView(configuration: config, interactive: true, fillsWidth: true)
        let content = try XCTUnwrap(host.content)
        let editor = NSTextView()
        XCTAssertTrue(content.control(content.previewSearchField, textView: editor,
                                      doCommandBy: #selector(NSResponder.insertTab(_:))))
        XCTAssertEqual(content.displayedCategoryChips.active, .applications)
        XCTAssertEqual(content.displayedResultIDs, [LauncherPreviewFixture.standard.results[0].entry.id])
        XCTAssertTrue(content.cycleInteractiveCategory(forward: true))
        XCTAssertEqual(content.displayedCategoryChips.active, .settings)
        XCTAssertTrue(content.control(content.previewSearchField, textView: editor,
                                      doCommandBy: #selector(NSResponder.insertBacktab(_:))))
        XCTAssertEqual(content.displayedCategoryChips.active, .applications)
        XCTAssertNil(host.window)
    }

    func testTypingKeepsSearchGeometryAndFocusChromeStable() throws {
        for design in LauncherDesign.allCases {
            let renderer = LauncherPreviewRenderer(environmentProvider: {
                .init(reducesTransparency: true, increasesContrast: false, resolvedAppearance: .light)
            })
            let scene = LauncherPreviewSceneView(configuration: renderer.interactiveConfiguration(
                for: .defaults(design: design)), interactive: true)
            scene.frame = NSRect(x: 0, y: 0, width: 604, height: 250)
            let content = try XCTUnwrap(scene.launcher.content)
            var first: NSRect?
            for query in ["screen", "sharing", "", "no match", "screen"] {
                content.setInteractiveQuery(query)
                for _ in 0..<2 {
                    scene.layoutSubtreeIfNeeded()
                    scene.launcher.layoutSubtreeIfNeeded()
                }
                XCTAssertEqual(scene.launcher.frame.maxY, scene.bounds.maxY - 24, accuracy: 0.01)
                let field = content.previewSearchField
                let rectangle = field.convert(field.bounds, to: scene)
                if let first {
                    XCTAssertEqual(rectangle.minX, first.minX, accuracy: 0.01)
                    // Native text controls can snap within one backing pixel.
                    XCTAssertEqual(rectangle.maxY, first.maxY, accuracy: 0.5)
                    XCTAssertEqual(rectangle.width, first.width, accuracy: 0.01)
                } else { first = rectangle }
                XCTAssertEqual(field.focusRingType, .none)
                XCTAssertNil(scene.window)
            }
        }
    }
}
