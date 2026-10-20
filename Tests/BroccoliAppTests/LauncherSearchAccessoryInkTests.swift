import AppKit
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherSearchAccessoryInkTests: XCTestCase {
    /// The magnifier and clear button moved out of the button cells into their own layer so
    /// they can blend without the typed query. That layer must draw exactly what the cells
    /// drew, in both designs and appearances.
    func testAccessoryLayerDrawsExactlyWhatTheButtonCellsDrew() throws {
        _ = NSApplication.shared
        for design in LauncherDesign.allCases {
            for dark in [false, true] {
                var preferences = LauncherAppearancePreferences.defaults(design: design)
                preferences.mode = dark ? .dark : .light
                let theme = LauncherThemeController().descriptor(for: preferences)
                let size = NSSize(
                    width: theme.width - theme.searchLeadingInset - theme.searchHorizontalInset,
                    height: theme.searchHeight - theme.searchControlVerticalInset * 2)
                let window = BroccoliAppTestWindows.window(size: size)
                window.appearance = theme.drawingAppearance
                let field = LauncherNativeSearchField(frame: NSRect(origin: .zero, size: size))
                LauncherNativeSearchFieldStyle.apply(to: field, metrics: theme.searchMetrics,
                    iconColor: theme.searchIconColor, placeholderColor: theme.searchPlaceholderColor)
                field.textColor = .clear
                window.contentView = field
                for query in ["", "screen"] {
                    field.stringValue = query
                    field.noteQueryChanged()
                    field.layoutSubtreeIfNeeded()
                    let overlay = try render(field)
                    let cell = try XCTUnwrap(field.cell as? NSSearchFieldCell)
                    cell.searchButtonCell?.isTransparent = false
                    cell.cancelButtonCell?.isTransparent = false
                    field.accessoryInkLayerView.isHidden = true
                    let native = try render(field)
                    field.installAccessoryImages()
                    field.accessoryInkLayerView.isHidden = false
                    var differing = 0, inked = 0
                    for y in 0..<native.pixelsHigh {
                        for x in 0..<native.pixelsWide {
                            let a = native.colorAt(x: x, y: y)!, b = overlay.colorAt(x: x, y: y)!
                            if a.alphaComponent > 0.01 { inked += 1 }
                            if abs(a.alphaComponent - b.alphaComponent) > 0.004
                                || abs(a.redComponent - b.redComponent) > 0.004 { differing += 1 }
                        }
                    }
                    XCTAssertGreaterThan(inked, 0)
                    XCTAssertEqual(differing, 0, "\(design) dark=\(dark) query=\(query)")
                }
                window.orderOut(nil)
            }
        }
    }

    private func render(_ view: NSView) throws -> NSBitmapImageRep {
        view.needsDisplay = true
        for sub in view.subviews { sub.needsDisplay = true }
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
}
