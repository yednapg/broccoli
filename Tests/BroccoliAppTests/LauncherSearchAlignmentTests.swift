import AppKit
import XCTest
@testable import BroccoliApp

/// Hidden windows only: these checks never order a window or take desktop focus.
@MainActor
final class LauncherSearchAlignmentTests: XCTestCase {
    func testEmptyFieldNeverDrawsPlaceholderOverAnInlineStatus() throws {
        for metrics in [LauncherSearchMetrics.figmaLiquidGlass, .figmaMinimal] {
            for width: CGFloat in [320, 600] {
                for title in ["Clipboard history is empty", "Clipboard History unavailable", "No clipboard matches"] {
                    let field = LauncherNativeSearchField(frame: NSRect(x: 0, y: 0, width: width, height: 45))
                    LauncherNativeSearchFieldStyle.apply(to: field, metrics: metrics, iconColor: .labelColor)
                    field.setScope("Clipboard")
                    field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
                        "Filter history", metrics: metrics, color: .secondaryLabelColor))
                    field.setInkBlend(field: nil, accessories: nil, accessoryCeiling: .gray)
                    let placeholder = try XCTUnwrap(field.subviews.compactMap { $0 as? NSTextView }.first)

                    field.setInlineSuggestion("— \(title)", color: .secondaryLabelColor)
                    field.layoutSubtreeIfNeeded()
                    XCTAssertNotNil(field.inlineSuggestionFrame)
                    XCTAssertTrue(placeholder.isHidden, title)
                    XCTAssertNil(field.accessoryInkCeilingPlaceholder, title)

                    field.setInlineSuggestion(nil, color: .secondaryLabelColor)
                    field.layoutSubtreeIfNeeded()
                    XCTAssertFalse(placeholder.isHidden)
                    XCTAssertEqual(field.accessoryInkCeilingPlaceholder?.string, "Filter history")
                }
            }
        }
    }

    func testEditorAndPlaceholderKeepOneOriginAcrossEditingAndRelayout() throws {
        _ = NSApplication.shared
        let previousKeyWindow = NSApp?.keyWindow
        for metrics in [LauncherSearchMetrics.figmaLiquidGlass, .figmaMinimal] {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                for scope in [nil, "Files", "Clipboard"] as [String?] {
                    let window = BroccoliAppTestWindows.window(size: NSSize(width: 600, height: 45))
                    defer { window.contentView = nil }
                    window.appearance = NSAppearance(named: appearance)
                    let field = LauncherNativeSearchField(frame: try XCTUnwrap(window.contentView).bounds)
                    LauncherNativeSearchFieldStyle.apply(to: field, metrics: metrics, iconColor: .labelColor)
                    field.setScope(scope)
                    field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
                        "Search Broccoli", metrics: metrics, color: .secondaryLabelColor))
                    window.contentView?.addSubview(field)
                    XCTAssertTrue(window.makeFirstResponder(field))
                    let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)

                    for query in ["", "Search Broccoli", String(repeating: "long query ", count: 30), "", "S", ""] {
                        field.setFrameSize(NSSize(width: query.count > 100 ? 320 : 600, height: 45))
                        editor.string = query
                        editor.setSelectedRange(NSRange(location: 0, length: 0))
                        field.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
                        // Native layout can restore the shared editor's default padding after
                        // the edit callback, including when results collapse on backspace.
                        editor.textContainer?.lineFragmentPadding = 5
                        editor.textContainerInset = .zero
                        field.needsLayout = true
                        field.layoutSubtreeIfNeeded()
                        let origin = field.convert(editor.textContainerOrigin, from: editor)
                        let padding = try XCTUnwrap(editor.textContainer).lineFragmentPadding
                        XCTAssertEqual(origin.x + padding, field.searchTextBounds.minX, accuracy: 0.5,
                                       "\(appearance) \(scope ?? "main") query length \(query.count)")
                        XCTAssertEqual(origin.y, field.searchTextBounds.minY, accuracy: 0.5)
                        XCTAssertEqual(padding, 0)
                        var actualRange = NSRange(location: NSNotFound, length: 0)
                        let caret = field.convert(window.convertFromScreen(editor.firstRect(
                            forCharacterRange: NSRange(location: 0, length: 0), actualRange: &actualRange)), from: nil)
                        XCTAssertEqual(caret.minX, field.searchTextBounds.minX, accuracy: 0.5)
                        XCTAssertGreaterThan(caret.height, 0)
                        XCTAssertFalse(window.isVisible)
                    }
                }
            }
        }
        XCTAssertTrue(NSApp.keyWindow === previousKeyWindow)
    }

    func testPlaceholderAndLiveQueryShareGlyphPositionAndBaseline() throws {
        _ = NSApplication.shared
        for metrics in [LauncherSearchMetrics.figmaLiquidGlass, .figmaMinimal] {
            for scope in [nil, "Files", "Clipboard"] as [String?] {
                let window = BroccoliAppTestWindows.window(size: NSSize(width: 600, height: 45))
                defer { window.contentView = nil }
                let field = LauncherNativeSearchField(frame: try XCTUnwrap(window.contentView).bounds)
                LauncherNativeSearchFieldStyle.apply(to: field, metrics: metrics, iconColor: .labelColor)
                field.setScope(scope)
                field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
                    "Search Broccoli", metrics: metrics, color: .secondaryLabelColor))
                window.contentView?.addSubview(field)
                field.layoutSubtreeIfNeeded()
                let placeholder = try XCTUnwrap(field.subviews.compactMap { $0 as? NSTextView }.first)

                func firstGlyphBaseline(_ text: NSTextView) throws -> NSPoint {
                    let layout = try XCTUnwrap(text.layoutManager)
                    layout.ensureLayout(for: try XCTUnwrap(text.textContainer))
                    let line = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
                    let glyph = layout.location(forGlyphAt: 0)
                    return field.convert(NSPoint(
                        x: text.textContainerOrigin.x + line.minX + glyph.x,
                        y: text.textContainerOrigin.y + line.minY + glyph.y), from: text)
                }
                let placeholderOrigin = try firstGlyphBaseline(placeholder)
                XCTAssertTrue(window.makeFirstResponder(field))
                let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
                for query in ["Search Broccoli", "", "Search Broccoli"] {
                    editor.string = query
                    field.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
                    field.layoutSubtreeIfNeeded()
                    guard !query.isEmpty else { continue }
                    let typedOrigin = try firstGlyphBaseline(editor)
                    XCTAssertEqual(typedOrigin.x, placeholderOrigin.x, accuracy: 0.5)
                    XCTAssertEqual(typedOrigin.y, placeholderOrigin.y, accuracy: 0.5)
                }
                XCTAssertFalse(window.isVisible)
            }
        }
    }
}
