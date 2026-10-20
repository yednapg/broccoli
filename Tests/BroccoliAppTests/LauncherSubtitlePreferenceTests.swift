import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherSubtitlePreferenceTests: XCTestCase {
    func testLiquidGlassSubtitleToggleUpdatesLiveLauncherAndPreview() throws {
        _ = NSApplication.shared
        let fixture = LauncherPreviewFixture.standard
        let application = try XCTUnwrap(fixture.results.first { $0.entry.kind == .application })
        let location = try XCTUnwrap(LauncherApplicationLocation.line(for: application.entry))

        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = mode
            let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
            controller.applyAppearance(preferences)
            controller.showForAutomatedTests()
            defer { controller.dismiss(notify: false) }
            controller.setMode(.main, initialQuery: fixture.query)
            controller.apply(fixture.results)
            let preview = LauncherPreviewContentView(
                descriptor: LauncherThemeController().descriptor(for: preferences),
                fixture: fixture, iconProvider: LauncherPreviewIconProvider(), interactive: true)
            preview.prepareForCapture()
            let originalHeight = controller.currentPanelHeight

            for showsSubtitles in [false, true, false] {
                preferences.showsSubtitles = showsSubtitles
                // Layout preferences take effect when the launcher next opens.
                controller.dismiss(notify: false)
                controller.applyAppearance(preferences)
                controller.showForAutomatedTests()
                controller.setMode(.main, initialQuery: fixture.query)
                controller.apply(fixture.results)
                let theme = LauncherThemeController().descriptor(for: preferences)
                preview.updateAppearance(theme)
                let live = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)

                for (name, root) in [("live", live), ("preview", preview)] {
                    root.layoutSubtreeIfNeeded()
                    let table = try XCTUnwrap(descendants(root).compactMap { $0 as? NSTableView }.first)
                    let row = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ResultRowView)
                    row.layoutSubtreeIfNeeded()
                    let fields = row.subviews.compactMap { $0 as? NSTextField }
                    let subtitle = try XCTUnwrap(fields.first { $0.stringValue == location })
                    XCTAssertEqual(subtitle.isHidden, !showsSubtitles, "\(name), \(mode), subtitles \(showsSubtitles)")
                    let title = try XCTUnwrap(fields.first { $0.stringValue == theme.displayedTitle(for: application.entry) })
                    XCTAssertFalse(title.isHidden)
                    if !showsSubtitles {
                        XCTAssertEqual(title.frame.midY, row.bounds.midY, accuracy: 0.5)
                    }
                    XCTAssertTrue(fields.contains { !$0.isHidden && $0.alignment == .right })
                    XCTAssertEqual(row.accessibilityLabel(), application.entry.title)
                }
                XCTAssertEqual(controller.currentPanelHeight, originalHeight)
            }
        }
    }

    func testHidingSubtitlesKeepsConfirmationVisible() throws {
        _ = NSApplication.shared
        let result = try XCTUnwrap(LauncherPreviewFixture.standard.results.first { $0.entry.kind == .action })
        for design in [LauncherDesign.liquidGlass, .minimal] {
            var preferences = LauncherAppearancePreferences.defaults(design: design)
            preferences.showsSubtitles = false
            let theme = LauncherThemeController().descriptor(for: preferences)
            let row = ResultRowView(frame: NSRect(x: 0, y: 0, width: theme.width, height: theme.rowHeight))
            row.configure(
                result: result, icon: LauncherPreviewIconProvider().image(for: result.entry),
                confirmation: true, row: 0, selected: true, theme: theme)
            row.layoutSubtreeIfNeeded()
            let confirmation = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first {
                $0.stringValue == "Press Return again to confirm"
            })
            XCTAssertFalse(confirmation.isHidden)
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
