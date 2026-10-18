import AppKit
import Carbon.HIToolbox
import BroccoliCore
import XCTest
@testable import BroccoliApp
@MainActor final class LauncherCategoryChipTests: XCTestCase {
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
    func testPanelHeightAddsTheBandOnlyAboveRowsInLiquidGlass() {
        let glass = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        for count in 1...12 {
            XCTAssertEqual(glass.panelHeight(resultCount: count, showsCategoryRow: true)
                - glass.panelHeight(resultCount: count), 39, "\(count)")
            let height = glass.panelHeight(resultCount: count, showsCategoryRow: true)
            XCTAssertEqual(height, height.rounded(), "Window heights stay whole points")
        }
        XCTAssertEqual(glass.panelHeight(resultCount: 0, showsCategoryRow: true),
                       glass.searchHeight + LauncherLiquidGlassMetrics.categoryRowHeight,
                       "A category with no rows keeps the chip band")
        XCTAssertEqual(glass.panelHeight(resultCount: 3, showsCategoryRow: true), glass.searchHeight + 39 + glass.resultTopInset + 3 * (glass.rowHeight + glass.rowSpacing) + glass.resultBottomInset)
        XCTAssertEqual(glass.panelHeight(resultCount: 30, showsCategoryRow: true),
                       glass.searchHeight + 39 + glass.resultTopInset + CGFloat(glass.visibleResultCount) * (glass.rowHeight + glass.rowSpacing) + glass.resultBottomInset, "The viewport stays in complete rows")

        let minimal = LauncherThemeController().descriptor(for: .defaults(design: .minimal))
        XCTAssertFalse(minimal.showsCategoryChips)
        for count in 0...12 {
            XCTAssertEqual(minimal.panelHeight(resultCount: count, showsCategoryRow: true), minimal.panelHeight(resultCount: count))
        }
    }
    func testLivePanelRetainsTheBandForAnEmptyActiveCategory() {
        _ = NSApplication.shared
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        let preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        controller.applyAppearance(preferences)
        controller.setMode(.main, initialQuery: "example")
        let categories = Array(LauncherResultCategory.allCases)
        controller.apply([result("example", .application)],
                         categoryChips: LauncherCategoryChips(categories: categories, active: nil))
        XCTAssertTrue(controller.isCategoryRowVisible)
        controller.apply([], categoryChips: LauncherCategoryChips(categories: categories, active: .file))
        XCTAssertTrue(controller.isCategoryRowVisible)
        XCTAssertEqual(controller.displayedCategoryChips.active, .file)
        XCTAssertTrue(controller.listedResultIDs.isEmpty)
        let theme = LauncherThemeController().descriptor(for: preferences)
        XCTAssertEqual(controller.currentPanelHeight,
                       theme.panelHeight(resultCount: 0, showsCategoryRow: true))
        controller.setMode(.main)
        controller.apply([])
        XCTAssertFalse(controller.isCategoryRowVisible)
        XCTAssertTrue(controller.displayedCategoryChips.isEmpty)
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
