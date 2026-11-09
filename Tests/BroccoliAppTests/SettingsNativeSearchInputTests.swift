import AppKit
import SwiftUI
import XCTest
@testable import BroccoliApp

@MainActor
final class SettingsNativeSearchInputTests: XCTestCase {
    func testNativeFieldEditorReturnAndKeypadEnterOpenTheVisibleSelection() throws {
        for code: UInt16 in [36, 76] {
            let shell = SettingsShellModel(initialSection: .files)
            let window = BroccoliAppTestWindows.window(size: NSSize(width: 980, height: 680), styleMask: [.titled])
            let host = NSHostingView(rootView: NativeSearchFixture(shell: shell))
            window.contentView = host
            defer { window.contentView = nil }
            for _ in 0..<12 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            let field = try XCTUnwrap(SettingsNativeSearchFieldAppearance.searchField(in: try XCTUnwrap(host.superview)))
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            editor.insertText("ignored applications", replacementRange: editor.selectedRange())
            XCTAssertEqual(shell.searchQuery, "ignored applications")
            XCTAssertTrue(field.delegate is SettingsNativeSearchFieldConfigurationView, "\(String(describing: field.delegate))")
            // Use the actual editing command path, rather than invoking the bridge delegate.
            NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: String(UnicodeScalar(NSDownArrowFunctionKey)!),
                charactersIgnoringModifiers: String(UnicodeScalar(NSDownArrowFunctionKey)!), isARepeat: false, keyCode: 125)))
            let selected = try XCTUnwrap(shell.searchResults.first { $0.id == shell.selectedSearchResultID })
            NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: code == 76 ? "\u{3}" : "\r", charactersIgnoringModifiers: code == 76 ? "\u{3}" : "\r",
                isARepeat: false, keyCode: code)))
            XCTAssertEqual(shell.destination, selected.destination)
            XCTAssertEqual(shell.revealedSetting, selected.anchor)
            XCTAssertEqual(shell.selectedSearchResultID, selected.id)
            XCTAssertFalse(window.isVisible)
        }
    }

    func testFindsTheActualSwiftUISidebarFieldInTheWindowFrame() throws {
        let shell = SettingsShellModel(initialSection: .files)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: NativeSearchFixture(shell: shell))
        window.contentView = host
        defer { window.contentView = nil }
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let root = try XCTUnwrap(window.contentView?.superview)
        let field = try XCTUnwrap(SettingsNativeSearchFieldAppearance.searchField(in: root))
        XCTAssertTrue(field.delegate is SettingsNativeSearchFieldConfigurationView)
        XCTAssertTrue(field.target is SettingsNativeSearchFieldConfigurationView)
        XCTAssertFalse(window.isVisible)
    }

    private struct NativeSearchFixture: View {
        let shell: SettingsShellModel
        @FocusState private var focused: Bool
        var body: some View {
            NavigationSplitView {
                SettingsNativeSearchSidebarView(shell: shell, sidebarFocus: $focused, onSelectionChanged: {})
                    .navigationSplitViewColumnWidth(209)
            } detail: { Text(shell.destination.title) }
                .frame(width: 980, height: 680)
        }
    }

    func testNativeEditingReturnAndClearReachTheSameModel() throws {
        let shell = SettingsShellModel(initialSection: .files)
        let bridge = SettingsNativeSearchFieldConfigurationView()
        bridge.shell = shell
        let field = NSSearchField()
        bridge.bind(field)
        field.stringValue = "home currency"
        bridge.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(shell.destination, .section(.files))
        XCTAssertEqual(shell.searchQuery, "home currency")
        XCTAssertTrue(bridge.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(shell.destination, .section(.calculator))
        XCTAssertEqual(shell.revealedSetting, "Home Currency")
        field.stringValue = ""
        bridge.searchFieldAction(field)
        XCTAssertFalse(shell.isSearching)
        XCTAssertEqual(shell.sidebarSelection, .calculator)
        XCTAssertTrue(field.delegate === bridge)
        XCTAssertTrue(field.target === bridge)
        XCTAssertNil(field.window)
    }

    func testNativeArrowsAndEscapeDoNotEditTheQueryOrTakeFocus() throws {
        let shell = SettingsShellModel(initialSection: .files)
        let bridge = SettingsNativeSearchFieldConfigurationView()
        bridge.shell = shell
        let field = NSSearchField()
        bridge.bind(field)
        field.stringValue = "ignored applications"
        bridge.searchFieldAction(field)
        let initial = shell.selectedSearchResultID
        XCTAssertTrue(bridge.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertNotEqual(shell.selectedSearchResultID, initial)
        XCTAssertEqual(shell.destination, .section(.files))
        XCTAssertTrue(bridge.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(field.stringValue, "")
        XCTAssertFalse(shell.isSearching)
        XCTAssertNil(field.window)
    }
}
