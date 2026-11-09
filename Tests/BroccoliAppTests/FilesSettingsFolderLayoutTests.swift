import AppKit
import SwiftUI
import XCTest
@testable import BroccoliApp

/// Render native lists in never-shown windows; do not activate or post input.
@MainActor
final class FilesSettingsFolderLayoutTests: XCTestCase {
    func testShortListsFitNativeRowsAndLongListsScroll() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let fixture = Fixture(appearance: appearance)
            defer { fixture.detach() }
            for count in [0, 1, 3, 12, 3, 1, 0] {
                fixture.model.folders = (0..<count).map {
                    FileSearchFolder(path: "/Users/example/Folder \($0)", bookmark: Data())
                }
                fixture.settle()
                let table = try XCTUnwrap(fixture.table())
                let scroll = try XCTUnwrap(table.enclosingScrollView)
                XCTAssertEqual(table.numberOfRows, count)
                if count == 0 {
                    XCTAssertEqual(scroll.frame.height, SettingsShellLayout.folderListEmptyHeight, accuracy: 1)
                } else if count <= 3 {
                    let last = table.rect(ofRow: count - 1)
                    let visibleBottom = scroll.contentView.bounds.maxY
                    XCTAssertGreaterThanOrEqual(visibleBottom + 1, last.maxY, "Do not clip the last row")
                    XCTAssertLessThanOrEqual(visibleBottom - last.maxY, 12, "Do not reserve unused rows below the folders")
                    XCTAssertLessThan(scroll.frame.height, SettingsShellLayout.folderListMaximumHeight)
                } else {
                    XCTAssertEqual(scroll.frame.height, SettingsShellLayout.folderListMaximumHeight, accuracy: 1)
                    XCTAssertGreaterThan(table.rect(ofRow: count - 1).maxY, scroll.contentView.bounds.maxY)
                    table.scrollRowToVisible(count - 1)
                    fixture.settle()
                    // Native List replaces estimated offscreen row heights after the first layout.
                    table.scrollRowToVisible(count - 1)
                    fixture.settle()
                    XCTAssertTrue(table.rows(in: scroll.contentView.bounds).contains(count - 1))
                    XCTAssertEqual(scroll.frame.height, SettingsShellLayout.folderListMaximumHeight, accuracy: 1)
                }
                XCTAssertFalse(fixture.window.isVisible)
                try fixture.captureIfRequested(name: "folders-\(count)-\(appearance.rawValue)")
            }
        }
    }

    @MainActor private final class Model: ObservableObject {
        @Published var folders: [FileSearchFolder] = []
        @Published var selection: String?
    }

    private struct Content: View {
        @ObservedObject var model: Model

        var body: some View {
            NativeSettingsCard("Search Folders") {
                VStack(spacing: 0) {
                    list
                    NativeSettingsDivider()
                    HStack(spacing: 12) {
                        Button {} label: { Image(systemName: "plus") }
                        Button {} label: { Image(systemName: "minus") }
                            .disabled(model.selection == nil)
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
                    .padding(.vertical, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color(nsColor: .windowBackgroundColor))
        }

        private var list: some View {
            NativeSettingsFittedList(items: model.folders, selection: $model.selection) { folder in
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(URL(fileURLWithPath: folder.path).lastPathComponent).lineLimit(1)
                        Text(folder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @MainActor private final class Fixture {
        let model = Model()
        let window: NSWindow
        let host: NSHostingView<Content>

        init(appearance: NSAppearance.Name) {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 604, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            host = NSHostingView(rootView: Content(model: model))
            window.contentView = host
        }

        func settle() {
            for _ in 0..<10 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
        }

        func table() -> NSTableView? {
            func find(_ view: NSView) -> NSTableView? {
                if let table = view as? NSTableView { return table }
                return view.subviews.lazy.compactMap(find).first
            }
            return find(host)
        }

        func captureIfRequested(name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["BROCCOLI_FOLDER_CAPTURES"] else { return }
            let directory = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent(name + ".png"))
        }

        func detach() { window.contentView = nil }
    }
}
