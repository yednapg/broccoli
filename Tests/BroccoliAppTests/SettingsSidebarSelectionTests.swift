import AppKit
import SwiftUI
import XCTest
@testable import BroccoliApp

/// Offscreen windows only: never orders a window, activates an app, or posts input.
@MainActor
final class SettingsSidebarSelectionTests: XCTestCase {
    func testInitialAndRestoredSelectionsUseNativeAccentEmphasis() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for section in [PreferencesSection.general, .clipboard, .about] {
                let fixture = SidebarFixture(section: section, appearance: appearance)
                defer { fixture.detach() }
                try fixture.settleAndDraw()
                let row = try fixture.selectedRow()
                XCTAssertTrue(row.isSelected)
                XCTAssertTrue(row.isEmphasized, "The first selected row must use the native accent highlight")
                XCTAssertEqual(fixture.table()?.effectiveStyle, .sourceList)
                XCTAssertEqual(fixture.shell.selection, section)
                XCTAssertFalse(fixture.window.isVisible)
                try fixture.captureIfRequested(name: "initial-\(section.rawValue)-\(appearance.rawValue)")
            }
        }
    }

    func testWindowActivityUpdatesEmphasisWithoutChangingSelectionOrFocus() throws {
        let fixture = SidebarFixture(section: .general, appearance: .aqua, isKey: false)
        defer { fixture.detach() }
        try fixture.settleAndDraw()
        XCTAssertFalse(try fixture.selectedRow().isEmphasized)
        let responder = fixture.window.firstResponder

        fixture.window.simulatedKey = true
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: fixture.window)
        try fixture.settleAndDraw()
        XCTAssertTrue(try fixture.selectedRow().isEmphasized)
        XCTAssertTrue(fixture.window.firstResponder === responder, "Highlighting must not claim keyboard focus")

        fixture.window.simulatedKey = false
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: fixture.window)
        try fixture.settleAndDraw()
        XCTAssertFalse(try fixture.selectedRow().isEmphasized)
        XCTAssertEqual(fixture.shell.selection, .general)
        XCTAssertTrue(fixture.window.firstResponder === responder)
        XCTAssertFalse(fixture.window.isVisible)
    }

    func testNavigationAndSearchKeepOneNativeSelection() throws {
        let fixture = SidebarFixture(section: .general, appearance: .aqua)
        defer { fixture.detach() }
        try fixture.settleAndDraw()
        fixture.shell.selectSection(.privacy)
        try fixture.settleAndDraw()
        XCTAssertTrue(try fixture.selectedRow().isEmphasized)
        XCTAssertEqual(fixture.table()?.selectedRowIndexes.count, 1)

        fixture.shell.searchQuery = "clipboard"
        try fixture.settleAndDraw()
        XCTAssertEqual(fixture.table()?.selectedRowIndexes.count, 1)
        XCTAssertEqual(fixture.shell.destination, .section(.privacy))
        fixture.shell.dismissSearch()
        try fixture.settleAndDraw()
        XCTAssertTrue(try fixture.selectedRow().isEmphasized)
        XCTAssertEqual(fixture.shell.selection, .privacy)
    }

    func testSearchUsesNativeSidebarRowsAndLeavesCurrentPaneVisible() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let fixture = SidebarFixture(section: .files, appearance: appearance)
            defer { fixture.detach() }
            try fixture.settleAndDraw()
            let originalTable = try XCTUnwrap(fixture.table())
            for query in ["h", "home currency", "clipboard history", "no-such-setting-789xyz", ""] {
                fixture.shell.searchQuery = query
                try fixture.settleAndDraw()
                let table = try XCTUnwrap(fixture.table())
                XCTAssertTrue(table === originalTable, "Native search must keep the same sidebar owner")
                XCTAssertEqual(table.effectiveStyle, .sourceList)
                XCTAssertEqual(table.numberOfRows, fixture.shell.isSearching
                    ? max(1, fixture.shell.searchResults.count) : PreferencesSection.allCases.count)
                XCTAssertEqual(fixture.shell.destination, .section(.files))
                XCTAssertFalse(fixture.window.isVisible)
                try fixture.captureSearchIfRequested(name: "search-\(query)-\(appearance.rawValue)")
            }
        }
    }

    func testSearchIconsAlignWithRenderedTextInk() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let fixture = SidebarFixture(section: .files, appearance: appearance)
            defer { fixture.detach() }
            for query in ["clipboard history", "glass color", "home currency", "global shortcut", "web search", "search scope", "reset shortcuts", "power actions", "automation", "version"] {
                fixture.shell.searchQuery = query
                fixture.shell.selectedSearchResultID = nil
                try fixture.settleAndDraw()
                let table = try XCTUnwrap(fixture.table())
                for index in 0..<table.numberOfRows {
                    let row = try XCTUnwrap(table.rowView(atRow: index, makeIfNecessary: true))
                    func icon(in view: NSView) -> SettingsSidebarSymbolView? {
                        if let image = view as? SettingsSidebarSymbolView { return image }
                        return view.subviews.lazy.compactMap { icon(in: $0) }.first
                    }
                    let symbol = try XCTUnwrap(icon(in: row))
                    let rect = row.convert(symbol.bounds, from: symbol)
                    let bitmap = try XCTUnwrap(row.bitmapImageRepForCachingDisplay(in: row.bounds))
                    row.cacheDisplay(in: row.bounds, to: bitmap)
                    let scale = CGFloat(bitmap.pixelsWide) / row.bounds.width
                    var iconY: [Int] = [], textY: [Int] = []
                    for y in 0..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.1 else { continue }
                            let r = color.redComponent, g = color.greenComponent, b = color.blueComponent
                            if CGFloat(x) >= rect.minX * scale, CGFloat(x) <= rect.maxX * scale { iconY.append(y) }
                            if CGFloat(x) > (rect.maxX + 3) * scale,
                               max(r, g, b) - min(r, g, b) < 0.08,
                               appearance == .aqua ? max(r, g, b) < 0.8 : min(r, g, b) > 0.35 { textY.append(y) }
                        }
                    }
                    let iconCenter = CGFloat(try XCTUnwrap(iconY.min()) + XCTUnwrap(iconY.max())) / (2 * scale)
                    let textCenter = CGFloat(try XCTUnwrap(textY.min()) + XCTUnwrap(textY.max())) / (2 * scale)
                    XCTAssertEqual(iconCenter, textCenter, accuracy: 0.5, "\(query) \(appearance.rawValue) row \(index)")
                }
            }
            XCTAssertFalse(fixture.window.isVisible)
        }
    }

    @MainActor
    private final class SidebarFixture {
        let shell: SettingsShellModel
        let window: SidebarTestWindow
        let host: NSHostingView<SidebarContent>

        init(section: PreferencesSection, appearance: NSAppearance.Name, isKey: Bool = true) {
            shell = SettingsShellModel(initialSection: section)
            window = SidebarTestWindow(contentRect: NSRect(x: 0, y: 0, width: 218, height: 680),
                                       styleMask: [.titled], backing: .buffered, defer: true)
            window.simulatedKey = isKey
            window.isReleasedWhenClosed = false
            host = NSHostingView(rootView: SidebarContent(shell: shell))
            host.appearance = NSAppearance(named: appearance)
            host.frame = NSRect(x: 0, y: 0, width: 218, height: 680)
            window.contentView = host
        }

        func detach() { window.contentView = nil }

        func table() -> NSTableView? {
            func find(in view: NSView) -> NSTableView? {
                if let table = view as? NSTableView { return table }
                return view.subviews.lazy.compactMap { find(in: $0) }.first
            }
            return find(in: host)
        }

        func selectedRow() throws -> NSTableRowView {
            let table = try XCTUnwrap(table())
            XCTAssertGreaterThanOrEqual(table.selectedRow, 0)
            return try XCTUnwrap(table.rowView(atRow: table.selectedRow, makeIfNecessary: true))
        }

        func settleAndDraw() throws {
            for _ in 0..<4 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
        }

        func captureSearchIfRequested(name: String) throws {
            guard let directory = ProcessInfo.processInfo.environment["BROCCOLI_SIDEBAR_CAPTURES"] else { return }
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: url.appendingPathComponent(name + ".png"))
        }

        func captureIfRequested(name: String) throws {
            guard let directory = ProcessInfo.processInfo.environment["BROCCOLI_SIDEBAR_CAPTURES"] else { return }
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let row = try selectedRow()
            row.needsDisplay = true
            let bitmap = try XCTUnwrap(row.bitmapImageRepForCachingDisplay(in: row.bounds))
            row.cacheDisplay(in: row.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: url.appendingPathComponent(name + ".png"))
        }
    }

    private struct SidebarContent: View {
        let shell: SettingsShellModel
        @FocusState private var focused: Bool
        var body: some View {
            SettingsNativeSearchSidebarView(shell: shell, sidebarFocus: $focused,
                                            onSelectionChanged: { focused = true })
                .defaultFocus($focused, true)
                .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private final class SidebarTestWindow: NSWindow {
        var simulatedKey = true
        override var isKeyWindow: Bool { simulatedKey }
        override var isMainWindow: Bool { simulatedKey }
    }
}
