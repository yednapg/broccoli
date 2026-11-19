import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherSubtitlePreferenceTests: XCTestCase {
    func testSubtitleMenuSummarizesItsSelectionInMenuOrder() {
        XCTAssertEqual(LauncherSubtitleKind.selectionSummary(for: []), "None")
        XCTAssertEqual(LauncherSubtitleKind.selectionSummary(for: [.settings]), "System Settings")
        XCTAssertEqual(LauncherSubtitleKind.selectionSummary(for: [.folders, .files]), "Files, Folders")
        XCTAssertEqual(LauncherSubtitleKind.selectionSummary(for: [.apps, .files, .folders, .clipboard]), "4 selected")
        XCTAssertEqual(LauncherSubtitleKind.selectionSummary(for: Set(LauncherSubtitleKind.allCases)), "All")
    }

    func testSubtitleDefaultsAndFileFolderOverridesUseTheSameRowsInBothDesigns() throws {
        let application = try XCTUnwrap(LauncherPreviewFixture.standard.results.first?.entry)
        let file = SearchEntry(id: "file", kind: .file, title: "File", subtitle: "/parent",
                               target: .file(path: "/parent/file", isDirectory: false))
        let folder = SearchEntry(id: "folder", kind: .file, title: "Folder", subtitle: "/parent",
                                 target: .file(path: "/parent/folder", isDirectory: true))
        let recovery = try XCTUnwrap(FileSearchPresentation.recoveryResults(for: [], needsFolders: true).first?.entry)
        for design in LauncherDesign.allCases {
            var preferences = LauncherAppearancePreferences.defaults(design: design)
            for (choices, entries) in [
                (preferences.subtitleKinds, [(application, false), (file, true), (folder, true), (recovery, true)]),
                ([.apps, .folders], [(application, true), (file, false), (folder, true), (recovery, true)])
            ] {
                preferences.subtitleKinds = choices
                let theme = LauncherThemeController().descriptor(for: preferences)
                for (entry, visible) in entries {
                    let host = NSView(frame: .init(x: 0, y: 0, width: theme.width, height: theme.rowHeight))
                    let row = ResultRowView()
                    row.translatesAutoresizingMaskIntoConstraints = false
                    host.addSubview(row)
                    NSLayoutConstraint.activate([
                        row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                        row.topAnchor.constraint(equalTo: host.topAnchor),
                        row.widthAnchor.constraint(equalToConstant: theme.width),
                        row.heightAnchor.constraint(equalToConstant: theme.rowHeight),
                    ])
                    row.configure(result: .init(entry: entry, score: 1), icon: NSImage(size: NSSize(width: 32, height: 32)), confirmation: false,
                                  row: 0, selected: true, theme: theme)
                    host.layoutSubtreeIfNeeded()
                    let fields = row.subviews.compactMap { $0 as? NSTextField }
                    let detail = LauncherApplicationLocation.line(for: entry) ?? entry.subtitle
                    let subtitle = try XCTUnwrap(fields.dropFirst().first)
                    XCTAssertEqual(subtitle.isHidden, !visible, entry.id)
                    XCTAssertEqual(subtitle.stringValue, visible ? detail : "", entry.id)
                    if !visible {
                        let title = try XCTUnwrap(fields.first { $0.stringValue == theme.displayedTitle(for: entry) })
                        XCTAssertEqual(title.alignmentRect(forFrame: title.frame).midY,
                                       row.bounds.midY, accuracy: 2)
                    }
                }
            }
        }
    }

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
                preferences.subtitleKinds = showsSubtitles ? [.apps] : []
                controller.applyAppearance(preferences)
                let theme = LauncherThemeController().descriptor(for: preferences)
                preview.updateAppearance(theme)
                let live = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)

                for (name, root) in [("live", live), ("preview", preview)] {
                    root.layoutSubtreeIfNeeded()
                    let table = try XCTUnwrap(descendants(root).compactMap { $0 as? NSTableView }.first)
                    let row = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ResultRowView)
                    row.layoutSubtreeIfNeeded()
                    let fields = row.subviews.compactMap { $0 as? NSTextField }
                    let subtitle = try XCTUnwrap(fields.dropFirst().first)
                    XCTAssertEqual(subtitle.isHidden, !showsSubtitles, "\(name), \(mode), subtitles \(showsSubtitles)")
                    XCTAssertEqual(subtitle.stringValue, showsSubtitles ? location : "")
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
            preferences.subtitleKinds = []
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
