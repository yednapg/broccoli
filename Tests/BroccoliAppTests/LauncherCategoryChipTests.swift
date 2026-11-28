import AppKit
import BroccoliCore
import Carbon
import XCTest
@testable import BroccoliApp

/// Liquid Glass narrows a search with the reference interface's category chips: SF Pro Regular 15 in 26-point
/// chips with 9-point circular corners, 8 points apart, starting on the header rule's leading
/// edge 10 points below it. The coordinator owns the filter; the panel and the Settings
/// preview only show it.
@MainActor
final class LauncherCategoryChipTests: XCTestCase {
    // MARK: - Categories and filter state

    func testChipsStayFixedEvenWhenACategoryHasNoRows() {
        let results = [
            action("power.logout", title: "Log Out"),
            result("app", .application), result("clip", .clipboard),
            result("setting", .systemSetting), result("app2", .application),
        ]
        let fixed = Array(LauncherResultCategory.allCases)
        XCTAssertEqual(LauncherResultCategory.categories(in: results), fixed)
        XCTAssertEqual(LauncherResultCategory.categories(in: results.reversed()), fixed,
                       "Ranking does not reorder the chips")
        XCTAssertEqual(LauncherResultCategory.categories(in: [result("app", .application)]), fixed,
                       "A missing category does not drop its chip")
        XCTAssertEqual(LauncherResultCategory.categories(in: [result("status:no-results", .status)]), [])
        XCTAssertEqual(LauncherResultCategory.categories(in: [result("web", .webSearch)]), fixed,
                       "A web-search row is still a result list")
        XCTAssertEqual(LauncherResultCategory.categories(in: [result("calculator:answer", .calculator)]), [],
                       "A solved calculation sits beside the query, not in a row")
        XCTAssertEqual(LauncherResultCategory.categories(in: [result("calculator:choice:0", .calculator)]), fixed,
                       "Calculator choices match no chip, and the five chips still show")
        XCTAssertEqual(LauncherResultCategory.categories(in: []), [])
        XCTAssertEqual(fixed.map(\.title), ["Applications", "Settings", "Clipboard", "File", "Window Management"])
    }

    func testWindowManagementIsTheOnlyActionChip() {
        let window = action("window.leftHalf", title: "Left Half")
        let layout = action("window.layout.\(UUID())", title: "Layout")
        let workspace = action("window.workspace.\(UUID())", title: "Workspace")
        let logout = action("power.logout", title: "Log Out")
        let screensaver = action("screensaver.start", title: "Start Screen Saver")
        for entry in [window, layout, workspace] {
            XCTAssertTrue(LauncherResultCategory.windowManagement.contains(entry.entry), entry.entry.id)
            XCTAssertEqual(LauncherResultCategory.allCases.filter { $0.contains(entry.entry) }, [.windowManagement])
        }
        for entry in [logout, screensaver, result("calc", .calculator), result("web", .webSearch)] {
            XCTAssertTrue(LauncherResultCategory.allCases.filter { $0.contains(entry.entry) }.isEmpty, entry.entry.id)
        }
        XCTAssertTrue(LauncherResultCategory.applications.contains(result("app", .application).entry))
        XCTAssertTrue(LauncherResultCategory.settings.contains(result("setting", .systemSetting).entry))
        XCTAssertTrue(LauncherResultCategory.clipboard.contains(result("clip", .clipboard).entry))
        XCTAssertTrue(LauncherResultCategory.file.contains(result("file", .file).entry))
        XCTAssertTrue(
            LauncherResultCategory.windowManagement.contains(result("action:window.leftHalf", .action).entry),
            "Search rows store the identifier after action:")
        XCTAssertFalse(LauncherResultCategory.windowManagement.contains(result("action:power.logout", .action).entry))
    }

    func testFilterKeepsAnEmptyCategoryAndCyclesTheFiveChips() {
        let window = action("window.leftHalf", title: "Left Half")
        let logout = action("power.logout", title: "Log Out")
        let results = [result("app", .application), result("setting", .systemSetting), window, logout]
        let fixed = Array(LauncherResultCategory.allCases)
        var filter = LauncherCategoryFilter()
        XCTAssertFalse(filter.toggle(.file), "Nothing to narrow before results arrive")
        XCTAssertFalse(filter.cycle(forward: true))
        filter.update(availableIn: results)
        XCTAssertEqual(filter.chips, LauncherCategoryChips(categories: fixed, active: nil))

        XCTAssertTrue(filter.toggle(.windowManagement))
        XCTAssertEqual(filter.active, .windowManagement)
        XCTAssertEqual(filter.filtered(results).map(\.entry.id), [window.entry.id])
        XCTAssertFalse(filter.filtered(results).contains { $0.entry.id == logout.entry.id },
                       "Log Out stays in the unfiltered list and matches no chip")
        XCTAssertTrue(filter.toggle(.windowManagement), "A second click widens again")
        XCTAssertNil(filter.active)
        XCTAssertEqual(filter.filtered(results).map(\.entry.id), results.map(\.entry.id))

        XCTAssertTrue(filter.toggle(.file))
        filter.update(availableIn: results)
        XCTAssertEqual(filter.active, .file, "A category with no rows keeps the filter")
        XCTAssertEqual(filter.categories, fixed, "The empty chip stays in the row")
        XCTAssertEqual(filter.filtered(results), [])
        filter.update(availableIn: [result("status:no-results", .status)])
        XCTAssertEqual(filter.active, .file, "A query with no rows does not silently clear the filter")
        XCTAssertEqual(filter.categories, fixed)

        filter.clear()
        var walked: [LauncherResultCategory?] = []
        for _ in 0..<(fixed.count + 1) { filter.cycle(forward: true); walked.append(filter.active) }
        XCTAssertEqual(walked, fixed.map(Optional.some) + [nil])
        walked = []
        for _ in 0..<(fixed.count + 1) { filter.cycle(forward: false); walked.append(filter.active) }
        XCTAssertEqual(walked, fixed.reversed().map(Optional.some) + [nil])

        filter.toggle(.settings)
        filter.update(availableIn: [result("app", .application)])
        XCTAssertEqual(filter.active, .settings, "Typing does not drop a filter whose rows are gone")
        XCTAssertEqual(filter.filtered([result("app", .application)]), [])

        filter.toggle(.applications)
        XCTAssertTrue(filter.clear())
        XCTAssertFalse(filter.clear(), "Escape clears once, then backs out as before")
        filter.toggle(.applications)
        filter.update(availableIn: [])
        XCTAssertEqual(filter.chips, .none, "Clearing the query clears the chips and the filter")
        filter.update(availableIn: results)
        filter.toggle(.clipboard)
        filter.reset()
        XCTAssertEqual(filter.chips, .none)
    }

    func testFilterKeepsRankedOrderWithinItsCategory() {
        let results = [
            result("a1", .application), result("s1", .systemSetting), result("a2", .application),
            result("s2", .systemSetting), result("a3", .application),
        ]
        var filter = LauncherCategoryFilter()
        filter.update(availableIn: results)
        filter.toggle(.applications)
        XCTAssertEqual(filter.filtered(results).map(\.entry.id), ["a1", "a2", "a3"])
    }

    func testOnlyControlTabAndControlShiftTabCycle() throws {
        XCTAssertEqual(LauncherCategoryShortcut.direction(for: try tabKey([.control])), true)
        XCTAssertEqual(LauncherCategoryShortcut.direction(for: try tabKey([.control, .shift])), false)
        XCTAssertNil(LauncherCategoryShortcut.direction(for: try tabKey([])), "Tab enters the highlighted mode")
        XCTAssertNil(LauncherCategoryShortcut.direction(for: try tabKey([.shift])))
        XCTAssertNil(LauncherCategoryShortcut.direction(for: try tabKey([.command])))
        XCTAssertNil(LauncherCategoryShortcut.direction(for: try tabKey([.control, .option])))
        XCTAssertNil(LauncherCategoryShortcut.direction(for: try tabKey([.control, .command])))
        let controlA = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: 0,
            context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false,
            keyCode: UInt16(kVK_ANSI_A)))
        XCTAssertNil(LauncherCategoryShortcut.direction(for: controlA))
    }

    // MARK: - Geometry

    func testMetricsMatchNative() {
        typealias Metrics = LauncherLiquidGlassMetrics
        XCTAssertEqual(Metrics.categoryChipHeight, 26)
        XCTAssertEqual(Metrics.categoryChipCornerRadius, 9)
        XCTAssertEqual(Metrics.categoryChipTopInset, 10)
        XCTAssertEqual(Metrics.categoryChipLeadingInset, 20)
        XCTAssertEqual(Metrics.categoryChipSpacing, 8)
        XCTAssertEqual(Metrics.categoryChipHorizontalPadding, 8)
        XCTAssertEqual(Metrics.categoryChipFontSize, 15)
        XCTAssertEqual(Metrics.categoryRowHeight, 39)
        // The reference interface: rule bottom to chip top 10, chip bottom to the first band 11.
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let firstBand = theme.resultsTopOffset(resultCount: 3, showsCategoryRow: true) + theme.resultSelectionVerticalInset
        let chipBottom = theme.searchHeight + Metrics.categoryChipTopInset + Metrics.categoryChipHeight
        XCTAssertEqual(firstBand - chipBottom, 11)
        XCTAssertEqual(firstBand - theme.searchHeight, 47)
    }

    func testFiveBroccoliChipsKeepNaturalWidthsInNarrowAndWidePanels() throws {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let categories = Array(LauncherResultCategory.allCases)
        for width in [CGFloat(240), 640, 1000] {
            let bar = LauncherCategoryChipBar(frame: NSRect(x: 0, y: 0, width: width, height: 39))
            bar.configure(LauncherCategoryChips(categories: categories, active: nil), theme: theme)
            bar.layoutSubtreeIfNeeded()
            let buttons = bar.chipButtons
            XCTAssertEqual(buttons.map(\.category), categories)
            XCTAssertEqual(buttons.first?.frame.minX, 20)
            for button in buttons {
                XCTAssertEqual(button.frame.width, button.chipWidth, "\(button.category) at \(width)")
                XCTAssertEqual(button.frame.width * 2, (button.frame.width * 2).rounded())
            }
            for (left, right) in zip(buttons, buttons.dropFirst()) {
                XCTAssertEqual(right.frame.minX - left.frame.maxX, 8)
            }
            let file = try XCTUnwrap(buttons.first { $0.category == .file })
            let settings = try XCTUnwrap(buttons.first { $0.category == .settings })
            let applications = try XCTUnwrap(buttons.first { $0.category == .applications })
            let windows = try XCTUnwrap(buttons.first { $0.category == .windowManagement })
            XCTAssertLessThan(file.frame.width, settings.frame.width)
            XCTAssertLessThan(settings.frame.width, applications.frame.width)
            XCTAssertGreaterThan(windows.frame.width, applications.frame.width)
            let scroll = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSScrollView }.first)
            let document = try XCTUnwrap(scroll.documentView)
            let naturalContentWidth = try XCTUnwrap(buttons.last).frame.maxX + 20
            XCTAssertEqual(document.frame.width, max(width, naturalContentWidth))
        }
    }

    /// The Dark capture overflows at natural widths and still matches the measured edges.
    func testOverflowingNaturalWidthsKeepNativeMeasuredDarkEdges() {
        // Dark: rim at x = 84 px.
        let titles = ["Windows", "Siri", "Menu Items", "System Settings", "TextEdit", "Calendar", "Font Book"]
        let dark = LauncherCategoryChipLayout.frames(
            naturalWidths: titles.map(LauncherCategoryChipButton.naturalWidth(title:))
        ).flatMap { [$0.x, $0.x + $0.width] }
        let darkMeasured: [CGFloat] = [124, 281, 297, 373, 389, 581, 597, 852, 868, 1011, 1027, 1182, 1198]
        XCTAssertEqual(Array(dark.prefix(darkMeasured.count)), darkMeasured.map { ($0 - 84) / 2 })
        XCTAssertGreaterThan(dark.last ?? 0, 620, "The Dark row overflows and is clipped by the panel")
    }

    func testSparseRowsAndLongLabelsKeepTheirNaturalWidths() {
        let sparseTitles = ["Applications", "Settings", "File"]
        let sparse = LauncherCategoryChipLayout.frames(
            naturalWidths: sparseTitles.map(LauncherCategoryChipButton.naturalWidth(title:))
        )
        for (frame, title) in zip(sparse, sparseTitles) {
            XCTAssertEqual(frame.width, LauncherCategoryChipButton.naturalWidth(title: title), title)
        }
        XCTAssertEqual(sparse.first?.x, LauncherLiquidGlassMetrics.categoryChipLeadingInset)
        XCTAssertLessThan(sparse.last.map { $0.x + $0.width } ?? 0, 320)

        let longTitle = String(repeating: "Window Management ", count: 10)
        let longWidth = LauncherCategoryChipButton.naturalWidth(title: longTitle)
        let overflow = LauncherCategoryChipLayout.frames(naturalWidths: [longWidth, 35.5])
        XCTAssertGreaterThan(longWidth, 640)
        XCTAssertEqual(overflow[0].width, longWidth, "A long label is not squeezed to fit the panel")
        XCTAssertEqual(overflow[1].x, overflow[0].x + longWidth + 8)
        XCTAssertEqual(overflow[1].width, 35.5)
        XCTAssertTrue(LauncherCategoryChipLayout.frames(naturalWidths: []).isEmpty)
    }

    func testOverflowScrollsTheActiveCategoryIntoViewWithoutResizingChips() throws {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let bar = LauncherCategoryChipBar(frame: NSRect(x: 0, y: 0, width: 240, height: 39))
        let categories = Array(LauncherResultCategory.allCases)
        bar.configure(LauncherCategoryChips(categories: categories, active: nil), theme: theme)
        bar.layoutSubtreeIfNeeded()
        let frames = bar.chipButtons.map(\.frame)
        bar.configure(LauncherCategoryChips(categories: categories, active: .windowManagement), theme: theme)
        bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.chipButtons.map(\.frame), frames)
        let scroll = try XCTUnwrap(descendants(bar).compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        let active = try XCTUnwrap(bar.chipButtons.last)
        XCTAssertGreaterThan(scroll.contentView.bounds.minX, 0)
        XCTAssertTrue(document.visibleRect.contains(active.frame))
    }

    func testPanelHeightAddsTheBandOnlyAboveRowsInLiquidGlass() {
        let glass = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        for count in 1...12 {
            XCTAssertEqual(glass.panelHeight(resultCount: count, showsCategoryRow: true)
                - glass.panelHeight(resultCount: count), 39, "\(count)")
            let height = glass.panelHeight(resultCount: count, showsCategoryRow: true)
            XCTAssertEqual(height, height.rounded(), "Window heights stay whole points")
        }
        XCTAssertEqual(glass.panelHeight(resultCount: 0, showsCategoryRow: true),
                       104, "An empty category keeps the chip band and 11 points below its chips")
        XCTAssertEqual(glass.panelHeight(resultCount: 3, showsCategoryRow: true), 57 + 39 + 8 + 3 * 56 + 8)
        XCTAssertEqual(glass.panelHeight(resultCount: 30, showsCategoryRow: true),
                       57 + 39 + 8 + CGFloat(glass.visibleResultCount) * 56 + 8, "The viewport stays in complete rows")

        let minimal = LauncherThemeController().descriptor(for: .defaults(design: .minimal))
        XCTAssertFalse(minimal.showsCategoryChips)
        for count in 0...12 {
            XCTAssertEqual(minimal.panelHeight(resultCount: count, showsCategoryRow: true), minimal.panelHeight(resultCount: count))
        }
    }

    func testLivePanelPlacesChipsBetweenTheRuleAndTheRowsAndThePreviewMatches() throws {
        _ = NSApplication.shared
        let results = LauncherPreviewFixture.standard.results
        let chips = LauncherCategoryChips(categories: LauncherResultCategory.categories(in: results), active: nil)
        XCTAssertEqual(chips.categories, Array(LauncherResultCategory.allCases))
        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = mode
            let theme = LauncherThemeController().descriptor(for: preferences)
            let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
            controller.applyAppearance(preferences)
            controller.setMode(.main, initialQuery: "screen")
            controller.apply(results, categoryChips: chips)
            let live = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
            live.layoutSubtreeIfNeeded()
            XCTAssertTrue(controller.isCategoryRowVisible, "\(mode)")
            XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: 3, showsCategoryRow: true))
            XCTAssertEqual(controller.currentPanelHeight, 280)

            let bar = controller.categoryChipBarView
            XCTAssertEqual(rect(of: bar, in: live), NSRect(x: 0, y: 57, width: 640, height: 39), "\(mode)")
            let liveChips = bar.chipButtons.map { rect(of: $0, in: live) }
            XCTAssertEqual(bar.chipButtons.map(\.category), chips.categories)
            XCTAssertEqual(liveChips.first?.minX, 20)
            let expected = LauncherCategoryChipLayout.frames(naturalWidths: bar.chipButtons.map(\.chipWidth))
            for (chip, frame) in zip(liveChips, expected) {
                XCTAssertEqual(chip.minX, frame.x, accuracy: 0.5, "\(mode)")
                XCTAssertEqual(chip.width, frame.width, accuracy: 0.5, "\(mode)")
            }
            for chip in liveChips {
                XCTAssertEqual(chip.minY, 67, "\(mode)")
                XCTAssertEqual(chip.height, 26, "\(mode)")
            }
            for (left, right) in zip(liveChips, liveChips.dropFirst()) {
                XCTAssertEqual(right.minX - left.maxX, 8, accuracy: 0.5, "\(mode)")
            }
            let table = try XCTUnwrap(descendants(live).compactMap { $0 as? NSTableView }.first)
            let firstRow = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ResultRowView)
            firstRow.layoutSubtreeIfNeeded()
            XCTAssertEqual(rect(of: firstRow.selectionBandView, in: live).minY, 104, "\(mode)")

            let preview = LauncherPreviewContentView(
                descriptor: theme, fixture: .standard,
                iconProvider: LauncherPreviewIconProvider(), interactive: true)
            preview.prepareForCapture()
            XCTAssertEqual(preview.frame.height, controller.currentPanelHeight, "\(mode)")
            XCTAssertEqual(preview.displayedCategoryChips, chips)
            XCTAssertEqual(preview.categoryChipBarView.chipButtons.map { rect(of: $0, in: preview) }, liveChips, "\(mode)")
            XCTAssertNil(preview.categoryChipBarView.hitTest(NSPoint(x: 30, y: 20)), "Preview chips are inert")
            for (liveChip, previewChip) in zip(bar.chipButtons, preview.categoryChipBarView.chipButtons) {
                XCTAssertEqual(liveChip.titleBaseline, previewChip.titleBaseline)
                XCTAssertTrue(liveChip.currentInk.fill.isEqual(previewChip.currentInk.fill))
                XCTAssertTrue(liveChip.currentInk.label.isEqual(previewChip.currentInk.label))
            }
        }
    }

    func testChipInkRemainsReadableWithoutPrivateFilters() throws {
        let font = NSFont.systemFont(ofSize: 15)
        for dark in [false, true] {
            for contrast in [false, true] {
                var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
                preferences.mode = dark ? .dark : .light
                let theme = LauncherThemeController().descriptor(
                    for: preferences, reducedTransparency: false, increasedContrast: contrast)
                let label = "dark \(dark) contrast \(contrast)"
                let resting = theme.categoryChipInk(isActive: false)
                let fill = try XCTUnwrap(resting.fill.usingColorSpace(.sRGB))
                XCTAssertNil(resting.fillBlend, label)
                XCTAssertNil(resting.labelBlend, label)
                if contrast {
                    XCTAssertTrue(resting.fill.isEqual(NSColor.controlBackgroundColor), label)
                    XCTAssertTrue(resting.label.isEqual(NSColor.labelColor), label)
                } else {
                    XCTAssertEqual(fill.redComponent, 1, accuracy: 0.001, label)
                    XCTAssertEqual(fill.alphaComponent, dark ? 0.10 : 0.50, accuracy: 0.001, label)
                    let ink = try XCTUnwrap(resting.label.usingColorSpace(.sRGB))
                    XCTAssertEqual(ink.redComponent, dark ? 1 : 0, accuracy: 0.001, label)
                    XCTAssertEqual(ink.alphaComponent, dark ? 0.82 : 0.55, accuracy: 0.001, label)
                }
                let active = theme.categoryChipInk(isActive: true)
                XCTAssertNil(active.fillBlend, label)
                XCTAssertNil(active.labelBlend, label)
                if contrast {
                    XCTAssertTrue(active.fill.isEqual(theme.selectionColor), label)
                    XCTAssertTrue(active.label.isEqual(theme.selectedTextColor), label)
                } else {
                    XCTAssertTrue(active.label.isEqual(resting.label), label)
                    let selectedFill = try XCTUnwrap(active.fill.usingColorSpace(.sRGB))
                    XCTAssertEqual(selectedFill.redComponent, dark ? 1 : 0, accuracy: 0.001, label)
                    XCTAssertEqual(selectedFill.alphaComponent, dark ? 0.22 : 0.11, accuracy: 0.001, label)
                }
            }
        }
        let chip = LauncherCategoryChipButton(category: .applications)
        chip.frame = NSRect(x: 0, y: 0, width: 100.5, height: 26)
        // The cap height is centered. The reference interface's “Menu Items” put its baseline between 18.07
        // and 18.5 points below the chip top; a centered line box would be 18.67.
        XCTAssertEqual(chip.titleBaseline, (26 + font.capHeight) / 2, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(chip.titleBaseline, 18.07)
        XCTAssertLessThanOrEqual(chip.titleBaseline, 18.5)
        XCTAssertEqual(chip.chipWidth, 100.5, "the reference interface's Applications chip is 201 pixels")
    }

    /// Render the actual chip in an isolated layer group, including after appearance
    /// changes. Checking only its NSColor misses a failed compositor exposing the source.
    func testChipPixelsStayReadableAcrossAppearanceChangesAndIsolatedHosts() throws {
        _ = NSApplication.shared
        let window = BroccoliAppTestWindows.window(size: NSSize(width: 140, height: 50))
        defer { window.orderOut(nil) }
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: 50))
        host.wantsLayer = true
        host.layer?.masksToBounds = true
        window.contentView = host
        let chip = LauncherCategoryChipButton(category: .applications)
        chip.frame = NSRect(x: 10, y: 10, width: chip.chipWidth, height: 26)
        host.addSubview(chip)
        window.orderFront(nil)

        for dark in [false, true, false, true, false] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = dark ? .dark : .light
            let theme = LauncherThemeController().descriptor(
                for: preferences, reducedTransparency: false, increasedContrast: false)
            let background: CGFloat = dark ? 0.22 : 0.94
            host.layer?.backgroundColor = NSColor(srgbRed: background, green: background,
                blue: background, alpha: 1).cgColor
            for active in [false, true, false] {
                chip.apply(ink: theme.categoryChipInk(isActive: active), isActive: active)
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                var values: [CGFloat] = []
                for y in Int(18 * scale)..<Int(28 * scale) {
                    for x in Int(20 * scale)..<Int(95 * scale) {
                        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                        values.append(color.redComponent)
                    }
                }
                let low = try XCTUnwrap(values.min()), high = try XCTUnwrap(values.max())
                let state = "dark=\(dark) active=\(active)"
                if dark {
                    XCTAssertGreaterThan(high, 0.75, "The title remains bright. \(state)")
                    XCTAssertLessThan(low, 0.50, "The chip keeps a dark fill. \(state)")
                } else {
                    XCTAssertGreaterThan(high, 0.80, "The chip never becomes a black rectangle. \(state)")
                    XCTAssertLessThan(low, 0.55, "The title remains dark. \(state)")
                }
                XCTAssertGreaterThan(high - low, 0.35, "Readable title/fill contrast. \(state)")
            }
        }
    }

    func testMinimalNeverShowsChips() throws {
        _ = NSApplication.shared
        let results = LauncherPreviewFixture.standard.results
        let chips = LauncherCategoryChips(categories: LauncherResultCategory.categories(in: results), active: nil)
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .minimal))
        XCTAssertFalse(controller.showsCategoryChips)
        controller.setMode(.main, initialQuery: "screen")
        controller.apply(results, categoryChips: chips)
        XCTAssertFalse(controller.isCategoryRowVisible)
        XCTAssertEqual(controller.displayedCategoryChips, .none)
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .minimal))
        XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: 3))

        let preview = LauncherPreviewContentView(
            descriptor: theme, fixture: .standard, iconProvider: LauncherPreviewIconProvider(), interactive: false)
        XCTAssertEqual(preview.frame.height, theme.panelHeight(resultCount: 3))
        XCTAssertEqual(preview.displayedCategoryChips, .none)
    }

    func testChipsLeaveWithTheRowsAndOtherModesHaveNone() throws {
        _ = NSApplication.shared
        let results = LauncherPreviewFixture.standard.results
        let chips = LauncherCategoryChips(categories: LauncherResultCategory.categories(in: results), active: .settings)
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .liquidGlass))
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        controller.setMode(.main, initialQuery: "screen")
        controller.apply(Array(results.suffix(1)), categoryChips: chips)
        XCTAssertTrue(controller.isCategoryRowVisible)
        XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: 1, showsCategoryRow: true))

        controller.setMode(.main, initialQuery: "")
        controller.apply([], categoryChips: .none)
        XCTAssertFalse(controller.isCategoryRowVisible)
        XCTAssertEqual(controller.currentPanelHeight, theme.searchHeight)

        controller.setMode(.fileSearch(query: "x"), initialQuery: "x")
        controller.apply(results, categoryChips: chips)
        XCTAssertFalse(controller.isCategoryRowVisible, "Files and Clipboard are scopes of their own")
        XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: 3))
    }

    /// The chips belong to the expanded surface: they open with the rows as the window's
    /// bottom edge moves down, and a full collapse keeps them until that edge has clipped them.
    func testChipsRideTheGrowthAndTheCollapseUnderAFixedTopEdge() throws {
        _ = NSApplication.shared
        // Any nonzero duration turns motion on; Liquid Glass then runs its height spring.
        let controller = LauncherPanelController(
            expansionAnimationDuration: { LauncherMotionMetrics.minimalExpansionAnimationDuration })
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let root = try XCTUnwrap(window.contentView)
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let results = LauncherPreviewFixture.standard.results
        let chips = LauncherCategoryChips(categories: LauncherResultCategory.categories(in: results), active: nil)
        let bar = controller.categoryChipBarView
        let divider = try XCTUnwrap(descendants(root).compactMap { $0 as? LauncherHeaderSeparatorView }.first)
        let top = window.frame.maxY
        let expanded = theme.panelHeight(resultCount: results.count, showsCategoryRow: true)

        func barTop() -> CGFloat { window.frame.height - bar.convert(bar.bounds, to: nil).maxY }
        // Sample until the motion finishes. The timeout is generous because hosted CI
        // runners can render far fewer frames than a desktop Mac in the same wall time.
        func run(timeout: TimeInterval, _ sample: () -> Void) -> Int {
            let deadline = Date().addingTimeInterval(timeout)
            var samples = 0
            while Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.001))
                guard controller.isExpansionAnimationInFlight else {
                    if samples > 0 {
                        // Let completion handlers settle, as the old fixed window did.
                        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                        break
                    }
                    continue
                }
                samples += 1
                root.layoutSubtreeIfNeeded()
                sample()
            }
            return samples
        }

        controller.setMode(.main, initialQuery: "screen")
        controller.apply(results, categoryChips: chips)
        XCTAssertTrue(controller.isExpansionAnimationInFlight)
        XCTAssertTrue(controller.isCategoryRowVisible, "Chips commit with the rows, before the motion")
        let growth = run(timeout: 5) {
            XCTAssertFalse(bar.isHidden)
            XCTAssertEqual(barTop(), theme.searchHeight, accuracy: 0.5, "The chips stay under the rule")
            XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5, "Growth is downward only")
        }
        XCTAssertGreaterThan(growth, 2)
        XCTAssertEqual(window.frame.height, expanded, accuracy: 0.5)
        XCTAssertEqual(divider.alphaValue, 1)

        controller.setMode(.main, initialQuery: "")
        controller.apply([], categoryChips: .none)
        XCTAssertEqual(controller.displayedCategoryChips, chips, "The chips stay while the edge clips them")
        var previousAlpha: CGFloat = 1
        let collapse = run(timeout: 5) {
            XCTAssertFalse(bar.isHidden, "At height \(window.frame.height) the chips must not vanish early")
            XCTAssertEqual(barTop(), theme.searchHeight, accuracy: 0.5)
            XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5)
            XCTAssertLessThanOrEqual(divider.alphaValue, previousAlpha + 0.001)
            previousAlpha = divider.alphaValue
        }
        XCTAssertGreaterThan(collapse, 2)
        XCTAssertFalse(controller.isExpansionAnimationInFlight)
        XCTAssertEqual(window.frame.height, theme.searchHeight, accuracy: 0.5)
        XCTAssertFalse(controller.isCategoryRowVisible)
        XCTAssertEqual(controller.displayedCategoryChips, .none)
        XCTAssertTrue(divider.isHidden)
    }

    func testChipsAreLabelledTogglesThatNeverTakeFocus() throws {
        _ = NSApplication.shared
        let results = LauncherPreviewFixture.standard.results
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.setMode(.main, initialQuery: "screen")
        controller.apply(results, categoryChips: LauncherCategoryChips(
            categories: LauncherResultCategory.categories(in: results), active: .settings))
        let bar = controller.categoryChipBarView
        XCTAssertEqual(bar.accessibilityRole(), .group)
        XCTAssertEqual(bar.accessibilityLabel(), "Result Categories")
        XCTAssertEqual(bar.chipButtons.map { $0.accessibilityLabel() },
                       ["Applications", "Settings", "Clipboard", "File", "Window Management"])
        for chip in bar.chipButtons {
            let isActive = chip.category == .settings
            XCTAssertTrue(chip.isAccessibilityElement())
            XCTAssertEqual(chip.accessibilityRole(), .checkBox)
            XCTAssertEqual(chip.accessibilitySubrole(), .toggle, "VoiceOver calls it a toggle button")
            XCTAssertEqual(chip.accessibilityValue() as? Int, isActive ? 1 : 0)
            XCTAssertEqual(chip.state, isActive ? .on : .off)
            XCTAssertEqual(chip.isAccessibilitySelected(), isActive)
            XCTAssertEqual(chip.accessibilityHelp(), isActive ? "Show all results" : "Show only \(chip.category.title)")
            XCTAssertFalse(chip.acceptsFirstResponder, "Typing stays in the search field")
            XCTAssertFalse(LauncherPanelGeometry.isDraggableChrome(
                hitView: chip, searchField: NSView(), resultsView: NSView()), "A chip keeps its click")
        }
        XCTAssertTrue(LauncherPanelGeometry.isDraggableChrome(
            hitView: bar, searchField: NSView(), resultsView: NSView()), "The gaps between chips move the panel")
    }

    func testChipClicksAndControlTabReachTheCoordinatorWithoutChangingTheRows() throws {
        _ = NSApplication.shared
        let results = LauncherPreviewFixture.standard.results
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.setMode(.main, initialQuery: "screen")
        let chips = LauncherCategoryChips(categories: LauncherResultCategory.categories(in: results), active: nil)
        controller.apply(results, categoryChips: chips)
        var selected: [LauncherResultCategory] = []
        var cycled: [Bool] = []
        controller.onCategorySelected = { selected.append($0) }
        controller.onCycleCategory = { cycled.append($0) }

        let file = try XCTUnwrap(controller.categoryChipBarView.chipButtons.first { $0.category == .file })
        file.performClick(nil)
        XCTAssertEqual(selected, [.file])
        XCTAssertEqual(file.state, .off, "Only the coordinator's answer changes the chip")
        XCTAssertEqual(controller.listedResultIDs, results.map(\.entry.id))

        let window = controller.visibilityIsolationWindow
        window.sendEvent(try tabKey([.control], window: window))
        window.sendEvent(try tabKey([.control, .shift], window: window))
        XCTAssertTrue(window.performKeyEquivalent(with: try tabKey([.control], window: window)))
        XCTAssertEqual(cycled, [true, false, true])
    }

    /// A click on a chip passes the panel's drag check, lands on the chip, and reaches the
    /// coordinator while typing stays in the field.
    func testClickingAChipKeepsTheSearchFieldFocused() throws {
        _ = NSApplication.shared
        let results = LauncherPreviewFixture.standard.results
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .liquidGlass))
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        controller.setMode(.main, initialQuery: "screen")
        controller.apply(results, categoryChips: LauncherCategoryChips(
            categories: LauncherResultCategory.categories(in: results), active: nil))
        let window = controller.visibilityIsolationWindow
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        var selected: [LauncherResultCategory] = []
        controller.onCategorySelected = { selected.append($0) }

        let chip = try XCTUnwrap(controller.categoryChipBarView.chipButtons.first { $0.category == .settings })
        let point = chip.convert(NSPoint(x: chip.bounds.midX, y: chip.bounds.midY), to: nil)
        let layout = "chip \(chip.frame) bar \(controller.categoryChipBarView.frame) window \(window.frame)"
        XCTAssertEqual(point.x, chip.frame.midX, accuracy: 0.5, layout)
        let hit = host.hitTest(point)
        XCTAssertTrue(hit === chip, "\(String(describing: hit)) \(layout)")
        XCTAssertFalse(LauncherPanelGeometry.isDraggableChrome(
            hitView: hit, searchField: controller.searchFieldView, resultsView: NSView()))

        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        chip.performClick(nil)
        XCTAssertEqual(selected, [.settings])
        XCTAssertTrue(window.firstResponder === editor, "The query keeps keyboard focus")
    }

    func testInteractivePreviewChipsFollowItsFilteredFixture() {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        let preview = LauncherPreviewContentView(
            descriptor: theme, fixture: .standard, iconProvider: LauncherPreviewIconProvider(), interactive: true)
        preview.prepareForCapture()
        let height = preview.frame.height
        preview.setInteractiveQuery("saver")
        XCTAssertEqual(preview.displayedCategoryChips.categories, Array(LauncherResultCategory.allCases))
        preview.setInteractiveQuery("zzz")
        XCTAssertEqual(preview.displayedCategoryChips, .none)
        preview.setInteractiveQuery("")
        XCTAssertEqual(preview.displayedCategoryChips, .none)
        XCTAssertEqual(preview.frame.height, height, "The preview keeps its launcher-sized frame")
    }

    func testEscapeGoesToTheCoordinatorBeforeCancelling() {
        _ = NSApplication.shared
        let controller = LauncherPanelController()
        var escaped = 0
        var cancelled = 0
        controller.onCancel = { cancelled += 1 }
        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(),
                                         doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(cancelled, 1, "Without a filter owner, Escape cancels as before")
        controller.onEscape = { escaped += 1 }
        XCTAssertTrue(controller.control(NSTextField(), textView: NSTextView(),
                                         doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(escaped, 1)
        XCTAssertEqual(cancelled, 1)
    }

    // MARK: - Coordinator

    func testCoordinatorOwnsTheFilterThroughClicksCyclingEscapeAndQueryChanges() async throws {
        let fixture = try CoordinatorFixture()
        defer { fixture.close() }
        fixture.panel.showForAutomatedTests()
        fixture.search("screen")
        try await fixture.waitFor {
            let ids = fixture.panel.listedResultIDs
            return fixture.panel.displayedCategoryChips.categories == Array(LauncherResultCategory.allCases)
                && ids.contains { $0.hasPrefix("app:") }
                && ids.contains { $0.hasPrefix("setting:") }
                && ids.contains { $0.hasPrefix("action:") && !$0.hasPrefix("action:window.") }
        }
        let all = fixture.panel.listedResultIDs
        let categories = fixture.panel.displayedCategoryChips.categories
        XCTAssertNil(fixture.panel.displayedCategoryChips.active)
        XCTAssertTrue(fixture.panel.isCategoryRowVisible)
        XCTAssertTrue(all.contains { $0.hasPrefix("action:") && !$0.hasPrefix("action:window.") },
                      "Other actions stay in the unfiltered list")

        // A click narrows to the chip's rows and starts the selection on the first of them.
        fixture.panel.onCategorySelected?(.applications)
        XCTAssertEqual(fixture.panel.displayedCategoryChips.active, .applications)
        XCTAssertFalse(fixture.panel.listedResultIDs.isEmpty)
        XCTAssertTrue(fixture.panel.listedResultIDs.allSatisfy { $0.hasPrefix("app:") })
        XCTAssertEqual(fixture.panel.selectedResultID, fixture.panel.listedResultIDs.first)
        XCTAssertEqual(fixture.panel.displayedCategoryChips.categories, categories, "Every chip stays to widen again")

        // File has no rows for this query. The list is empty and the filter stays.
        fixture.panel.onCategorySelected?(.file)
        XCTAssertEqual(fixture.panel.displayedCategoryChips.active, .file)
        XCTAssertEqual(fixture.panel.listedResultIDs, [])
        XCTAssertEqual(fixture.panel.displayedCategoryChips.categories, categories)
        XCTAssertTrue(fixture.panel.isCategoryRowVisible)
        fixture.panel.onCategorySelected?(.file)

        XCTAssertNil(fixture.panel.displayedCategoryChips.active)
        XCTAssertEqual(fixture.panel.listedResultIDs, all)
        XCTAssertEqual(fixture.panel.selectedResultID, all.first)

        // Control-Tab walks the chips and back to all results.
        var walked: [LauncherResultCategory?] = []
        for _ in 0...categories.count {
            fixture.panel.onCycleCategory?(true)
            walked.append(fixture.panel.displayedCategoryChips.active)
            XCTAssertEqual(fixture.panel.selectedResultID, fixture.panel.listedResultIDs.first)
        }
        XCTAssertEqual(walked, categories.map(Optional.some) + [nil])
        fixture.panel.onCycleCategory?(false)
        XCTAssertEqual(fixture.panel.displayedCategoryChips.active, categories.last)

        // Escape widens first; the next Escape closes the launcher as before.
        fixture.panel.onEscape?()
        XCTAssertNil(fixture.panel.displayedCategoryChips.active)
        XCTAssertEqual(fixture.panel.listedResultIDs, all)
        XCTAssertTrue(fixture.panel.isVisible)
        fixture.panel.onEscape?()
        XCTAssertFalse(fixture.panel.isVisible)

        // A filter survives more typing while its rows remain, and clearing the query clears it.
        fixture.panel.showForAutomatedTests()
        fixture.search("screen")
        try await fixture.waitFor { fixture.panel.displayedCategoryChips.categories.contains(.applications) }
        fixture.panel.onCategorySelected?(.applications)
        fixture.search("screen ")
        try await fixture.waitFor { fixture.panel.query == "screen " && fixture.panel.listedResultIDs.allSatisfy { $0.hasPrefix("app:") } }
        XCTAssertEqual(fixture.panel.displayedCategoryChips.active, .applications)
        fixture.search("")
        try await fixture.waitFor { fixture.panel.displayedCategoryChips == .none }
        fixture.search("screen")
        try await fixture.waitFor { fixture.panel.displayedCategoryChips.categories.contains(.applications) }
        XCTAssertNil(fixture.panel.displayedCategoryChips.active, "The filter is not remembered")

        // Entering Files drops the filter and the chips.
        fixture.panel.onCategorySelected?(.applications)
        fixture.search("f screen")
        XCTAssertEqual(fixture.panel.displayedCategoryChips, .none)
        fixture.panel.onCycleCategory?(true)
        XCTAssertEqual(fixture.panel.displayedCategoryChips, .none, "Files has no chips to cycle")
        fixture.panel.onEscape?()
        fixture.search("screen")
        try await fixture.waitFor { fixture.panel.displayedCategoryChips.categories.contains(.applications) }
        XCTAssertNil(fixture.panel.displayedCategoryChips.active)
    }

    func testCoordinatorShowsNoChipsInMinimal() async throws {
        let fixture = try CoordinatorFixture()
        defer { fixture.close() }
        fixture.preferences.appearance = .defaults(design: .minimal)
        fixture.coordinator.updatePreferences()
        fixture.panel.showForAutomatedTests()
        fixture.search("screen")
        try await fixture.waitFor { fixture.panel.listedResultIDs.contains { $0.hasPrefix("app:") } }
        XCTAssertEqual(fixture.panel.displayedCategoryChips, .none)
        let before = fixture.panel.listedResultIDs
        fixture.panel.onCycleCategory?(true)
        XCTAssertEqual(fixture.panel.listedResultIDs, before, "Nothing to cycle without chips")
    }

    func testCoordinatorWindowChipKeepsOnlyWindowActions() async throws {
        let fixture = try CoordinatorFixture()
        defer { fixture.close() }
        fixture.panel.showForAutomatedTests()
        fixture.search("window")
        try await fixture.waitFor { fixture.panel.listedResultIDs.contains { $0.hasPrefix("action:window.") } }
        XCTAssertEqual(fixture.panel.displayedCategoryChips.categories, Array(LauncherResultCategory.allCases))
        fixture.panel.onCategorySelected?(.windowManagement)
        let narrowed = fixture.panel.listedResultIDs
        XCTAssertFalse(narrowed.isEmpty)
        XCTAssertTrue(narrowed.allSatisfy { $0.hasPrefix("action:window.") })
        XCTAssertFalse(narrowed.contains { $0.contains("logout") || $0.contains("screensaver") })
        XCTAssertEqual(fixture.panel.displayedCategoryChips.active, .windowManagement)
        fixture.panel.onCategorySelected?(.file)
        XCTAssertEqual(fixture.panel.listedResultIDs, [])
        XCTAssertEqual(fixture.panel.displayedCategoryChips.active, .file)
        XCTAssertEqual(fixture.panel.displayedCategoryChips.categories, Array(LauncherResultCategory.allCases))
        XCTAssertTrue(fixture.panel.isCategoryRowVisible)
    }

    func testEmptyCategoryKeepsTheChipRow() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .liquidGlass))
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        controller.setMode(.main, initialQuery: "screen")
        controller.apply(LauncherPreviewFixture.standard.results, categoryChips: LauncherCategoryChips(
            categories: Array(LauncherResultCategory.allCases), active: nil))
        controller.apply([], categoryChips: LauncherCategoryChips(
            categories: Array(LauncherResultCategory.allCases), active: .file))
        XCTAssertEqual(controller.listedResultIDs, [])
        XCTAssertEqual(controller.displayedCategoryChips.active, .file)
        XCTAssertEqual(controller.displayedCategoryChips.categories, Array(LauncherResultCategory.allCases))
        XCTAssertTrue(controller.isCategoryRowVisible)
        XCTAssertFalse(controller.isResultViewportVisible)
        XCTAssertEqual(controller.inlineSuggestionText, "— No matches in File")
        XCTAssertEqual(
            controller.currentPanelHeight,
            theme.panelHeight(resultCount: 0, showsCategoryRow: true)
        )
        XCTAssertFalse(controller.isVisible, "This layout check must not acquire keyboard focus")

        controller.apply(LauncherPreviewFixture.standard.results, categoryChips: LauncherCategoryChips(
            categories: Array(LauncherResultCategory.allCases), active: nil))
        XCTAssertNil(controller.inlineSuggestionText, "Clearing the filter removes the empty-category message")
        XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: 3, showsCategoryRow: true))

        controller.setMode(.main, initialQuery: "")
        controller.apply([], categoryChips: .none)
        XCTAssertNil(controller.inlineSuggestionText)
        XCTAssertFalse(controller.isCategoryRowVisible)
        XCTAssertEqual(controller.currentPanelHeight, theme.searchHeight)
    }

    // MARK: - Helpers

    @MainActor private final class CoordinatorFixture {
        let suite = "BroccoliCategoryChipTests.\(UUID().uuidString)"
        let preferences: AppPreferences
        let panel: LauncherPanelController
        let coordinator: LauncherCoordinator

        init() throws {
            _ = NSApplication.shared
            preferences = AppPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
            panel = LauncherPanelController(expansionAnimationDuration: { 0 })
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            // No clipboard monitor: nothing here reads the clipboard key.
            coordinator = LauncherCoordinator(
                panel: panel, preferences: preferences,
                usageStore: UsageStore(fileURL: directory.appendingPathComponent("usage.json")),
                diagnosticsStore: DiagnosticsStore(fileURL: directory.appendingPathComponent("diagnostics.json")),
                windowManager: WindowManager()
            )
            coordinator.setApplications([CachedApplication(
                path: "/System/Applications/Utilities/Screen Sharing.app",
                bundleIdentifier: "com.apple.ScreenSharing", displayName: "Screen Sharing", modifiedAt: nil)])
            coordinator.setSystemSettings([SearchEntry(
                id: "setting:com.apple.ScreenSaver-Settings.extension", kind: .systemSetting,
                title: "Screen Saver", iconKey: "setting:com.apple.ScreenSaver-Settings.extension",
                target: .setting(route: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension"))])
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

    private func result(_ id: String, _ kind: SearchKind) -> RankedResult {
        RankedResult(entry: SearchEntry(id: id, kind: kind, title: id, target: .none), score: 0)
    }

    private func action(_ id: String, title: String) -> RankedResult {
        RankedResult(
            entry: SearchEntry(id: "action:\(id)", kind: .action, title: title, target: .action(id: id)),
            score: 0
        )
    }

    private func tabKey(_ flags: NSEvent.ModifierFlags, window: NSWindow? = nil) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0,
            context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false,
            keyCode: UInt16(kVK_Tab)))
    }

    private func rect(of view: NSView, in root: NSView) -> NSRect {
        let rect = (view.superview ?? view).convert(view.frame, to: root)
        let top = root.isFlipped ? rect.minY : root.bounds.height - rect.maxY
        return NSRect(x: rect.minX, y: top, width: rect.width, height: rect.height)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
