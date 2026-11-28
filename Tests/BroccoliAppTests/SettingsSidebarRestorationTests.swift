import AppKit
import SwiftUI
import XCTest
@testable import BroccoliApp

@MainActor
final class SettingsSidebarRestorationTests: XCTestCase {
    func testActualNativeSidebarRestoredWidthUsesTheSharedThicknessContract() throws {
        let shell = SettingsShellModel(initialSection: .general)
        let window = BroccoliAppTestWindows.window(
            size: NSSize(width: 980, height: 680), styleMask: [.titled])
        let host = NSHostingController(rootView: NativeSidebarFixture(shell: shell))
        window.contentViewController = host
        defer { window.contentViewController = nil }
        settleLayout(in: window)

        let root = try XCTUnwrap(window.contentView)
        let split = try XCTUnwrap(nativeSplits(in: root).first,
                                  "The SwiftUI fixture must instantiate its native split: \(viewDescription(root))")
        let diagnostics = nativeOwnershipDescription(of: split)
        XCTAssertEqual(split.arrangedSubviews.count, 2, diagnostics)
        let controller = try XCTUnwrap(split.delegate as? NSSplitViewController, diagnostics)
        let item = try XCTUnwrap(controller.splitViewItems.first { $0.behavior == .sidebar }, diagnostics)
        let sidebar = item.viewController.view

        // Simulate the old divider position independently of SwiftUI's ideal width.
        item.minimumThickness = 100
        item.maximumThickness = 400
        split.setPosition(217.5, ofDividerAt: 0)
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(sidebar.frame.width, 217.5,
                       accuracy: 1 / window.backingScaleFactor, diagnostics)

        SettingsSidebarWidthPolicy.configure(in: window)
        settleLayout(in: window)

        XCTAssertFalse(item.canCollapse, diagnostics)
        XCTAssertEqual(item.minimumThickness, SettingsShellLayout.sidebarWidth, diagnostics)
        XCTAssertEqual(item.maximumThickness, SettingsShellLayout.sidebarWidth, diagnostics)
        XCTAssertEqual(sidebar.frame.width, SettingsShellLayout.sidebarWidth,
                       accuracy: 1 / window.backingScaleFactor, diagnostics)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isKeyWindow)
    }

    private func settleLayout(in window: NSWindow) {
        for _ in 0..<12 {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func nativeSplits(in view: NSView) -> [NSSplitView] {
        let current = (view as? NSSplitView).map { [$0] } ?? []
        return current + view.subviews.flatMap(nativeSplits)
    }

    private func nativeOwnershipDescription(of split: NSSplitView) -> String {
        var responders: [String] = []
        var responder = split.nextResponder
        while let current = responder, responders.count < 12 {
            responders.append(String(reflecting: type(of: current)))
            responder = current.nextResponder
        }
        return "Split: \(String(reflecting: type(of: split))); delegate: \(String(describing: split.delegate)); responders: \(responders)"
    }

    private func viewDescription(_ view: NSView) -> String {
        "\(String(reflecting: type(of: view))) \(view.frame) [\(view.subviews.map(viewDescription).joined(separator: "; "))]"
    }

    private struct NativeSidebarFixture: View {
        let shell: SettingsShellModel
        @FocusState private var focused: Bool

        var body: some View {
            NavigationSplitView(columnVisibility: .constant(.all)) {
                SettingsNativeSearchSidebarView(shell: shell, sidebarFocus: $focused,
                                                onSelectionChanged: {})
                    .frame(width: SettingsShellLayout.sidebarWidth)
                    .navigationSplitViewColumnWidth(
                        min: SettingsShellLayout.sidebarWidth,
                        ideal: SettingsShellLayout.sidebarWidth,
                        max: SettingsShellLayout.sidebarWidth)
                    .toolbar(removing: .sidebarToggle)
            } detail: {
                Text(shell.destination.title)
            }
            .navigationSplitViewStyle(.balanced)
            .frame(width: 980, height: 680)
        }
    }

    func testPublicAndDevelopRestoredWidthsUseTheSharedThicknessContract() {
        for restoredWidth in [CGFloat(217.5), 208.5, 300] {
            let split = NSSplitViewController()
            let sidebar = NSViewController()
            sidebar.view = NSView(frame: NSRect(x: 0, y: 0, width: restoredWidth, height: 680))
            let detail = NSViewController()
            detail.view = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 680))
            let item = NSSplitViewItem(sidebarWithViewController: sidebar)
            item.minimumThickness = 100
            item.maximumThickness = 400
            split.addSplitViewItem(item)
            split.addSplitViewItem(NSSplitViewItem(viewController: detail))
            split.view.frame = NSRect(x: 0, y: 0, width: 980, height: 680)
            split.splitView.setPosition(restoredWidth, ofDividerAt: 0)

            SettingsSidebarWidthPolicy.configure(in: split)
            split.view.layoutSubtreeIfNeeded()

            XCTAssertFalse(item.canCollapse)
            XCTAssertEqual(item.minimumThickness, SettingsShellLayout.sidebarWidth)
            XCTAssertEqual(item.maximumThickness, SettingsShellLayout.sidebarWidth)
            XCTAssertEqual(sidebar.view.frame.width, SettingsShellLayout.sidebarWidth, accuracy: 0.5)
        }
    }
}
