import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherSelectionBandTests: XCTestCase {
    func testLiquidGlassSelectionBandFollowsUserMovement() async throws {
        for mode in [LauncherAppearanceMode.light, .dark] {
            let fixture = try Fixture(design: .liquidGlass, increasesContrast: false, mode: mode)
            defer { fixture.close() }
            let theme = fixture.theme
            XCTAssertFalse(theme.selectionColor.isEqual(NSColor.controlAccentColor))

            fixture.panel.showForAutomatedTests()
            fixture.search("screen")
            try await fixture.waitFor { fixture.panel.listedResultIDs.count >= 2 }
            let first = try selectedCell(in: fixture.panel)
            assertFill(theme.selectionColor, blend: theme.selectionBandInkBlend, on: first)

            try moveDown(in: fixture.panel)
            XCTAssertNil(LauncherInkBlend.applied(to: first.selectionBandView), "The old selection clears its blend")
            let moved = try selectedCell(in: fixture.panel)
            assertFill(.controlAccentColor, on: moved)
            let title = try titleField(in: moved)
            XCTAssertTrue(title.textColor?.isEqual(NSColor.alternateSelectedControlTextColor) == true)

            fixture.search("screen ")
            try await fixture.waitFor {
                fixture.panel.query == "screen " && fixture.panel.listedResultIDs.count >= 2
            }
            let again = try selectedCell(in: fixture.panel)
            assertFill(theme.selectionColor, blend: theme.selectionBandInkBlend, on: again)
            let restored = try titleField(in: again)
            XCTAssertTrue(restored.textColor?.isEqual(theme.resultTitleColor) == true)
        }
    }

    func testMinimalSelectionBandStaysAccent() async throws {
        let fixture = try Fixture(design: .minimal, increasesContrast: false)
        defer { fixture.close() }

        fixture.panel.showForAutomatedTests()
        fixture.search("screen")
        try await fixture.waitFor { fixture.panel.listedResultIDs.count >= 2 }
        assertFill(.controlAccentColor, on: try selectedCell(in: fixture.panel))

        try moveDown(in: fixture.panel)
        assertFill(.controlAccentColor, on: try selectedCell(in: fixture.panel))

        fixture.search("screen ")
        try await fixture.waitFor {
            fixture.panel.query == "screen " && fixture.panel.listedResultIDs.count >= 2
        }
        assertFill(.controlAccentColor, on: try selectedCell(in: fixture.panel))
    }

    func testIncreaseContrastKeepsTheAccentBand() async throws {
        let fixture = try Fixture(design: .liquidGlass, increasesContrast: true)
        defer { fixture.close() }
        XCTAssertTrue(fixture.theme.selectionColor.isEqual(NSColor.controlAccentColor))

        fixture.panel.showForAutomatedTests()
        fixture.search("screen")
        try await fixture.waitFor { fixture.panel.listedResultIDs.count >= 2 }
        assertFill(.controlAccentColor, on: try selectedCell(in: fixture.panel))

        try moveDown(in: fixture.panel)
        assertFill(.controlAccentColor, on: try selectedCell(in: fixture.panel))

        fixture.search("screen ")
        try await fixture.waitFor {
            fixture.panel.query == "screen " && fixture.panel.listedResultIDs.count >= 2
        }
        assertFill(.controlAccentColor, on: try selectedCell(in: fixture.panel))
    }

    private func moveDown(in panel: LauncherPanelController) throws {
        let editor = try XCTUnwrap(panel.visibilityIsolationWindow.firstResponder as? NSTextView)
        XCTAssertTrue(panel.control(
            panel.searchFieldView,
            textView: editor,
            doCommandBy: #selector(NSResponder.moveDown(_:))
        ))
    }

    private func assertFill(
        _ expected: NSColor,
        blend expectedBlend: LauncherInkBlend? = nil,
        on cell: ResultRowView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var expectedFill: CGColor?
        cell.effectiveAppearance.performAsCurrentDrawingAppearance {
            expectedFill = expected.cgColor
        }
        XCTAssertEqual(selectionFill(of: cell), expectedFill, file: file, line: line)
        XCTAssertEqual(LauncherInkBlend.applied(to: cell.selectionBandView), expectedBlend, file: file, line: line)
        XCTAssertNil(LauncherInkBlend.applied(to: cell), "Only the band blends", file: file, line: line)
    }

    private func selectionFill(of cell: ResultRowView) -> CGColor? {
        if let band = cell.selectionBandView.layer?.backgroundColor, band.alpha > 0.001 {
            return band
        }
        var ancestor: NSView? = cell.superview
        while let view = ancestor {
            if view is NSTableRowView {
                return view.layer?.backgroundColor
            }
            ancestor = view.superview
        }
        return nil
    }

    private func selectedCell(in panel: LauncherPanelController) throws -> ResultRowView {
        let root = try XCTUnwrap(panel.visibilityIsolationWindow.contentView)
        let selected = descendants(root).compactMap { $0 as? ResultRowView }.filter {
            (selectionFill(of: $0)?.alpha ?? 0) > 0.001
        }
        return try XCTUnwrap(selected.first)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    private func titleField(in cell: ResultRowView) throws -> NSTextField {
        try XCTUnwrap(cell.subviews.compactMap { $0 as? NSTextField }.first { $0.font?.pointSize == 17 })
    }

    @MainActor private final class Fixture {
        let preferences: AppPreferences
        let panel: LauncherPanelController
        let coordinator: LauncherCoordinator
        let theme: LauncherThemeDescriptor
        private let suite = "BroccoliSelectionBandTests.\(UUID().uuidString)"
        private let environment: LauncherAppearanceEnvironment

        init(
            design: LauncherDesign, increasesContrast: Bool, mode: LauncherAppearanceMode = .light
        ) throws {
            _ = NSApplication.shared
            environment = LauncherAppearanceEnvironment(
                reducesTransparency: false,
                increasesContrast: increasesContrast,
                resolvedAppearance: mode == .dark ? .dark : .light
            )
            preferences = AppPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
            var appearance = LauncherAppearancePreferences.defaults(design: design)
            appearance.mode = mode
            preferences.appearance = appearance
            let environmentProvider = { @MainActor [environment] in environment }
            panel = LauncherPanelController(
                environmentProvider: environmentProvider,
                expansionAnimationDuration: { 0 }
            )
            coordinator = LauncherCoordinator(
                panel: panel,
                preferences: preferences,
                usageStore: UsageStore(fileURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent(suite)
                    .appendingPathComponent("usage.json")),
                diagnosticsStore: DiagnosticsStore(fileURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent(suite)
                    .appendingPathComponent("diagnostics.json")),
                windowManager: WindowManager(),
                environmentProvider: environmentProvider
            )
            coordinator.setApplications([
                CachedApplication(
                    path: "/System/Applications/Utilities/Screen Sharing.app",
                    bundleIdentifier: "com.apple.ScreenSharing",
                    displayName: "Screen Sharing",
                    modifiedAt: nil
                ),
                CachedApplication(
                    path: "/System/Applications/Utilities/Screenshot.app",
                    bundleIdentifier: "com.apple.screenshot.launcher",
                    displayName: "Screenshot",
                    modifiedAt: nil
                ),
            ])
            theme = LauncherThemeController().descriptor(for: appearance, environment: environment)
        }

        func close() {
            panel.dismiss(notify: false)
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }

        func search(_ query: String) {
            panel.searchFieldView.stringValue = query
            panel.onQueryChanged?(query)
        }

        func waitFor(_ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while !condition(), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(condition())
        }
    }
}
