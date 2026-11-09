import AppKit
import XCTest
@testable import BroccoliApp

/// Exercises local view geometry only: no windows, activation, or synthesized input.
@MainActor
final class LauncherInlinePreviewLayoutTests: XCTestCase {
    func testInlineSizeUsesEveryAvailablePointWithoutAStageMinimum() {
        XCTAssertEqual(
            LauncherInlinePreviewGeometry.fittedSize(NSSize(width: 640, height: 57), availableWidth: 604),
            NSSize(width: 604, height: 57.0 * 604.0 / 640.0)
        )
        let expanded = LauncherInlinePreviewGeometry.fittedSize(
            NSSize(width: 640, height: 280), availableWidth: 604)
        XCTAssertEqual(expanded.width, 604)
        XCTAssertEqual(expanded.height, 280.0 * 604.0 / 640.0, accuracy: 0.001)
        XCTAssertEqual(LauncherInlinePreviewGeometry.fittedSize(.zero, availableWidth: 604), .zero)
        XCTAssertEqual(LauncherInlinePreviewGeometry.fittedSize(NSSize(width: 640, height: 57), availableWidth: 0), .zero)
    }

    func testQueryCollapseAndExpansionPublishTightOccupiedBoundsWithoutReplacingEditor() async throws {
        let environment = LauncherPreviewEnvironment(reducesTransparency: true, increasesContrast: false)
        let renderer = LauncherPreviewRenderer(environmentProvider: { environment })
        for design in LauncherDesign.allCases {
            let configuration = renderer.interactiveConfiguration(for: .defaults(design: design))
            let host = LauncherInteractivePreviewHostView(
                configuration: configuration, interactive: true, fillsWidth: true)
            let content = try XCTUnwrap(host.content)
            let searchField = content.previewSearchField
            let fixedStage = content.frame
            let expandedHeight = host.hostedNativeSize.height
            var reported: [NSSize] = []
            host.onNativeSizeChanged = { reported.append($0) }
            await flushMainQueue()

            content.setInteractiveQuery("no fixture matches")
            await flushMainQueue()
            XCTAssertEqual(host.hostedNativeSize.height, configuration.descriptor.searchHeight, accuracy: 0.001)
            XCTAssertEqual(reported.last, host.hostedNativeSize)
            XCTAssertLessThan(host.hostedNativeSize.height, expandedHeight)
            XCTAssertEqual(content.frame, fixedStage, "The renderer stage must stay intact")
            try assertSurfaceFillsOccupiedHost(host)

            content.setInteractiveQuery("sharing")
            await flushMainQueue()
            XCTAssertEqual(content.displayedResultIDs.count, 1)
            XCTAssertGreaterThan(host.hostedNativeSize.height, configuration.descriptor.searchHeight)
            XCTAssertLessThan(host.hostedNativeSize.height, expandedHeight)
            XCTAssertEqual(reported.last, host.hostedNativeSize)
            try assertSurfaceFillsOccupiedHost(host)

            content.setInteractiveQuery("screen")
            await flushMainQueue()
            XCTAssertEqual(host.hostedNativeSize.height, expandedHeight, accuracy: 0.001)
            XCTAssertEqual(content.frame, fixedStage)
            XCTAssertTrue(content.previewSearchField === searchField)
            try assertSurfaceFillsOccupiedHost(host)

            content.setInteractiveQuery("")
            await flushMainQueue()
            let emptyHeight = design == .liquidGlass ? configuration.descriptor.searchHeight : expandedHeight
            XCTAssertEqual(host.hostedNativeSize.height, emptyHeight, accuracy: 0.001)
            try assertSurfaceFillsOccupiedHost(host)
        }
    }

    func testAppearanceUpdateRetainsFilteredQueryAndOccupiedHeight() throws {
        let environment = LauncherPreviewEnvironment(reducesTransparency: true, increasesContrast: false)
        let renderer = LauncherPreviewRenderer(environmentProvider: { environment })
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        let host = LauncherInteractivePreviewHostView(
            configuration: renderer.interactiveConfiguration(for: preferences),
            interactive: true, fillsWidth: true)
        let content = try XCTUnwrap(host.content)
        content.setInteractiveQuery("sharing")
        let occupied = host.hostedNativeSize
        let field = content.previewSearchField
        preferences.mode = .dark
        host.update(configuration: renderer.interactiveConfiguration(for: preferences), interactive: true, fillsWidth: true)
        XCTAssertTrue(host.content === content)
        XCTAssertTrue(host.content?.previewSearchField === field)
        XCTAssertEqual(host.content?.interactiveQuery, "sharing")
        XCTAssertEqual(host.hostedNativeSize, occupied)
        try assertSurfaceFillsOccupiedHost(host)
    }

    func testGlassOwnsItsEdgeAcrossDesignAndHeightChanges() throws {
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: false, increasesContrast: false)
        })
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        let host = LauncherInteractivePreviewHostView(
            configuration: renderer.interactiveConfiguration(for: preferences),
            interactive: true, fillsWidth: true)
        XCTAssertTrue(host.clipsToBounds)

        for mode in [LauncherAppearanceMode.light, .dark] {
            preferences.design = .liquidGlass
            preferences.mode = mode
            preferences.glassColour = .init(enabled: true, red: 0, green: 0, blue: 0, strength: 1)
            host.update(configuration: renderer.interactiveConfiguration(for: preferences),
                        interactive: true, fillsWidth: true)
            let content = try XCTUnwrap(host.content)
            let surface = try XCTUnwrap(content.subviews.first as? LauncherLiquidGlassSurfaceView)
            for query in ["screen", "sharing", "no fixture matches", "screen"] {
                content.setInteractiveQuery(query)
                try assertSurfaceFillsOccupiedHost(host)
                XCTAssertTrue(host.wantsLayer)
                XCTAssertFalse(host.clipsToBounds, "Native glass must retain its own antialiased edge")
                XCTAssertFalse(host.layer?.masksToBounds == true)
                XCTAssertNil(host.layer?.mask)
                XCTAssertEqual(surface.glass.cornerRadius,
                               LauncherLiquidGlassMetrics.surfaceCornerRadius(forHeight: surface.bounds.height))
                XCTAssertEqual(surface.contentHost.layer?.cornerCurve,
                               LauncherLiquidGlassMetrics.surfaceCornerCurve(forHeight: surface.bounds.height))
                XCTAssertTrue(surface.contentHost.layer?.masksToBounds == true,
                              "Result and tint content still use the production corner clip")
            }
            preferences.design = .minimal
            host.update(configuration: renderer.interactiveConfiguration(for: preferences),
                        interactive: true, fillsWidth: true)
            XCTAssertTrue(host.clipsToBounds)
        }
    }

    private func assertSurfaceFillsOccupiedHost(_ host: LauncherInteractivePreviewHostView) throws {
        host.frame = NSRect(origin: .zero, size: LauncherInlinePreviewGeometry.fittedSize(
            host.hostedNativeSize, availableWidth: 604))
        host.layoutSubtreeIfNeeded()
        let surface = try XCTUnwrap(host.hostedSurfaceFrame)
        XCTAssertEqual(surface.minX, host.bounds.minX, accuracy: 0.001)
        XCTAssertEqual(surface.minY, host.bounds.minY, accuracy: 0.001)
        XCTAssertEqual(surface.width, host.bounds.width, accuracy: 0.001)
        XCTAssertEqual(surface.height, host.bounds.height, accuracy: 0.001)
    }

    private func flushMainQueue() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
