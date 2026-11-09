import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherAccentTextTests: XCTestCase {
    func testAccentTextUsesTheNativeSelectedForegroundInBothAppearances() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            appearance.performAsCurrentDrawingAppearance {
                XCTAssertEqual(
                    LauncherSemanticInk.accentText.usingColorSpace(.sRGB),
                    NSColor.alternateSelectedControlTextColor.usingColorSpace(.sRGB)
                )
            }
        }
    }

    func testAccentRowsUseNativeInkAndRestoreTheirUnselectedColors() throws {
        _ = NSApplication.shared
        let result = try XCTUnwrap(LauncherPreviewFixture.standard.results.first)
        for design in [LauncherDesign.minimal, .liquidGlass] {
            for mode in [LauncherAppearanceMode.light, .dark] {
                var preferences = LauncherAppearancePreferences.defaults(design: design)
                preferences.mode = mode
                let theme = LauncherThemeController().descriptor(
                    for: preferences, reducedTransparency: false, increasedContrast: false)
                let row = ResultRowView()
                row.selectionBandColor = { _ in .controlAccentColor }
                row.configure(
                    result: result, icon: NSImage(size: NSSize(width: 32, height: 32)), confirmation: false,
                    row: 1, selected: false, theme: theme)
                let fields = row.subviews.compactMap { $0 as? NSTextField }
                let title = try XCTUnwrap(fields.first { $0.stringValue == theme.displayedTitle(for: result.entry) })
                let shortcut = try XCTUnwrap(fields.first {
                    $0.stringValue == LauncherNumericShortcut.label(
                        forRow: 1, visibleResultCount: theme.visibleResultCount)
                })
                let originalTitle = title.textColor
                let originalShortcut = shortcut.textColor

                row.setSelected(true)
                XCTAssertEqual(title.textColor, NSColor.alternateSelectedControlTextColor)
                XCTAssertEqual(shortcut.textColor, NSColor.alternateSelectedControlTextColor)

                row.setSelected(false)
                XCTAssertEqual(title.textColor, originalTitle)
                XCTAssertEqual(shortcut.textColor, originalShortcut)
            }
        }
    }
}
