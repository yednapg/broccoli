import AppKit
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherPreviewRendererTests: XCTestCase {
    func testCompactAndExpandedPreviewsShareTheLaunchersGlassAndInk() throws {
        _ = NSApplication.shared
        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = mode
            let theme = LauncherThemeController().descriptor(for: preferences)
            for count in [0, 1, 3] {
                let preview = LauncherPreviewContentView(descriptor: theme,
                    fixture: .init(query: count == 0 ? "" : "screen",
                                   results: Array(LauncherPreviewFixture.standard.results.prefix(count))),
                    iconProvider: quietIconProvider(), interactive: true)
                preview.prepareForCapture()
                let surface = try XCTUnwrap(preview.subviews.first as? LauncherLiquidGlassSurfaceView)
                surface.assertNativeGlass(dark: mode == .dark, "\(mode) \(count)")
                XCTAssertEqual(surface.frame.width, preview.frame.width)
                XCTAssertEqual(surface.frame.height, theme.panelHeight(resultCount: count, showsCategoryRow: count > 0))
                XCTAssertEqual(preview.frame.height, theme.panelHeight(resultCount: 3, showsCategoryRow: true))
                for glass in [surface.glass] {
                    XCTAssertEqual(glass.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]),
                                   mode == .dark ? .darkAqua : .aqua)
                }
                // The preview composites ink exactly as the launcher does.
                let field = try XCTUnwrap(preview.previewSearchField as? LauncherNativeSearchField)
                XCTAssertEqual(LauncherInkBlend.applied(to: field), mode == .dark ? .plusLighter : .plusDarker)
                XCTAssertNil(field.placeholderInkBlend)
                XCTAssertNil(field.accessoryInkBlend)
                let ceiling = field.accessoryInkCeilingView
                XCTAssertEqual(ceiling.isHidden, mode != .dark)
                XCTAssertTrue(ceiling.superview === field.superview)
                XCTAssertEqual(ceiling.layer?.compositingFilter as? String, "darkenBlendMode")
                if mode == .dark {
                    XCTAssertEqual(ceiling.frame, field.frame)
                    XCTAssertEqual(field.accessoryInkCeilingPlaceholder != nil, count == 0)
                    // The selected result's icon replaces the clear button once it arrives.
                    XCTAssertEqual(field.accessoryInkCeilingShowsCancelButton, count != 0 && field.resultIcon == nil)
                }
            }
        }
    }

    /// The preview's fixture query replaces the placeholder and shows the clear button, as
    /// typing does in the launcher, in every design and appearance.
    func testPreviewQueryHidesThePlaceholderAndShowsTheClearButton() throws {
        _ = NSApplication.shared
        for design in LauncherDesign.allCases {
            for mode in [LauncherAppearanceMode.light, .dark] {
                for interactive in [false, true] {
                    var preferences = LauncherAppearancePreferences.defaults(design: design)
                    preferences.mode = mode
                    let theme = LauncherThemeController().descriptor(for: preferences)
                    let label = "\(design.title) \(mode) interactive \(interactive)"
                    for query in ["screen", ""] {
                        let preview = LauncherPreviewContentView(descriptor: theme,
                            fixture: .init(query: query, results: []),
                            iconProvider: quietIconProvider(), interactive: interactive)
                        preview.prepareForCapture()
                        let field = try XCTUnwrap(preview.previewSearchField as? LauncherNativeSearchField)
                        XCTAssertEqual(field.stringValue, query, label)
                        let placeholder = try XCTUnwrap(field.subviews.compactMap { $0 as? NSTextView }.first, label)
                        XCTAssertEqual(placeholder.isHidden, !query.isEmpty || design == .minimal, label)
                        XCTAssertEqual(field.centeredPlaceholderAttributedString?.string ?? "",
                                       design == .minimal ? "" : "Search Broccoli", label)
                        preview.updateAppearance(theme)
                        XCTAssertEqual(field.centeredPlaceholderAttributedString?.string ?? "",
                                       design == .minimal ? "" : "Search Broccoli", "After refresh: \(label)")
                        let layer = field.accessoryInkLayerView
                        let rep = try XCTUnwrap(layer.bitmapImageRepForCachingDisplay(in: layer.bounds))
                        layer.cacheDisplay(in: layer.bounds, to: rep)
                        let scale = CGFloat(rep.pixelsWide) / max(1, layer.bounds.width)
                        let clear = field.cancelButtonBounds
                        var ink = 0
                        for y in Int(clear.minY * scale)..<Int(clear.maxY * scale) {
                            for x in Int(clear.minX * scale)..<Int(clear.maxX * scale)
                            where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 { ink += 1 }
                        }
                        XCTAssertEqual(ink > 0, !query.isEmpty, "Clear button \(label) query '\(query)'")
                    }
                }
            }
        }
    }

    func testStatusOnlyPreviewAndLauncherStayCompact() throws {
        _ = NSApplication.shared
        let results = LauncherMainSearchResultComposer.compose(
            catalogResults: [], calculatorEvaluation: .incomplete, hasVisibleQuery: true,
            noMatch: .inlineStatus, limit: 7)
        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = mode
            let theme = LauncherThemeController().descriptor(for: preferences)
            let preview = LauncherPreviewContentView(descriptor: theme,
                fixture: .init(query: "unmatched", results: results),
                iconProvider: quietIconProvider(), interactive: true)
            preview.prepareForCapture()
            let normal = LauncherPreviewContentView(descriptor: theme,
                fixture: .init(query: "screen", results: Array(LauncherPreviewFixture.standard.results.prefix(1))),
                iconProvider: quietIconProvider(), interactive: true)
            normal.prepareForCapture()
            // Neither surface opens an unselectable status-only result area.
            XCTAssertEqual(preview.frame.width, normal.frame.width)
            XCTAssertEqual(preview.subviews.first?.frame.height, theme.searchHeight)
            XCTAssertEqual(preview.frame.height, theme.panelHeight(resultCount: 3, showsCategoryRow: true))
            XCTAssertTrue(preview.displayedResultIDs.isEmpty)
            XCTAssertTrue(preview.displayedCategoryChips.isEmpty)
            XCTAssertEqual(preview.tableDocumentFrame.height, 0)
            let controller = LauncherPanelController()
            controller.applyAppearance(preferences)
            controller.setMode(.main, initialQuery: "1+")
            controller.apply(results)
            XCTAssertEqual(controller.currentPanelHeight, theme.searchHeight)
            XCTAssertFalse(controller.isResultViewportVisible)
        }
    }

    func testInteractiveGlassHeightMatchesLiveGeometryWithoutMovingItsStageOrEditor() throws {
        _ = NSApplication.shared
        let fixture = LauncherPreviewFixture.standard
        for initialMode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = initialMode
            let theme = LauncherThemeController().descriptor(for: preferences)
            let preview = LauncherPreviewContentView(
                descriptor: theme, fixture: fixture, iconProvider: quietIconProvider(), interactive: true)
            let stageSize = preview.frame.size
            let window = BroccoliAppTestWindows.window(size: stageSize, styleMask: [.titled])
            window.contentView = preview
            defer { window.orderOut(nil) }
            preview.prepareForCapture()
            let surface = try XCTUnwrap(preview.subviews.first as? LauncherLiquidGlassSurfaceView)
            let glass = surface.glass
            let content = surface.contentHost.subviews.first
            let field = preview.previewSearchField
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            let fieldFrame = field.convert(field.bounds, to: preview)
            let live = LauncherPanelController(expansionAnimationDuration: { 0 })
            live.applyAppearance(preferences)
            let liveRoot = try XCTUnwrap(live.visibilityIsolationWindow.contentView)

            for query in ["screen", "zzzz", "", "screen", "sharing", "screen"] {
                preview.setInteractiveQuery(query)
                preview.prepareForCapture()
                let matches = query.isEmpty ? [] : LauncherPreviewInteraction.results(matching: query, in: fixture)
                let chips = LauncherCategoryChips(
                    categories: LauncherResultCategory.categories(in: matches), active: nil)
                live.setMode(.main, initialQuery: query)
                live.apply(matches, categoryChips: chips)
                liveRoot.layoutSubtreeIfNeeded()
                let liveSurface = try XCTUnwrap(liveRoot.subviews.first as? LauncherLiquidGlassSurfaceView)
                XCTAssertEqual(surface.frame.size, liveSurface.frame.size, query)
                XCTAssertEqual(surface.frame.maxY, preview.bounds.maxY, query)
                XCTAssertEqual(preview.frame.size, stageSize, "The Settings stage keeps its scale")
                XCTAssertEqual(field.convert(field.bounds, to: preview), fieldFrame, "The query stays on the same line")
                XCTAssertTrue(surface.glass === glass)
                XCTAssertTrue(surface.contentHost.subviews.first === content)
                XCTAssertTrue(field.currentEditor() === editor)
                XCTAssertTrue(window.firstResponder === editor)
                XCTAssertEqual(preview.displayedResultIDs, matches.map(\.entry.id))
                XCTAssertEqual(preview.displayedCategoryChips, chips)
                if !matches.isEmpty {
                    let previewScroll = try XCTUnwrap(descendants(preview).compactMap { $0 as? NSScrollView }
                        .first { $0.documentView is NSTableView })
                    let liveScroll = try XCTUnwrap(descendants(liveRoot).compactMap { $0 as? NSScrollView }
                        .first { $0.documentView is NSTableView })
                    XCTAssertEqual(previewScroll.frame.size, liveScroll.frame.size)
                    XCTAssertEqual(surface.bounds.maxY - previewScroll.convert(previewScroll.bounds, to: surface).maxY,
                                   liveSurface.bounds.maxY - liveScroll.convert(liveScroll.bounds, to: liveSurface).maxY,
                                   accuracy: 0.001)
                }
                let range = NSRange(location: query.utf16.count, length: 0)
                editor.setSelectedRange(range)
                preferences.mode = preferences.mode == .light ? .dark : .light
                preview.updateAppearance(LauncherThemeController().descriptor(for: preferences))
                preview.prepareForCapture()
                XCTAssertTrue(surface.glass === glass)
                XCTAssertTrue(window.firstResponder === editor)
                XCTAssertEqual(editor.selectedRange(), range)
                surface.assertNativeGlass(dark: preferences.mode == .dark)
                XCTAssertTrue(preview.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            }
        }
    }

    func testInteractivePreviewKeepsMinimalRecentsAndScrollsWithinItsViewport() throws {
        _ = NSApplication.shared
        for design in LauncherDesign.allCases {
            let theme = LauncherThemeController().descriptor(for: .defaults(design: design))
            let fixture = LauncherPreviewFixture(query: "screen", results:
                Array(repeating: LauncherPreviewFixture.standard.results, count: 4).flatMap { $0 })
            let preview = LauncherPreviewContentView(
                descriptor: theme, fixture: fixture, iconProvider: quietIconProvider(), interactive: true)
            preview.prepareForCapture()
            let stage = preview.frame.size
            for _ in 0..<fixture.results.count { _ = preview.moveInteractiveSelection(up: false) }
            let scroll = try XCTUnwrap(descendants(preview).compactMap { $0 as? NSScrollView }
                .first { $0.documentView is NSTableView })
            let table = try XCTUnwrap(scroll.documentView as? NSTableView)
            XCTAssertEqual(preview.displayedResultIDs.count, 3)
            XCTAssertEqual(scroll.contentView.bounds.minY, 0)
            XCTAssertTrue(table.visibleRect.intersects(table.rect(ofRow: 2)))
            preview.setInteractiveQuery("")
            XCTAssertEqual(preview.displayedResultIDs.count, design == .minimal ? 3 : 0)
            XCTAssertEqual(preview.frame.size, stage)
            XCTAssertEqual(preview.subviews.first?.frame.height, design == .minimal ? stage.height : theme.searchHeight)
            preview.setInteractiveQuery("screen")
            preview.prepareForCapture()
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, "A new query starts at the best match")
            XCTAssertEqual(preview.subviews.first?.frame.height, stage.height)
        }
    }

    func testEditableEmptyGlassFixtureStartsCompactWhileStaticArtworkKeepsItsFixture() throws {
        let fixture = LauncherPreviewFixture(query: "", results: LauncherPreviewFixture.standard.results)
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        for interactive in [false, true] {
            let preview = LauncherPreviewContentView(
                descriptor: theme, fixture: fixture, iconProvider: quietIconProvider(), interactive: interactive)
            preview.prepareForCapture()
            XCTAssertEqual(preview.displayedResultIDs.count, interactive ? 0 : fixture.results.count)
            XCTAssertEqual(preview.subviews.first?.frame.height, interactive ? theme.searchHeight : preview.frame.height)
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    private func quietIconProvider() -> LauncherPreviewIconProvider {
        // Tests control icon arrivals explicitly; filesystem timing must not publish a
        // revision the test did not cause.
        LauncherPreviewIconProvider(iconCache: IconCache(
            systemSettingsIconStore: SystemSettingsNativeIconStore { _, _ in
                .init(iconsByKey: [:], extensionIndexSucceeded: false)
            }, startsNativeIconResolution: false, applicationIconOperation: { _, _ in nil }))
    }

    func testFixtureUsesRealSearchModelsAcrossProductionResultKinds() {
        let fixture = LauncherPreviewFixture.standard

        XCTAssertEqual(fixture.query, "screen")
        XCTAssertEqual(fixture.results.count, 3)
        XCTAssertEqual(fixture.results.map(\.entry.kind), [.application, .systemSetting, .action])
        XCTAssertEqual(fixture.results.map(\.entry.id), [
            "preview:application:screen-sharing",
            "setting:com.apple.ScreenSaver-Settings.extension",
            "action:screensaver.start",
        ])
    }

    func testCacheKeyIncludesOnlySpecifiedThemeAndAccessibilityInputs() {
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .dark
        let normal = LauncherPreviewCacheKey(
            design: preferences.design,
            appearance: preferences.mode,
            environment: .init(reducesTransparency: false, increasesContrast: false)
        )
        let reduced = LauncherPreviewCacheKey(
            design: preferences.design,
            appearance: preferences.mode,
            environment: .init(reducesTransparency: true, increasesContrast: false)
        )
        let contrast = LauncherPreviewCacheKey(
            design: preferences.design,
            appearance: preferences.mode,
            environment: .init(reducesTransparency: false, increasesContrast: true)
        )

        XCTAssertNotEqual(normal, reduced)
        XCTAssertNotEqual(normal, contrast)

        preferences.visibleResultCount = 10
        preferences.showsSubtitles = false
        preferences.showsShortcuts = false
        XCTAssertEqual(
            normal,
            LauncherPreviewCacheKey(
                design: preferences.design,
                appearance: preferences.mode,
                environment: .init(reducesTransparency: false, increasesContrast: false)
            )
        )
    }

    func testCacheKeyTracksSystemArtworkEvenWithAnAppearanceOverride() {
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        let lightEnvironment = LauncherPreviewEnvironment(
            reducesTransparency: false,
            increasesContrast: false,
            resolvedAppearance: .light
        )
        let darkEnvironment = LauncherPreviewEnvironment(
            reducesTransparency: false,
            increasesContrast: false,
            resolvedAppearance: .dark
        )

        preferences.mode = .system
        XCTAssertNotEqual(
            LauncherPreviewCacheKey(
                design: preferences.design,
                appearance: preferences.mode,
                environment: lightEnvironment
            ),
            LauncherPreviewCacheKey(
                design: preferences.design,
                appearance: preferences.mode,
                environment: darkEnvironment
            )
        )

        preferences.mode = .dark
        XCTAssertNotEqual(
            LauncherPreviewCacheKey(
                design: preferences.design,
                appearance: preferences.mode,
                environment: lightEnvironment
            ),
            LauncherPreviewCacheKey(
                design: preferences.design,
                appearance: preferences.mode,
                environment: darkEnvironment
            )
        )
    }

    func testLiquidSurfaceRetainsItsVisibleGlassAcrossAppearanceAndExpansion() throws {
        _ = NSApplication.shared
        let surface = LauncherLiquidGlassSurfaceView(
            frame: NSRect(x: 0, y: 0, width: 640, height: LauncherLiquidGlassMetrics.searchHeight)
        )
        let glass = surface.glass
        surface.appearance = NSAppearance(named: .aqua)
        let content = NSView()
        surface.setContentView(content)
        surface.layoutSubtreeIfNeeded()
        surface.assertNativeGlass(dark: false)
        XCTAssertTrue(content.superview === surface.contentHost)

        for (name, dark) in [(NSAppearance.Name.darkAqua, true), (.aqua, false), (.accessibilityHighContrastDarkAqua, true)] {
            surface.appearance = NSAppearance(named: name)
            for height: CGFloat in [LauncherLiquidGlassMetrics.searchHeight, 184, LauncherLiquidGlassMetrics.searchHeight] {
                surface.frame.size.height = height
                surface.layoutSubtreeIfNeeded()
                XCTAssertTrue(surface.glass === glass,
                              "Expansion and appearance retain the same visible glass")
                surface.assertNativeGlass(dark: dark, "\(name.rawValue) \(height)")
                XCTAssertTrue(content.superview === surface.contentHost, "Content never moves between parents")
                XCTAssertEqual(content.convert(content.bounds, to: surface), surface.bounds)
            }
        }
    }

    func testEnvironmentChangesPublishARevisionOnlyDuringASession() {
        _ = NSApplication.shared
        let environment = PreviewEnvironmentBox(LauncherPreviewEnvironment(
            reducesTransparency: false,
            increasesContrast: false,
            resolvedAppearance: .light
        ))
        let renderer = LauncherPreviewRenderer(iconProvider: quietIconProvider(), environmentProvider: { environment.value })

        environment.value = LauncherPreviewEnvironment(
            reducesTransparency: false,
            increasesContrast: false,
            resolvedAppearance: .dark
        )
        renderer.refreshEnvironment()
        XCTAssertEqual(renderer.environmentRevision, 0)

        renderer.beginSettingsSession()
        defer { renderer.endSettingsSession() }
        renderer.refreshEnvironment()
        XCTAssertEqual(renderer.environmentRevision, 0, "An unchanged environment keeps its revision")

        environment.value = LauncherPreviewEnvironment(
            reducesTransparency: true,
            increasesContrast: false,
            resolvedAppearance: .dark
        )
        renderer.refreshEnvironment()
        XCTAssertEqual(renderer.environmentRevision, 1)
    }

    func testOnlyFixtureIconArrivalsPublishARevision() {
        _ = NSApplication.shared
        let renderer = LauncherPreviewRenderer(iconProvider: quietIconProvider())
        renderer.nativePaneIconDidLoad("setting:com.apple.ScreenSaver-Settings.extension")
        XCTAssertEqual(renderer.environmentRevision, 0)

        renderer.beginSettingsSession()
        defer { renderer.endSettingsSession() }
        let revision = renderer.environmentRevision
        renderer.nativePaneIconDidLoad("setting:not-in-fixture")
        XCTAssertEqual(renderer.environmentRevision, revision)
        renderer.nativePaneIconDidLoad("setting:com.apple.ScreenSaver-Settings.extension")
        XCTAssertEqual(renderer.environmentRevision, revision + 1)
    }
}

@MainActor
private final class PreviewEnvironmentBox {
    var value: LauncherPreviewEnvironment

    init(_ value: LauncherPreviewEnvironment) {
        self.value = value
    }
}
