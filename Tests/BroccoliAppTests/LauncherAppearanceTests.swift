import AppKit
import BroccoliCore
import ServiceManagement
import SwiftUI
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherAppearanceTests: XCTestCase {
    func testThemeGeometryAtSupportedResultCounts() {
        _ = NSApplication.shared
        let controller = LauncherThemeController()

        for design in LauncherDesign.allCases {
            for visibleCount in [3, 7, 10] {
                var preferences = LauncherAppearancePreferences.defaults(design: design)
                preferences.visibleResultCount = visibleCount
                let descriptor = controller.descriptor(for: preferences)
                let viewportCount = descriptor.visibleResultCount
                XCTAssertEqual(
                    viewportCount,
                    LauncherThemeDescriptor.visibleResultCount(for: design, preference: visibleCount),
                    "\(design) preference \(visibleCount)"
                )

                for resultCount in 0...(visibleCount + 2) {
                    let displayedRows = min(resultCount, viewportCount)
                    let viewportHeight = CGFloat(displayedRows)
                        * (descriptor.rowHeight + descriptor.rowSpacing)
                    let documentHeight = CGFloat(resultCount)
                        * (descriptor.rowHeight + descriptor.rowSpacing)
                    let expectedHeight = descriptor.searchHeight
                        + (displayedRows > 0 ? descriptor.resultTopInset : 0)
                        + viewportHeight
                        + (displayedRows > 0 ? descriptor.resultBottomInset : 0)

                    XCTAssertEqual(
                        descriptor.panelHeight(resultCount: resultCount),
                        expectedHeight,
                        accuracy: 0.001,
                        "\(design) must size exactly to \(displayedRows) visible rows"
                    )
                    XCTAssertEqual(
                        descriptor.resultsViewportHeight(resultCount: resultCount),
                        viewportHeight,
                        accuracy: 0.001,
                        "\(design) viewport must follow Visible Results, not the full list"
                    )
                    XCTAssertEqual(
                        descriptor.resultsDocumentHeight(resultCount: resultCount),
                        documentHeight,
                        accuracy: 0.001
                    )
                    if resultCount <= viewportCount {
                        XCTAssertEqual(
                            descriptor.resultsViewportHeight(resultCount: resultCount),
                            descriptor.resultsDocumentHeight(resultCount: resultCount),
                            accuracy: 0.001,
                            "\(design) must not leave an empty table viewport"
                        )
                    } else {
                        XCTAssertGreaterThan(
                            descriptor.resultsDocumentHeight(resultCount: resultCount),
                            descriptor.resultsViewportHeight(resultCount: resultCount),
                            "\(design) must keep extra matches in a scrollable document"
                        )
                    }
                }
            }
        }
    }

    func testAppKitTableGeometryMatchesThemeWithoutScrollableOverflow() {
        _ = NSApplication.shared
        let controller = LauncherThemeController()

        for design in LauncherDesign.allCases {
            for count in [3, 7, 10] {
                var preferences = LauncherAppearancePreferences.defaults(design: design)
                preferences.visibleResultCount = count
                let descriptor = controller.descriptor(for: preferences)
                let rows = TableRows(count: count)
                let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 1_000))
                table.addTableColumn(NSTableColumn(identifier: .init("result")))
                table.headerView = nil
                table.style = .fullWidth
                table.rowSizeStyle = .custom
                table.usesAutomaticRowHeights = false
                table.rowHeight = descriptor.rowHeight
                table.intercellSpacing = NSSize(width: 0, height: descriptor.rowSpacing)
                table.dataSource = rows
                table.reloadData()

                let actualDocumentHeight = table.rect(ofRow: count - 1).maxY
                XCTAssertEqual(
                    actualDocumentHeight,
                    descriptor.resultsDocumentHeight(resultCount: count),
                    accuracy: 0.001,
                    "\(design) AppKit row geometry must match the document when it fills the viewport"
                )
                if count <= descriptor.visibleResultCount {
                    XCTAssertEqual(
                        actualDocumentHeight,
                        descriptor.resultsViewportHeight(resultCount: count),
                        accuracy: 0.001
                    )
                } else {
                    XCTAssertEqual(descriptor.visibleResultCount, LauncherThemeDescriptor.liquidGlassVisibleResultCap)
                    XCTAssertGreaterThan(
                        descriptor.resultsDocumentHeight(resultCount: count),
                        descriptor.resultsViewportHeight(resultCount: count),
                        "\(design) keeps matches past the Liquid Glass row cap in the document"
                    )
                }
            }
        }
    }

    func testOverflowResultsKeepAFixedViewportAndATallerDocument() {
        _ = NSApplication.shared
        let controller = LauncherThemeController()
        XCTAssertEqual(LauncherSearchLimits.resultSetCap, 50)
        XCTAssertGreaterThan(LauncherSearchLimits.resultSetCap, 10)

        for design in LauncherDesign.allCases {
            var preferences = LauncherAppearancePreferences.defaults(design: design)
            preferences.visibleResultCount = 3
            let descriptor = controller.descriptor(for: preferences)
            XCTAssertEqual(
                descriptor.panelHeight(resultCount: 12),
                descriptor.panelHeight(resultCount: 3),
                accuracy: 0.001,
                "\(design) window height must follow Visible Results, not the match count"
            )
            XCTAssertEqual(
                descriptor.resultsViewportHeight(resultCount: 12),
                descriptor.resultsViewportHeight(resultCount: 3),
                accuracy: 0.001
            )
            XCTAssertGreaterThan(
                descriptor.resultsDocumentHeight(resultCount: 12),
                descriptor.resultsViewportHeight(resultCount: 12)
            )
        }
    }

    func testSearchResultComposerHonorsTheResultSetCap() {
        let catalog = (0..<60).map { index in
            RankedResult(
                entry: SearchEntry(
                    id: "catalog:\(index)",
                    kind: .application,
                    title: "Catalog \(index)",
                    target: .none
                ),
                score: 1_000 - index
            )
        }
        let composed = LauncherMainSearchResultComposer.compose(
            catalogResults: catalog,
            calculatorEvaluation: .notExpression,
            hasVisibleQuery: true,
            noMatch: .inlineStatus,
            limit: LauncherSearchLimits.resultSetCap
        )
        XCTAssertEqual(composed.count, LauncherSearchLimits.resultSetCap)
        XCTAssertEqual(composed.first?.entry.id, "catalog:0")
        XCTAssertEqual(composed.last?.entry.id, "catalog:49")
    }

    func testLockedThemeGeometry() {
        _ = NSApplication.shared
        let controller = LauncherThemeController()
        let minimal = controller.descriptor(for: .defaults(design: .minimal))
        let glass = controller.descriptor(for: .defaults(design: .liquidGlass))

        XCTAssertEqual(minimal.width, 550)
        XCTAssertEqual(minimal.rowHeight, 50)
        XCTAssertEqual(minimal.searchHeight, 55)
        XCTAssertEqual(minimal.cornerRadius, 3)
        XCTAssertEqual(minimal.windowCornerMaskRadius, 3)
        XCTAssertEqual(glass.windowCornerMaskRadius, LauncherLiquidGlassMetrics.cornerRadius)
        XCTAssertEqual(minimal.searchFontSize, 32)
        XCTAssertEqual(minimal.searchMetrics.fontWeight, .light)
        XCTAssertEqual(minimal.searchHorizontalInset, 12)
        XCTAssertEqual(minimal.searchHorizontalInset, LauncherMinimalMetrics.contentHorizontalInset)
        XCTAssertEqual(LauncherMinimalMetrics.searchCaretHeight, 37.6875, accuracy: 0.001)
        XCTAssertEqual(LauncherMinimalMetrics.searchCaretMargin, 8.5)
        XCTAssertEqual(minimal.searchLeadingInset, 9.5)
        XCTAssertTrue(minimal.searchMetrics.centersCaret)
        XCTAssertFalse(glass.searchMetrics.centersCaret)
        // The magnifier's side sits two points further in than the clear button's side.
        XCTAssertEqual(glass.searchLeadingInset, 22)
        XCTAssertEqual(glass.searchHorizontalInset, 20)
        XCTAssertEqual(glass.searchLeadingInset, LauncherLiquidGlassMetrics.searchLeadingInset)
        // Liquid Glass lifts its search chrome one point above the bar's center; Minimal does not.
        XCTAssertEqual(LauncherLiquidGlassMetrics.searchOpticalLift, 1)
        XCTAssertEqual(glass.searchCenterY, glass.searchHeight / 2 - 1)
        XCTAssertEqual(glass.searchCenterY, 27.5)
        XCTAssertEqual(minimal.searchCenterY, minimal.searchHeight / 2)
        XCTAssertEqual(minimal.searchCenterY, 27.5)
        XCTAssertEqual(LauncherLiquidGlassMetrics.searchSymbolTextGap, 20)
        XCTAssertEqual(LauncherLiquidGlassMetrics.searchTextHorizontalOffset, -6.5)
        XCTAssertEqual(LauncherMinimalMetrics.searchLineHeight, 38)
        XCTAssertEqual(minimal.searchVerticalInset, 8.5)
        XCTAssertEqual(minimal.searchHeight - minimal.searchVerticalInset * 2, 38)
        XCTAssertEqual(minimal.surface, minimal.isDark ? .blurredFill : .ultraThick)
        XCTAssertTrue(minimal.hasShadow)
        XCTAssertTrue(minimal.showsHeaderSeparator)
        XCTAssertEqual(minimal.resultSelectionCornerRadius, 0)
        XCTAssertEqual(minimal.resultHorizontalInset, 0)
        XCTAssertFalse(minimal.shouldShowHeaderSeparator(hasResults: true, selectedRow: 0))
        XCTAssertTrue(minimal.shouldShowHeaderSeparator(hasResults: true, selectedRow: 1))
        XCTAssertFalse(minimal.shouldShowHeaderSeparator(hasResults: false, selectedRow: 0))
        XCTAssertEqual(minimal.resultTableStyle, .fullWidth)
        XCTAssertEqual(glass.width, 640)
        XCTAssertEqual(glass.searchHeight, 57)
        XCTAssertEqual(glass.cornerRadius, 27.5)
        XCTAssertEqual(LauncherLiquidGlassMetrics.scale, 0.76, accuracy: 0.000001)
        XCTAssertEqual(glass.searchVerticalInset, 12.16, accuracy: 0.000001)
        XCTAssertEqual(glass.searchControlVerticalInset, 4.16, accuracy: 0.000001)
        XCTAssertEqual(glass.headerSeparatorTopInset, 56)
        XCTAssertEqual(glass.headerSeparatorLeadingInset, 20)
        XCTAssertEqual(glass.headerSeparatorTrailingInset, 20)
        // The one-point rule occupies the bar's last point.
        XCTAssertLessThanOrEqual(
            glass.headerSeparatorTopInset + glass.headerSeparatorThickness,
            glass.searchHeight
        )
        XCTAssertGreaterThan(glass.headerSeparatorTopInset, glass.searchHeight - 2)
        XCTAssertEqual(
            glass.searchFontSize,
            LauncherLiquidGlassMetrics.searchFontSize,
            accuracy: 0.001
        )
        XCTAssertEqual(
            glass.searchHorizontalInset,
            LauncherLiquidGlassMetrics.searchHorizontalInset,
            accuracy: 0.001
        )
        XCTAssertEqual(
            glass.searchVerticalInset,
            LauncherLiquidGlassMetrics.searchVerticalInset,
            accuracy: 0.001
        )
        XCTAssertEqual(
            glass.searchHeight - glass.searchVerticalInset * 2,
            43 * LauncherLiquidGlassMetrics.scale,
            accuracy: 0.001
        )
        XCTAssertEqual(
            LauncherLiquidGlassSurfaceView.cornerRadius,
            LauncherLiquidGlassMetrics.cornerRadius,
            accuracy: 0.001
        )
        XCTAssertEqual(glass.rowHeight, 56)
        XCTAssertEqual(glass.searchHeight, 57)
        XCTAssertEqual(glass.resultTopInset, LauncherLiquidGlassMetrics.resultTopInset)
        XCTAssertEqual(glass.resultBottomInset, LauncherLiquidGlassMetrics.resultBottomInset)
        XCTAssertEqual(
            glass.panelHeight(resultCount: 1),
            glass.searchHeight + glass.rowHeight
                + LauncherLiquidGlassMetrics.resultTopInset
                + LauncherLiquidGlassMetrics.resultBottomInset
        )
        XCTAssertGreaterThan(
            glass.searchHeight + glass.resultTopInset,
            glass.headerSeparatorTopInset + glass.headerSeparatorLayoutHeight
        )
        XCTAssertEqual(glass.rowSpacing, 0)
        XCTAssertEqual(glass.cornerRadius, 27.5)
        XCTAssertTrue(glass.hasShadow)
        XCTAssertTrue(glass.showsHeaderSeparator)
        XCTAssertEqual(glass.resultSelectionCornerRadius, 18)
        XCTAssertEqual(glass.resultTableStyle, .fullWidth)
        XCTAssertEqual(minimal.resultSelectionVerticalInset, 0)
        for descriptor in [minimal, glass] {
            XCTAssertEqual(
                descriptor.searchMetrics.emptyInsertionPointLeadingGap,
                LauncherSearchMetrics.sharedEmptyInsertionPointLeadingGap
            )
        }
    }

    /// The caret and the query share one leading line, result icons and titles keep their
    /// own, and the shortcuts and clear button end the same distance from the right edge.
    /// Measured from rendered ink.
    func testMinimalQueryRowsAndTrailingControlsKeepTheirLines() throws {
        _ = NSApplication.shared
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        preferences.mode = .dark
        let theme = LauncherThemeController().descriptor(for: preferences)
        let queryLine = LauncherMinimalMetrics.searchLeadingInset
        let iconEdge = LauncherMinimalMetrics.resultIconLeadingInset
        let inset = LauncherMinimalMetrics.contentHorizontalInset
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(preferences, force: true)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let content = try XCTUnwrap(window.contentView)

        func searchField(in view: NSView) -> LauncherNativeSearchField? {
            if let field = view as? LauncherNativeSearchField { return field }
            for child in view.subviews {
                if let field = searchField(in: child) { return field }
            }
            return nil
        }
        let field = try XCTUnwrap(searchField(in: content))

        /// The insertion line's rectangle in window coordinates. The caret is drawn from its top.
        func caretRect() throws -> NSRect {
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            var actualRange = NSRange()
            let rect = editor.firstRect(
                forCharacterRange: NSRange(location: 0, length: 0),
                actualRange: &actualRange
            )
            return window.convertFromScreen(rect)
        }
        func caretX() throws -> CGFloat { try caretRect().minX }

        /// Leading ink and trailing gap, in points, for a horizontal band of the panel.
        func inkEdges(top: CGFloat, height: CGFloat) throws -> (leading: CGFloat, trailingGap: CGFloat) {
            content.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / content.bounds.width
            var minX = Int.max
            var maxX = Int.min
            for y in Int(top * scale)..<Int((top + height) * scale) {
                for x in 0..<rep.pixelsWide {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          max(color.redComponent, color.greenComponent, color.blueComponent) > 20 / 255
                    else { continue }
                    minX = min(minX, x)
                    maxX = max(maxX, x + 1)
                }
            }
            XCTAssertLessThan(minX, maxX, "No ink in the measured band")
            return (CGFloat(minX) / scale, content.bounds.width - CGFloat(maxX) / scale)
        }

        controller.setMode(.main, initialQuery: "")
        controller.apply(LauncherPreviewFixture.standard.results)
        XCTAssertEqual(try caretX(), queryLine, accuracy: 0.5, "Empty caret")

        // One margin on the left, above, and below the caret. The field rounds its editor to
        // device pixels, so top and bottom may differ by less than one pixel.
        let caret = try caretRect()
        let barTop = content.bounds.maxY
        let margin = LauncherMinimalMetrics.searchCaretMargin
        let leftGap = caret.minX - LauncherMinimalMetrics.insertionPointWidth / 2
        let topGap = barTop - caret.maxY
        let bottomGap = caret.maxY - LauncherMinimalMetrics.searchCaretHeight - (barTop - theme.searchHeight)
        XCTAssertEqual(leftGap, margin, accuracy: 0.01, "Left of the caret")
        XCTAssertEqual(topGap, margin, accuracy: 0.01, "Above the caret")
        XCTAssertLessThan(abs(bottomGap - topGap), 1 / window.backingScaleFactor, "Below the caret")

        controller.setMode(.main, initialQuery: "Screen")
        controller.apply(LauncherPreviewFixture.standard.results)
        XCTAssertEqual(try caretX(), queryLine, accuracy: 0.5, "Typing must not move the caret")
        let search = try inkEdges(top: 2, height: theme.searchHeight - 4)
        XCTAssertEqual(search.leading, queryLine, accuracy: 0.75, "Typed query")
        XCTAssertEqual(search.trailingGap, inset, accuracy: 0.5, "Clear button")

        // The third fixture row is an action, drawn on the shared symbol plate.
        let actionRowTop = theme.searchHeight + theme.rowHeight * 2
        let row = try inkEdges(top: actionRowTop + 2, height: theme.rowHeight - 4)
        XCTAssertEqual(row.leading, iconEdge, accuracy: 0.5, "Result icon plate")
        XCTAssertEqual(row.trailingGap, inset, accuracy: 0.75, "Shortcut")

        // Selecting the typed text highlights from the icons' edge.
        controller.setMode(.main, initialQuery: "finder")
        controller.apply(LauncherPreviewFixture.standard.results)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        var selectedRange = NSRange()
        let selection = window.convertFromScreen(editor.firstRect(
            forCharacterRange: NSRange(location: 0, length: 6),
            actualRange: &selectedRange
        ))
        XCTAssertEqual(selection.minX, iconEdge, accuracy: 0.01, "Text selection and icon edge")
        XCTAssertEqual(selection.minX, row.leading, accuracy: 0.5, "Text selection and rendered icon plate")

        func resultRows(in view: NSView) -> [ResultRowView] {
            if let row = view as? ResultRowView { return [row] }
            return view.subviews.flatMap(resultRows(in:))
        }
        let firstRow = try XCTUnwrap(resultRows(in: content).first)
        let title = try XCTUnwrap(firstRow.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(
            content.convert(title.alignmentRect(forFrame: title.frame), from: firstRow).minX,
            LauncherMinimalMetrics.resultTextLeadingInset,
            accuracy: 0.5,
            "Result title"
        )
    }

    func testEveryThemeUsesItsRequestedMagnifierWithEqualHorizontalSpacing() {
        _ = NSApplication.shared
        let controller = LauncherThemeController()

        for design in LauncherDesign.allCases {
            let descriptor = controller.descriptor(for: .defaults(design: design))
            let fieldHeight = descriptor.searchHeight
                - descriptor.searchControlVerticalInset * 2
            let geometry = LauncherSearchGeometry(
                bounds: NSRect(
                    x: 0,
                    y: 0,
                    width: descriptor.width - descriptor.searchLeadingInset
                        - descriptor.searchHorizontalInset,
                    height: fieldHeight
                ),
                metrics: descriptor.searchMetrics
            )
            let shellToIcon = descriptor.searchLeadingInset
                + geometry.searchButtonRect.minX
            let iconToQuery = geometry.searchTextRect.minX
                - geometry.searchButtonRect.maxX

            let expectedSymbolSize = design == .liquidGlass
                ? LauncherLiquidGlassMetrics.searchSymbolSize
                : 0
            let expectedSymbolPointSize = design == .liquidGlass
                ? LauncherLiquidGlassMetrics.searchSymbolPointSize
                : 0
            XCTAssertEqual(
                descriptor.searchMetrics.symbolSize,
                expectedSymbolSize,
                accuracy: 0.001,
                "\(design.title) magnifier canvas must match its optical contract"
            )
            XCTAssertEqual(
                descriptor.searchMetrics.symbolPointSize,
                expectedSymbolPointSize,
                accuracy: 0.001,
                "\(design.title) magnifier point size must match its optical contract"
            )
            if descriptor.searchMetrics.symbolSize > 0 {
                XCTAssertEqual(
                    shellToIcon,
                    LauncherLiquidGlassMetrics.searchLeadingInset,
                    accuracy: 0.001,
                    "\(design.title) magnifier starts on its own leading inset"
                )
                XCTAssertEqual(
                    descriptor.searchMetrics.symbolTextGap,
                    LauncherLiquidGlassMetrics.searchSymbolTextGap,
                    accuracy: 0.001,
                    "\(design.title) must retain the requested nominal spacing"
                )
                XCTAssertEqual(
                    iconToQuery,
                    descriptor.searchMetrics.symbolTextGap
                        + descriptor.searchMetrics.textLeadingCompensation,
                    accuracy: 0.001,
                    "\(design.title) must apply only its requested text correction"
                )
            } else {
                XCTAssertEqual(
                    geometry.searchTextRect.minX,
                    LauncherMinimalMetrics.queryLeadingInset,
                    accuracy: 0.001
                )
                XCTAssertEqual(
                    descriptor.searchHorizontalInset,
                    LauncherMinimalMetrics.contentHorizontalInset,
                    accuracy: 0.001
                )
            }
        }
    }

    func testEveryThemeRendersTheExpectedGapAfterItsTextCorrection() throws {
        _ = NSApplication.shared
        let controller = LauncherThemeController()

        for design in LauncherDesign.allCases {
            var preferences = LauncherAppearancePreferences.defaults(design: design)
            preferences.mode = .dark
            let descriptor = controller.descriptor(for: preferences)
            let window = BroccoliAppTestWindows.window(
                size: NSSize(width: descriptor.width, height: descriptor.searchHeight)
            )
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = .black
            let field = LauncherNativeSearchField(frame: NSRect(
                x: descriptor.searchLeadingInset,
                y: descriptor.searchControlVerticalInset,
                width: descriptor.width - descriptor.searchLeadingInset
                    - descriptor.searchHorizontalInset,
                height: descriptor.searchHeight - descriptor.searchControlVerticalInset * 2
            ))
            LauncherNativeSearchFieldStyle.apply(
                to: field,
                metrics: descriptor.searchMetrics,
                iconColor: descriptor.searchIconColor
            )
            field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
                "Search Broccoli",
                metrics: descriptor.searchMetrics,
                color: descriptor.searchTextColor
            ))
            window.contentView?.addSubview(field)
            window.makeKeyAndOrderFront(nil)
            XCTAssertTrue(window.makeFirstResponder(field))
            field.configureCurrentFieldEditor()
            (field.currentEditor() as? NSTextView)?.insertionPointColor = .clear
            window.displayIfNeeded()
            let content = try XCTUnwrap(window.contentView)
            let bitmap = try XCTUnwrap(
                content.bitmapImageRepForCachingDisplay(in: content.bounds)
            )
            content.cacheDisplay(in: content.bounds, to: bitmap)
            // Scan the full height. The bitmap's pixel origin is the top, while these
            // converted frames use the content view's bottom origin, so a control that
            // is not centered in the window would otherwise be measured in the wrong band.
            let textFrame = content.convert(field.searchTextBounds, from: field)
            let textProbe = NSRect(
                x: textFrame.minX,
                y: 0,
                width: textFrame.width,
                height: content.bounds.height
            )
            let textInk = try XCTUnwrap(
                brightInkBounds(in: bitmap, constrainedTo: textProbe)
            )
            if descriptor.searchMetrics.symbolSize > 0 {
                let iconFrame = content.convert(field.searchButtonBounds, from: field)
                let iconProbe = NSRect(
                    x: iconFrame.minX,
                    y: 0,
                    width: iconFrame.width,
                    height: content.bounds.height
                )
                let iconInk = try XCTUnwrap(
                    brightInkBounds(in: bitmap, constrainedTo: iconProbe)
                )
                // The magnifier's and the first letter's transparent side bearings add three
                // points to the gap between their drawing boxes.
                let canvasGap = descriptor.searchMetrics.symbolTextGap
                    + descriptor.searchMetrics.textLeadingCompensation
                XCTAssertEqual(
                    textInk.minX - iconInk.maxX,
                    canvasGap + 3,
                    accuracy: 0.25,
                    "\(design.title) must preserve its measured text correction"
                )
            } else {
                XCTAssertNil((field.cell as? NSSearchFieldCell)?.searchButtonCell?.image)
                XCTAssertEqual(field.searchButtonBounds.width, 0, accuracy: 0.001)
            }
            window.orderOut(nil)
        }
    }

    func testLiquidGlassGeometryAndOpticalOverrides() throws {
        _ = NSApplication.shared
        let controller = LauncherThemeController()
        var lightPreferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        lightPreferences.mode = .light
        var darkPreferences = lightPreferences
        darkPreferences.mode = .dark

        let light = controller.descriptor(
            for: lightPreferences,
            reducedTransparency: false,
            increasedContrast: false
        )
        let dark = controller.descriptor(
            for: darkPreferences,
            reducedTransparency: false,
            increasedContrast: false
        )

        if #available(macOS 26, *) {
            XCTAssertEqual(light.surface, .glass)
            XCTAssertEqual(dark.surface, .glass)
        }

        XCTAssertEqual(LauncherLiquidGlassMetrics.figmaSearchHeight, 75)

        for descriptor in [light, dark] {
            XCTAssertEqual(descriptor.width, 640)
            XCTAssertEqual(descriptor.searchHeight, 57)
            XCTAssertEqual(
                descriptor.searchFontSize,
                26,
                accuracy: 0.001
            )
            XCTAssertEqual(
                descriptor.searchHorizontalInset,
                20,
                accuracy: 0.001
            )
            XCTAssertEqual(descriptor.searchLeadingInset, 22, accuracy: 0.001)
            XCTAssertEqual(descriptor.searchCenterY, 27.5, accuracy: 0.001)
            XCTAssertEqual(
                descriptor.searchVerticalInset,
                16 * LauncherLiquidGlassMetrics.scale,
                accuracy: 0.001
            )
            XCTAssertEqual(
                descriptor.searchMetrics.symbolSize,
                LauncherLiquidGlassMetrics.searchSymbolSize,
                accuracy: 0.001
            )
            XCTAssertEqual(
                descriptor.searchMetrics.symbolPointSize,
                LauncherLiquidGlassMetrics.searchSymbolPointSize,
                accuracy: 0.001
            )
            XCTAssertEqual(descriptor.searchMetrics.emptyInsertionPointLeadingGap, 1.5)
            XCTAssertTrue(descriptor.showsHeaderSeparator)
            // The reference interface's rule: 56 points below the top edge and 20 points from each side.
            XCTAssertEqual(descriptor.headerSeparatorTopInset, 56)
            XCTAssertEqual(descriptor.headerSeparatorLeadingInset, 20)
            XCTAssertEqual(descriptor.headerSeparatorTrailingInset, 20)
            XCTAssertEqual(descriptor.headerSeparatorThickness, 1)
            XCTAssertEqual(
                descriptor.headerSeparatorAngleDegrees,
                0,
                accuracy: 0.000001
            )
        }

        let fieldHeight = light.searchHeight - light.searchControlVerticalInset * 2
        let geometry = LauncherSearchGeometry(
            bounds: NSRect(
                x: 0,
                y: 0,
                width: light.width - light.searchLeadingInset - light.searchHorizontalInset,
                height: fieldHeight
            ),
            metrics: light.searchMetrics
        )
        XCTAssertEqual(
            light.searchLeadingInset + geometry.searchButtonRect.minX,
            22,
            accuracy: 0.001
        )
        XCTAssertEqual(
            light.searchLeadingInset + geometry.searchTextRect.minX,
            light.searchLeadingInset
                + light.searchMetrics.symbolSize
                + light.searchMetrics.symbolTextGap
                + light.searchMetrics.textLeadingCompensation,
            accuracy: 0.001
        )
        XCTAssertEqual(
            geometry.searchTextRect.minX - geometry.searchButtonRect.maxX,
            13.5,
            accuracy: 0.001
        )
        XCTAssertEqual(
            light.searchLeadingInset + geometry.cancelButtonRect.maxX,
            light.width - light.searchHorizontalInset - light.searchMetrics.cancelTrailingInset,
            accuracy: 0.001,
            "The clear button keeps its trailing inset when the magnifier moves in"
        )
        XCTAssertEqual(
            geometry.searchButtonRect.midY,
            geometry.bounds.midY + LauncherLiquidGlassMetrics.searchSymbolVerticalOffset,
            accuracy: 0.001,
            "The magnifier drops from the line-box center to the lowercase optical center"
        )
        XCTAssertGreaterThanOrEqual(geometry.searchButtonRect.minY, 0)
        XCTAssertLessThanOrEqual(geometry.searchButtonRect.maxY, fieldHeight)
        XCTAssertEqual(geometry.searchTextRect.midY, geometry.bounds.midY, accuracy: 0.001)
        XCTAssertLessThan(geometry.searchTextRect.minY, geometry.searchTextRect.maxY)
        XCTAssertGreaterThanOrEqual(geometry.searchTextRect.minY, 0)
        XCTAssertLessThanOrEqual(geometry.searchTextRect.maxY, fieldHeight)
        XCTAssertEqual(light.searchMetrics.symbolDrawingScale, 1)
        XCTAssertEqual(light.searchMetrics.symbolDrawingVerticalScale, 1)
        XCTAssertEqual(
            light.cornerRadius,
            LauncherLiquidGlassMetrics.cornerRadius,
            accuracy: 0.001
        )

        for descriptor in [light, dark] {
            if descriptor.isDark {
                // Opaque neutral lifts added to the glass (plus-lighter), so the wallpaper
                // supplies the hue. The whole field, typed query and caret included, blends.
                XCTAssertEqual(descriptor.searchFieldInkBlend, .plusLighter)
                XCTAssertEqual(descriptor.searchAccessoryInkBlend, .plusLighter)
                XCTAssertEqual(descriptor.headerSeparatorInkBlend, .plusLighter)
                XCTAssertEqual(LauncherLiquidGlassMetrics.darkInkLift, 0.49)
                let ink = LauncherLiquidGlassMetrics.darkInkLift
                let query = LauncherLiquidGlassMetrics.darkQueryLift
                let rule = LauncherLiquidGlassMetrics.darkRuleLift
                assertColor(descriptor.searchIconColor, red: ink, green: ink, blue: ink, alpha: 1)
                assertColor(descriptor.searchTextColor, red: query, green: query, blue: query, alpha: 1)
                assertColor(descriptor.headerSeparatorColor, red: rule, green: rule, blue: rule, alpha: 1)
                // The reference interface's placeholder ink stops at a neutral 242 over bright glass.
                XCTAssertEqual(LauncherLiquidGlassMetrics.darkInkCeiling, 242.0 / 255)
                let ceiling = try XCTUnwrap(descriptor.searchAccessoryInkCeiling)
                assertColor(ceiling, red: 242.0 / 255, green: 242.0 / 255, blue: 242.0 / 255, alpha: 1)
            } else {
                // Black subtracted from the glass (plus-darker) for the whole field. The
                // placeholder, magnifier, and clear button are lighter than the typed query.
                XCTAssertEqual(descriptor.searchFieldInkBlend, .plusDarker)
                XCTAssertEqual(descriptor.searchAccessoryInkBlend, .plusDarker)
                XCTAssertNil(descriptor.headerSeparatorInkBlend)
                XCTAssertNil(descriptor.searchAccessoryInkCeiling)
                XCTAssertEqual(LauncherLiquidGlassMetrics.lightInkOpacity, 0.485)
                XCTAssertEqual(LauncherLiquidGlassMetrics.lightQueryOpacity, 0.70)
                XCTAssertEqual(LauncherLiquidGlassMetrics.lightRuleOpacity, 0.125)
                assertColor(descriptor.searchIconColor, red: 0, green: 0, blue: 0, alpha: 0.485)
                assertColor(descriptor.searchTextColor, red: 0, green: 0, blue: 0, alpha: 0.70)
                assertColor(descriptor.headerSeparatorColor, red: 0, green: 0, blue: 0, alpha: 0.125)
            }
            XCTAssertEqual(descriptor.searchPlaceholderColor, descriptor.searchIconColor)
            XCTAssertEqual(descriptor.headerSeparatorAngleDegrees, 0)
        }
    }

    func testMinimalFigmaContractAcrossLightDarkAndReducedTransparency() {
        _ = NSApplication.shared
        let controller = LauncherThemeController()
        var lightPreferences = LauncherAppearancePreferences.defaults(design: .minimal)
        lightPreferences.mode = .light
        var darkPreferences = lightPreferences
        darkPreferences.mode = .dark

        let light = controller.descriptor(
            for: lightPreferences,
            reducedTransparency: false,
            increasedContrast: false
        )
        let dark = controller.descriptor(
            for: darkPreferences,
            reducedTransparency: false,
            increasedContrast: false
        )
        let reducedLight = controller.descriptor(
            for: lightPreferences,
            reducedTransparency: true,
            increasedContrast: false
        )
        let reducedDark = controller.descriptor(
            for: darkPreferences,
            reducedTransparency: true,
            increasedContrast: false
        )

        for descriptor in [light, dark, reducedLight, reducedDark] {
            XCTAssertEqual(descriptor.width, 550)
            XCTAssertEqual(descriptor.cornerRadius, 3)
            XCTAssertEqual(descriptor.searchHeight, 55)
            XCTAssertEqual(descriptor.rowHeight, 50)
            XCTAssertEqual(descriptor.searchFontSize, 32)
            XCTAssertEqual(descriptor.searchHorizontalInset, 12)
            XCTAssertEqual(descriptor.searchVerticalInset, 8.5)
            XCTAssertEqual(descriptor.searchHeight - descriptor.searchVerticalInset * 2, 38)
            XCTAssertEqual(
                descriptor.searchHeight - descriptor.searchControlVerticalInset * 2,
                46
            )
            XCTAssertTrue(descriptor.hasShadow)
            XCTAssertTrue(descriptor.showsHeaderSeparator)
            XCTAssertEqual(descriptor.searchMetrics.fontSize, 32)
            XCTAssertEqual(descriptor.searchMetrics.fontWeight, .light)
            XCTAssertEqual(descriptor.searchMetrics.font, NSFont.systemFont(ofSize: 32, weight: .light))
            XCTAssertEqual(descriptor.searchMetrics.symbolSize, 0)
            XCTAssertEqual(descriptor.searchMetrics.symbolPointSize, 0)
            XCTAssertEqual(descriptor.searchMetrics.symbolTextGap, 20)
            XCTAssertEqual(descriptor.searchMetrics.textLeadingCompensation, -10)
            XCTAssertEqual(descriptor.searchMetrics.queryLeadingInset, 2.5)
            XCTAssertEqual(
                LauncherMinimalMetrics.queryLeadingInset,
                LauncherMinimalMetrics.queryOriginCorrection
            )
            XCTAssertEqual(descriptor.searchMetrics.cancelTrailingInset, 0)
            XCTAssertEqual(
                descriptor.searchMetrics.emptyInsertionPointLeadingGap,
                LauncherSearchMetrics.sharedEmptyInsertionPointLeadingGap
            )
            XCTAssertEqual(descriptor.searchMetrics.symbolDrawingScale, 1.08)
            XCTAssertEqual(descriptor.searchMetrics.symbolDrawingVerticalScale, 1.10)
            XCTAssertEqual(descriptor.rowHeight, 50)
            XCTAssertEqual(descriptor.resultHorizontalInset, 0)
            XCTAssertEqual(descriptor.resultSelectionCornerRadius, 0)
            XCTAssertEqual(descriptor.resultTopInset, 0)
            XCTAssertEqual(descriptor.resultBottomInset, 0)
            XCTAssertEqual(descriptor.rowSpacing, 0)
        }

        XCTAssertFalse(light.isDark)
        XCTAssertTrue(dark.isDark)
        XCTAssertEqual(light.surface, .ultraThick)
        XCTAssertNil(light.surfaceFill)
        XCTAssertEqual(light.windowBackdropBlurRadius, 0)
        XCTAssertEqual(dark.surface, .blurredFill)
        XCTAssertEqual(dark.backgroundColor, LauncherMinimalMetrics.darkBlurredBackground)
        XCTAssertEqual(dark.surfaceFill, LauncherMinimalMetrics.darkBlurredBackground)
        XCTAssertEqual(dark.windowBackdropBlurRadius, 15)
        assertColor(dark.backgroundColor, red: 0, green: 0, blue: 0, alpha: 216.0 / 255)
        XCTAssertEqual(reducedLight.surface, .opaque)
        XCTAssertEqual(reducedDark.surface, .opaque)
        XCTAssertEqual(reducedDark.windowBackdropBlurRadius, 0)
        let contrastedDarkSurface = controller.descriptor(
            for: darkPreferences,
            reducedTransparency: false,
            increasedContrast: true
        )
        XCTAssertEqual(contrastedDarkSurface.surface, .opaque)
        XCTAssertEqual(contrastedDarkSurface.backgroundColor, LauncherMinimalMetrics.darkOpaqueBackground)
        XCTAssertEqual(contrastedDarkSurface.windowBackdropBlurRadius, 0)
        assertSameGeometry(light, reducedLight, design: .minimal)
        assertSameGeometry(dark, reducedDark, design: .minimal)

        XCTAssertEqual(LauncherMinimalMaterialSurfaceView.lightTintOpacity, 0.60)
        XCTAssertEqual(LauncherMinimalMetrics.separatorTopInset, 54)
        XCTAssertEqual(LauncherMinimalMetrics.contentHorizontalInset, 12)
        XCTAssertEqual(LauncherMinimalMetrics.separatorLeadingInset, 12)
        XCTAssertEqual(LauncherMinimalMetrics.separatorTrailingInset, 12)
        XCTAssertEqual(LauncherMinimalMetrics.separatorThickness, 1)
        XCTAssertEqual(LauncherMinimalMetrics.resultNativeIconSize, 35)
        XCTAssertEqual(LauncherMinimalMetrics.resultNativeIconOpticalSize, 35)
        XCTAssertEqual(
            LauncherMinimalMetrics.resultTemplatePointSize,
            LauncherMinimalMetrics.resultNativeIconOpticalSize
        )
        XCTAssertEqual(LauncherMinimalMetrics.resultTitleFontSize, 18)
        XCTAssertEqual(LauncherMinimalMetrics.resultSubtitleFontSize, 12)
        XCTAssertEqual(LauncherMinimalMetrics.resultIconBody, 34)
        XCTAssertEqual(LauncherMinimalMetrics.resultIconLeadingInset, 9.5)
        XCTAssertEqual(LauncherMinimalMetrics.resultIconLeadingInset, LauncherMinimalMetrics.searchLeadingInset)
        XCTAssertEqual(LauncherMinimalMetrics.resultTextLeadingInset, 51.5)
        XCTAssertEqual(LauncherMinimalMetrics.resultShortcutFontSize, 16)
        XCTAssertEqual(LauncherMinimalMetrics.resultShortcutFontWeight, .regular)
        XCTAssertEqual(LauncherMinimalMetrics.resultTableHorizontalInset, 6)
        XCTAssertEqual(
            light.width
                - LauncherMinimalMetrics.separatorLeadingInset
                - LauncherMinimalMetrics.separatorTrailingInset,
            526
        )

        let searchGeometry = LauncherSearchGeometry(
            bounds: NSRect(
                x: 0,
                y: 0,
                width: 500,
                height: light.searchHeight - light.searchControlVerticalInset * 2
            ),
            metrics: light.searchMetrics
        )
        XCTAssertEqual(light.searchControlVerticalInset, 4.5)
        let expectedButtonRect = NSRect(
            x: 0,
            y: 23,
            width: 0,
            height: 0
        )
        let caretHeight = LauncherMinimalMetrics.searchCaretHeight
        XCTAssertEqual(searchGeometry.searchButtonRect.minX, expectedButtonRect.minX, accuracy: 0.001)
        XCTAssertEqual(searchGeometry.searchButtonRect.minY, expectedButtonRect.minY, accuracy: 0.001)
        XCTAssertEqual(searchGeometry.searchButtonRect.width, expectedButtonRect.width, accuracy: 0.001)
        XCTAssertEqual(searchGeometry.searchButtonRect.height, expectedButtonRect.height, accuracy: 0.001)
        XCTAssertEqual(searchGeometry.searchTextRect.minX, LauncherMinimalMetrics.queryLeadingInset)
        XCTAssertEqual(searchGeometry.searchButtonRect.midY, searchGeometry.bounds.midY)
        XCTAssertEqual(
            searchGeometry.searchTextRect.minY + caretHeight / 2,
            searchGeometry.bounds.midY,
            accuracy: 0.25,
            "The caret, drawn from the top of the line box, is centered to the nearest pixel"
        )
        XCTAssertEqual(
            light.searchLeadingInset + searchGeometry.searchButtonRect.minX,
            LauncherMinimalMetrics.searchLeadingInset,
            "The query field begins on the caret's line"
        )
        XCTAssertEqual(
            light.searchControlVerticalInset + searchGeometry.searchButtonRect.minY,
            light.searchHeight
                - light.searchControlVerticalInset
                - searchGeometry.searchButtonRect.maxY,
            accuracy: 0.001,
            "The compact magnifier is automatically centered inside the header"
        )
        XCTAssertEqual(
            light.searchLeadingInset + searchGeometry.searchTextRect.minX,
            LauncherMinimalMetrics.searchLeadingInset + LauncherMinimalMetrics.queryLeadingInset,
            accuracy: 0.001,
            "The compact query includes only the field-frame correction"
        )
        XCTAssertEqual(
            light.searchVerticalInset,
            8.5,
            "The compact search control keeps an even vertical shell inset"
        )
        XCTAssertEqual(
            light.searchLeadingInset + searchGeometry.searchTextRect.minX,
            12,
            "The native cell and compact optical grid share one query origin"
        )
        let caretTopGap = light.searchControlVerticalInset + searchGeometry.searchTextRect.minY
        let caretBottomGap = light.searchHeight
            - light.searchControlVerticalInset
            - searchGeometry.searchTextRect.minY
            - caretHeight
        XCTAssertEqual(caretTopGap, LauncherMinimalMetrics.searchCaretMargin, "Above the caret")
        XCTAssertLessThan(abs(caretBottomGap - caretTopGap), 0.5, "Below the caret, within one pixel")

        assertColor(light.searchTextColor, red: 0, green: 0, blue: 0, alpha: 1)
        assertColor(light.searchIconColor, red: 0, green: 0, blue: 0, alpha: 0.85)
        assertColor(light.headerSeparatorColor, red: 0, green: 0, blue: 0, alpha: 0.25)
        assertColor(dark.searchTextColor, red: 1, green: 1, blue: 1, alpha: 1)
        assertColor(dark.searchIconColor, red: 1, green: 1, blue: 1, alpha: 0.85)
        assertColor(dark.headerSeparatorColor, red: 1, green: 1, blue: 1, alpha: 0.10)
        let contrastedDark = controller.descriptor(
            for: darkPreferences,
            reducedTransparency: false,
            increasedContrast: true
        )
        assertColor(contrastedDark.headerSeparatorColor, red: 1, green: 1, blue: 1, alpha: 0.18)
        assertColor(
            reducedLight.backgroundColor,
            equals: NSColor(calibratedWhite: 0.93, alpha: 1)
        )
        assertColor(
            reducedDark.backgroundColor,
            equals: LauncherMinimalMetrics.darkOpaqueBackground
        )

        let lightSurface = LauncherMinimalMaterialSurfaceView(
            frame: NSRect(x: 0, y: 0, width: light.width, height: light.searchHeight),
            isDark: false
        )
        lightSurface.layoutSubtreeIfNeeded()
        XCTAssertEqual(lightSurface.layer?.borderWidth ?? 0, 0)
        XCTAssertEqual(lightSurface.layer?.shadowOpacity ?? 0, 0)
        XCTAssertFalse(lightSurface.layer?.masksToBounds == true)
        XCTAssertNil(lightSurface.layer?.backgroundColor)
        let rimWidth = LauncherMinimalMetrics.rimWidth(
            forBackingScale: NSScreen.main?.backingScaleFactor ?? 2
        )
        let fillInset = LauncherMinimalMetrics.fillInset(
            forBackingScale: NSScreen.main?.backingScaleFactor ?? 2
        )
        XCTAssertEqual(
            lightSurface.materialClip.frame,
            lightSurface.bounds.insetBy(dx: fillInset, dy: fillInset)
        )
        XCTAssertEqual(
            lightSurface.materialClip.layer?.cornerRadius ?? 0,
            LauncherMinimalMetrics.cornerRadius - fillInset,
            accuracy: 0.001
        )
        XCTAssertEqual(lightSurface.materialClip.layer?.cornerCurve, .circular)
        XCTAssertEqual(lightSurface.materialClip.layer?.borderWidth ?? 0, 0)
        XCTAssertTrue(lightSurface.materialClip.layer?.masksToBounds == true)
        XCTAssertEqual(
            lightSurface.rim.frame,
            lightSurface.bounds.insetBy(dx: rimWidth / 2, dy: rimWidth / 2)
        )
        XCTAssertEqual(lightSurface.rim.layer?.borderWidth ?? 0, 0, accuracy: 0.001)
        XCTAssertEqual(
            lightSurface.rim.layer?.cornerRadius ?? 0,
            LauncherMinimalMetrics.cornerRadius,
            accuracy: 0.001
        )
        XCTAssertEqual(lightSurface.rim.layer?.cornerCurve, .circular)
        XCTAssertFalse(lightSurface.rim.layer?.masksToBounds == true)
        XCTAssertTrue(lightSurface.rim.isHidden)
        lightSurface.updateAppearance(isDark: true, increasedContrast: false)
        XCTAssertTrue(lightSurface.rim.isHidden, "Minimal draws no hairline")
        XCTAssertEqual(
            lightSurface.rim.layer?.borderColor,
            LauncherMinimalMetrics.rimColor(isDark: true, increasedContrast: false).cgColor
        )
        lightSurface.updateAppearance(isDark: true, increasedContrast: true)
        XCTAssertEqual(
            lightSurface.rim.layer?.borderColor,
            LauncherMinimalMetrics.rimColor(isDark: true, increasedContrast: true).cgColor
        )
        lightSurface.updateAppearance(isDark: false, increasedContrast: false)
        let opaqueSurface = LauncherMinimalMaterialSurfaceView(
            frame: lightSurface.frame,
            isDark: false,
            increasedContrast: true,
            fill: NSColor(calibratedWhite: 0.93, alpha: 1)
        )
        XCTAssertNil(opaqueSurface.layer?.backgroundColor)
        XCTAssertEqual(
            opaqueSurface.rim.layer?.borderColor,
            LauncherMinimalMetrics.rimColor(isDark: false, increasedContrast: true).cgColor
        )
        let effect = lightSurface.materialClip.subviews.compactMap { $0 as? NSVisualEffectView }.first
        XCTAssertNotNil(effect)
        XCTAssertEqual(effect?.blendingMode, .behindWindow)
        XCTAssertEqual(effect?.material, .underWindowBackground)
        XCTAssertEqual(effect?.state, .active)
    }

    func testBorderlessNativeSearchEditorUsesAppKitSearchTextBounds() throws {
        _ = NSApplication.shared
        let window = BroccoliAppTestWindows.window(size: NSSize(width: 640, height: 58))
        let field = LauncherNativeSearchField(
            frame: NSRect(x: 28, y: 12, width: 584, height: 34)
        )
        LauncherNativeSearchFieldStyle.apply(to: field)
        field.isBezeled = false
        field.drawsBackground = false
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        XCTAssertTrue(window.makeFirstResponder(field))
        field.configureCurrentFieldEditor()

        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let clipView = try XCTUnwrap(editor.superview as? NSClipView)
        XCTAssertEqual(editor.textContainer?.lineFragmentPadding, 0)
        XCTAssertEqual(
            editor.textContainerInset.width,
            field.searchMetrics.emptyInsertionPointLeadingGap,
            accuracy: 0.001
        )
        XCTAssertEqual(editor.textContainerInset.height, 0, accuracy: 0.001)
        XCTAssertGreaterThan(clipView.frame.minX, field.searchButtonBounds.maxX)
        XCTAssertLessThanOrEqual(clipView.frame.maxX, field.bounds.maxX)
        XCTAssertEqual(field.searchButtonBounds.size, NSSize(width: 34, height: 34))
        XCTAssertEqual(
            field.searchButtonBounds.midY,
            field.bounds.midY
        )
        XCTAssertEqual(
            field.searchTextBounds.minX - field.searchButtonBounds.maxX,
            LauncherSearchMetrics.native.symbolTextGap
        )
        XCTAssertEqual(field.font?.pointSize, 26)
        XCTAssertTrue(field.cell is LauncherNativeSearchFieldCell)
        let searchImage = try XCTUnwrap(
            (field.cell as? NSSearchFieldCell)?.searchButtonCell?.image
        )
        XCTAssertFalse(
            searchImage.isTemplate,
            "The magnifier is baked in the same device ink as the placeholder"
        )
        XCTAssertEqual(
            (field.cell as? NSSearchFieldCell)?.searchButtonCell?.highlightsBy,
            [],
            "Editing and resizing must not add a separate search-button highlight"
        )
    }

    func testEmptyCaretGapSurvivesNativeEditorRelayoutForEveryDesign() {
        _ = NSApplication.shared
        let fieldBounds = NSRect(x: 0, y: 0, width: 560, height: 40)

        for design in LauncherDesign.allCases {
            let descriptor = LauncherThemeController().descriptor(
                for: .defaults(design: design),
                reducedTransparency: false,
                increasedContrast: false
            )
            let metrics = descriptor.searchMetrics
            let editor = NSTextView(frame: fieldBounds)
            editor.string = ""

            let cell = LauncherNativeSearchFieldCell(textCell: "")
            cell.searchMetrics = metrics
            let searchTextRect = cell.searchTextRect(forBounds: fieldBounds)
            let emptyEditorRect = cell.editorRect(forBounds: fieldBounds, isEmpty: true)
            if design == .minimal {
                XCTAssertEqual(
                    searchTextRect.minX,
                    LauncherMinimalMetrics.queryLeadingInset,
                    accuracy: 0.001,
                    design.title
                )
            }
            XCTAssertEqual(
                emptyEditorRect.minX,
                searchTextRect.minX - metrics.emptyInsertionPointLeadingGap,
                accuracy: 0.001,
                design.title
            )
            XCTAssertEqual(emptyEditorRect.maxX, searchTextRect.maxX, accuracy: 0.001)
            XCTAssertEqual(
                emptyEditorRect.minY,
                searchTextRect.minY,
                accuracy: 0.001,
                design.title
            )

            editor.textContainer?.lineFragmentPadding = 5
            editor.textContainerInset = .zero
            cell.configureFieldEditor(editor, isEmpty: true)
            XCTAssertEqual(editor.textContainer?.lineFragmentPadding, 0, design.title)
            XCTAssertEqual(
                editor.textContainerInset.width,
                metrics.emptyInsertionPointLeadingGap,
                accuracy: 0.001,
                design.title
            )
            XCTAssertEqual(
                editor.textContainerInset.height,
                0,
                accuracy: 0.001,
                design.title
            )

        }
    }

    func testLiquidSearchRenderedInkMatchesNativeOpticalRhythm() throws {
        _ = NSApplication.shared
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .dark
        let descriptor = LauncherThemeController().descriptor(
            for: preferences,
            reducedTransparency: false,
            increasedContrast: false
        )
        let fieldSize = NSSize(
            width: descriptor.width - descriptor.searchLeadingInset - descriptor.searchHorizontalInset,
            height: descriptor.searchHeight - descriptor.searchControlVerticalInset * 2
        )
        let window = BroccoliAppTestWindows.window(size: fieldSize)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black

        let field = LauncherNativeSearchField(frame: window.contentView?.bounds ?? .zero)
        field.appearance = NSAppearance(named: .darkAqua)
        LauncherNativeSearchFieldStyle.apply(
            to: field,
            metrics: descriptor.searchMetrics,
            iconColor: descriptor.searchIconColor
        )
        field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
            "Search Broccoli",
            metrics: descriptor.searchMetrics,
            color: descriptor.searchTextColor
        ))
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        XCTAssertTrue(window.makeFirstResponder(field))
        field.configureCurrentFieldEditor()
        (field.currentEditor() as? NSTextView)?.insertionPointColor = .clear
        window.displayIfNeeded()

        let bitmap = try XCTUnwrap(
            window.contentView?.bitmapImageRepForCachingDisplay(
                in: window.contentView?.bounds ?? .zero
            )
        )
        window.contentView?.cacheDisplay(
            in: window.contentView?.bounds ?? .zero,
            to: bitmap
        )

        // Full-height columns: the bitmap's origin is the top, so a vertical probe built
        // from field coordinates would be mirrored around the field's center.
        let iconInk = try XCTUnwrap(
            brightInkBounds(
                in: bitmap,
                constrainedTo: NSRect(
                    x: field.searchButtonBounds.minX - 1,
                    y: field.bounds.minY,
                    width: field.searchButtonBounds.width + 2,
                    height: field.bounds.height
                )
            )
        )
        let textInk = try XCTUnwrap(
            brightInkBounds(
                in: bitmap,
                constrainedTo: NSRect(
                    x: field.searchTextBounds.minX,
                    y: field.bounds.minY,
                    width: 20,
                    height: field.bounds.height
                )
            )
        )
        let opticalGap = textInk.minX - iconInk.maxX
        let canvasGap = field.searchTextBounds.minX - field.searchButtonBounds.maxX
        XCTAssertGreaterThanOrEqual(opticalGap, canvasGap)
        XCTAssertLessThanOrEqual(
            opticalGap,
            canvasGap + 4,
            "The uncropped magnifier and placeholder must read as one compact native control"
        )
        // The probe covers "Se", whose ink spans the cap height. The magnifier's ink sits
        // about half a point below its alignment rect's center, because the handle reaches
        // lower than the lens rises.
        XCTAssertEqual(
            iconInk.midY - textInk.midY,
            0.5,
            accuracy: 0.6,
            "The magnifier must center on the query's cap height, as SF Symbols align with text"
        )
    }

    /// The reference interface's measured bar: magnifier ink 22.5 points from the left edge, the first
    /// letter 62.5 points from it, caps 18 points below the top and the baseline 20 above
    /// the bottom. Measured from the rendered field in the live launcher, in bar coordinates.
    func testLiquidSearchChromeSitsWhereNativeDrawsIt() throws {
        _ = NSApplication.shared
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .light
        let theme = LauncherThemeController().descriptor(for: preferences)
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(preferences, force: true)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let content = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
        let field = try XCTUnwrap(launcherSearchField(in: content))
        controller.setMode(.main, initialQuery: "HE")
        (field.currentEditor() as? NSTextView)?.insertionPointColor = .clear

        // Light's magnifier and clear button are 45% black, so their edge threshold scales
        // with that opacity.
        let accessoryThreshold = 0.3 * LauncherLiquidGlassMetrics.lightInkOpacity
        let icon = try XCTUnwrap(barInk(of: field, columns: field.searchButtonBounds, threshold: accessoryThreshold))
        let letter = try XCTUnwrap(barInk(of: field, columns: NSRect(
            x: field.searchTextBounds.minX, y: 0, width: 16, height: 0
        )))
        let clear = try XCTUnwrap(barInk(of: field, columns: field.cancelButtonBounds, threshold: accessoryThreshold))

        XCTAssertEqual(icon.minX, 22.5, accuracy: 0.5, "Magnifier ink from the left edge")
        XCTAssertEqual(letter.minX, 62.5, accuracy: 0.5, "First letter from the left edge")
        XCTAssertEqual(letter.minX - icon.maxX, 17.5, accuracy: 0.5, "Magnifier to first letter")
        XCTAssertEqual(theme.width - clear.maxX, 22, accuracy: 0.5, "The clear button does not move")
        // The 57-point bar centers on 28.5. Caps and baseline sit one point higher.
        let capTop = letter.minY
        let belowBaseline = theme.searchHeight - letter.maxY
        XCTAssertEqual(belowBaseline - capTop, 1.5, accuracy: 0.5, "Caps sit above the bar's center")
        XCTAssertEqual(capTop, 18.5, accuracy: 0.5)
        XCTAssertEqual(belowBaseline, 20, accuracy: 0.5)
        XCTAssertEqual(
            (icon.minY + icon.maxY) / 2,
            theme.searchHeight / 2 - LauncherLiquidGlassMetrics.searchOpticalLift,
            accuracy: 0.5,
            "The magnifier rises with the query"
        )
        XCTAssertEqual(
            (clear.minY + clear.maxY) / 2,
            theme.searchHeight / 2 - LauncherLiquidGlassMetrics.searchOpticalLift,
            accuracy: 0.5,
            "The clear button rises with the query"
        )
    }

    /// The Settings preview places the field exactly where the live launcher does, and
    /// only Liquid Glass lifts it above the bar's center.
    func testPreviewAndLiveLauncherPlaceTheSearchFieldIdentically() throws {
        _ = NSApplication.shared
        for design in LauncherDesign.allCases {
            var preferences = LauncherAppearancePreferences.defaults(design: design)
            preferences.mode = .light
            let theme = LauncherThemeController().descriptor(for: preferences)
            let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
            controller.applyAppearance(preferences, force: true)
            controller.showForAutomatedTests()
            defer { controller.dismiss(notify: false) }
            let liveContent = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
            let liveField = try XCTUnwrap(launcherSearchField(in: liveContent))

            let preview = LauncherPreviewContentView(
                descriptor: theme,
                fixture: .init(query: "HE", results: []),
                iconProvider: LauncherPreviewIconProvider()
            )
            let window = BroccoliAppTestWindows.window(size: preview.bounds.size)
            window.contentView = preview
            preview.prepareForCapture()
            let previewField = try XCTUnwrap(preview.previewSearchField as? LauncherNativeSearchField)

            let live = barFrame(of: liveField)
            let previewed = barFrame(of: previewField)
            XCTAssertEqual(previewed, live, design.title)
            let lift: CGFloat = design == .liquidGlass ? LauncherLiquidGlassMetrics.searchOpticalLift : 0
            XCTAssertEqual(live.midY, theme.searchHeight / 2 - lift, accuracy: 0.5, design.title)
            let alignment = liveField.alignmentRect(forFrame: liveField.frame)
            let containerWidth = try XCTUnwrap(liveField.superview).bounds.width
            XCTAssertEqual(alignment.minX, theme.searchLeadingInset, design.title)
            XCTAssertEqual(containerWidth - alignment.maxX, theme.searchHorizontalInset, design.title)
            if design == .minimal {
                XCTAssertEqual(live, NSRect(x: 7.5, y: 4.5, width: 532.5, height: 46), design.title)
            }
            window.orderOut(nil)
        }
    }

    private func launcherSearchField(in view: NSView) -> LauncherNativeSearchField? {
        if let field = view as? LauncherNativeSearchField { return field }
        for child in view.subviews {
            if let field = launcherSearchField(in: child) { return field }
        }
        return nil
    }

    /// A view's frame in its window, measured down from the window content's top edge.
    private func barFrame(of view: NSView) -> NSRect {
        let rect = view.convert(view.bounds, to: nil)
        let top = view.window?.contentView?.bounds.maxY ?? 0
        return NSRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Ink the field draws within the given columns, in bar coordinates measured down from
    /// the top. The field draws no background, so any opaque pixel is ink.
    private func barInk(of field: NSView, columns: NSRect, threshold: CGFloat = 0.3) throws -> NSRect? {
        field.window?.contentView?.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(field.bitmapImageRepForCachingDisplay(in: field.bounds))
        field.cacheDisplay(in: field.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / field.bounds.width
        let firstColumn = max(0, Int(columns.minX * scale))
        let lastColumn = min(rep.pixelsWide, Int(columns.maxX * scale))
        var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
        for y in 0..<rep.pixelsHigh {
            for x in firstColumn..<lastColumn {
                guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > threshold else { continue }
                minX = min(minX, x)
                maxX = max(maxX, x + 1)
                minY = min(minY, y)
                maxY = max(maxY, y + 1)
            }
        }
        guard minX < maxX else { return nil }
        let frame = barFrame(of: field)
        return NSRect(
            x: frame.minX + CGFloat(minX) / scale,
            y: frame.minY + CGFloat(minY) / scale,
            width: CGFloat(maxX - minX) / scale,
            height: CGFloat(maxY - minY) / scale
        )
    }

    func testLiquidPlaceholderAndTypedQueryShareTheSameInkOrigin() throws {
        _ = NSApplication.shared
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .dark
        let descriptor = LauncherThemeController().descriptor(
            for: preferences,
            reducedTransparency: false,
            increasedContrast: false
        )
        let fieldSize = NSSize(
            width: descriptor.width - descriptor.searchLeadingInset - descriptor.searchHorizontalInset,
            height: descriptor.searchHeight - descriptor.searchControlVerticalInset * 2
        )
        let window = BroccoliAppTestWindows.window(size: fieldSize)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor.black

        let field = LauncherNativeSearchField(frame: window.contentView?.bounds ?? .zero)
        field.appearance = NSAppearance(named: .darkAqua)
        LauncherNativeSearchFieldStyle.apply(
            to: field,
            metrics: descriptor.searchMetrics,
            iconColor: descriptor.searchIconColor
        )
        field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
            "Search Broccoli",
            metrics: descriptor.searchMetrics,
            color: descriptor.searchTextColor
        ))
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        XCTAssertTrue(window.makeFirstResponder(field))
        field.configureCurrentFieldEditor()

        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertionPointColor = NSColor.clear

        func renderedTextInk() throws -> NSRect {
            window.displayIfNeeded()
            let bounds = window.contentView?.bounds ?? .zero
            let bitmap = try XCTUnwrap(
                window.contentView?.bitmapImageRepForCachingDisplay(in: bounds)
            )
            window.contentView?.cacheDisplay(in: bounds, to: bitmap)
            return try XCTUnwrap(
                brightInkBounds(
                    in: bitmap,
                    constrainedTo: NSRect(
                        x: field.searchTextBounds.minX,
                        y: field.bounds.minY,
                        width: 300,
                        height: field.bounds.height
                    )
                )
            )
        }

        editor.string = ""
        let placeholderInk = try renderedTextInk()
        editor.string = "Search Broccoli"
        field.configureCurrentFieldEditor()
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.needsDisplay = true
        let queryInk = try renderedTextInk()

        XCTAssertEqual(queryInk.minX, placeholderInk.minX, accuracy: 1)
        XCTAssertTrue(field.searchTextBounds.contains(placeholderInk))
        XCTAssertTrue(field.searchTextBounds.contains(queryInk))
    }

    func testMinimalPlaceholderAndTypedQueryShareTheSameVerticalInkOrigin() throws {
        _ = NSApplication.shared
        let fieldSize = NSSize(width: 500, height: 40)
        let window = BroccoliAppTestWindows.window(size: fieldSize)
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .white

        let field = LauncherNativeSearchField(frame: NSRect(origin: .zero, size: fieldSize))
        field.appearance = NSAppearance(named: .aqua)
        LauncherNativeSearchFieldStyle.apply(
            to: field,
            metrics: .figmaMinimal,
            iconColor: .black
        )
        field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
            "Search Broccoli",
            metrics: .figmaMinimal,
            color: .black
        ))
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        XCTAssertTrue(window.makeFirstResponder(field))
        field.configureCurrentFieldEditor()

        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertionPointColor = .clear

        func renderedTextInk() throws -> NSRect {
            window.displayIfNeeded()
            let bounds = window.contentView?.bounds ?? .zero
            let bitmap = try XCTUnwrap(
                window.contentView?.bitmapImageRepForCachingDisplay(in: bounds)
            )
            window.contentView?.cacheDisplay(in: bounds, to: bitmap)
            return try XCTUnwrap(
                darkInkBounds(
                    in: bitmap,
                    constrainedTo: NSRect(
                        x: field.searchTextBounds.minX,
                        y: field.bounds.minY,
                        width: 240,
                        height: field.bounds.height
                    )
                )
            )
        }

        editor.string = ""
        field.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        let placeholderInk = try renderedTextInk()

        editor.string = "Search Broccoli"
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        field.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        let queryInk = try renderedTextInk()

        XCTAssertEqual(queryInk.minY, placeholderInk.minY, accuracy: 0.5)
        XCTAssertEqual(queryInk.maxY, placeholderInk.maxY, accuracy: 0.5)
        XCTAssertEqual(queryInk.midY, placeholderInk.midY, accuracy: 0.5)
    }

    func testMinimalEditorViewportDoesNotMoveWhenClickingDifferentVerticalPoints() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController()
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        preferences.mode = .dark
        controller.applyAppearance(preferences, force: true)
        controller.setMode(.main)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }

        func searchField(in view: NSView) -> LauncherNativeSearchField? {
            if let field = view as? LauncherNativeSearchField { return field }
            for child in view.subviews {
                if let field = searchField(in: child) { return field }
            }
            return nil
        }

        let window = controller.visibilityIsolationWindow
        let content = try XCTUnwrap(window.contentView)
        let field = try XCTUnwrap(searchField(in: content))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertionPointColor = .clear
        editor.string = "hh"
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        editor.deleteBackward(nil)
        XCTAssertEqual(editor.string, "h")
        field.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()

        let clipView = try XCTUnwrap(editor.superview as? NSClipView)

        func click(atY y: CGFloat) throws {
            let fieldPoint = NSPoint(x: field.searchTextBounds.minX + 30, y: y)
            let windowPoint = field.convert(fieldPoint, to: nil)
            let down = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: windowPoint,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1
            ))
            let up = try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: windowPoint,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 2,
                clickCount: 1,
                pressure: 0
            ))
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
            content.displayIfNeeded()
        }

        try click(atY: 3)
        let settledFrame = clipView.frame
        let settledBounds = clipView.bounds
        let settledEditorOrigin = editor.frame.origin
        let settledEditorHeight = editor.frame.height
        let settledEditorWidth = editor.frame.width

        try click(atY: field.bounds.maxY - 3)
        XCTAssertEqual(clipView.frame, settledFrame)
        XCTAssertEqual(clipView.bounds, settledBounds)
        XCTAssertEqual(editor.frame.origin, settledEditorOrigin)
        XCTAssertEqual(editor.frame.height, settledEditorHeight)
        XCTAssertEqual(editor.frame.width, settledEditorWidth, accuracy: 0.5)
    }

    func testPlaceholderInkDoesNotMoveWhenFocusChanges() throws {
        _ = NSApplication.shared
        let fieldSize = NSSize(width: 560, height: 40)
        let window = BroccoliAppTestWindows.window(size: fieldSize)
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .white

        let focusSink = NSView(frame: .zero)
        let field = LauncherNativeSearchField(frame: NSRect(origin: .zero, size: fieldSize))
        field.appearance = NSAppearance(named: .aqua)
        LauncherNativeSearchFieldStyle.apply(
            to: field,
            metrics: .figmaMinimal,
            iconColor: NSColor.black.withAlphaComponent(0.85)
        )
        field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
            "Search Broccoli",
            metrics: .figmaMinimal,
            color: .black
        ))
        let nativePlaceholderColor = try XCTUnwrap(
            field.placeholderAttributedString?.attribute(
                .foregroundColor,
                at: 0,
                effectiveRange: nil
            ) as? NSColor
        )
        XCTAssertEqual(nativePlaceholderColor.alphaComponent, 0, accuracy: 0.001)
        window.contentView?.addSubview(field)
        window.contentView?.addSubview(focusSink)
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        func placeholderInk() throws -> NSRect {
            window.displayIfNeeded()
            let bounds = window.contentView?.bounds ?? .zero
            let bitmap = try XCTUnwrap(
                window.contentView?.bitmapImageRepForCachingDisplay(in: bounds)
            )
            window.contentView?.cacheDisplay(in: bounds, to: bitmap)
            return try XCTUnwrap(
                darkInkBounds(
                    in: bitmap,
                    constrainedTo: NSRect(
                        // Sample the middle of the placeholder so the field editor's blinking
                        // insertion-point pixels cannot affect the vertical ink bounds.
                        x: field.searchTextBounds.minX + 80,
                        y: field.bounds.minY,
                        width: 220,
                        height: field.bounds.height
                    )
                )
            )
        }

        XCTAssertTrue(window.makeFirstResponder(focusSink))
        let unfocusedInk = try placeholderInk()

        XCTAssertTrue(window.makeFirstResponder(field))
        field.configureCurrentFieldEditor()
        let firstEditor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        firstEditor.insertionPointColor = .clear
        firstEditor.needsDisplay = true
        XCTAssertEqual(firstEditor.string, "")
        let firstFocusInk = try placeholderInk()

        XCTAssertTrue(window.makeFirstResponder(focusSink))
        XCTAssertTrue(window.makeFirstResponder(field))
        field.configureCurrentFieldEditor()
        let secondEditor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        secondEditor.insertionPointColor = .clear
        secondEditor.needsDisplay = true
        XCTAssertEqual(secondEditor.string, "")
        let secondFocusInk = try placeholderInk()

        XCTAssertEqual(firstFocusInk.minY, unfocusedInk.minY, accuracy: 0.5)
        XCTAssertEqual(secondFocusInk.minY, unfocusedInk.minY, accuracy: 0.5)
        XCTAssertEqual(firstFocusInk.maxY, unfocusedInk.maxY, accuracy: 0.5)
        XCTAssertEqual(secondFocusInk.maxY, unfocusedInk.maxY, accuracy: 0.5)
        XCTAssertEqual(firstFocusInk.midY, unfocusedInk.midY, accuracy: 0.5)
        XCTAssertEqual(secondFocusInk.midY, unfocusedInk.midY, accuracy: 0.5)
    }

    func testMinimalSearchRenderedInkIsAutomaticallyCentered() throws {
        _ = NSApplication.shared
        let fieldHeight = LauncherMinimalMetrics.searchHeight - LauncherMinimalMetrics.searchControlVerticalInset * 2
        let window = BroccoliAppTestWindows.window(size: NSSize(width: 560, height: fieldHeight))
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .white

        let field = LauncherNativeSearchField(frame: window.contentView?.bounds ?? .zero)
        field.appearance = NSAppearance(named: .aqua)
        LauncherNativeSearchFieldStyle.apply(
            to: field,
            metrics: .figmaMinimal,
            iconColor: NSColor.black.withAlphaComponent(0.85)
        )
        field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
            "Search Broccoli",
            metrics: .figmaMinimal,
            color: NSColor.black
        ))
        window.contentView?.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.makeFirstResponder(field))
        field.configureCurrentFieldEditor()
        (field.currentEditor() as? NSTextView)?.insertionPointColor = .clear
        window.displayIfNeeded()

        let bitmap = try XCTUnwrap(
            window.contentView?.bitmapImageRepForCachingDisplay(
                in: window.contentView?.bounds ?? .zero
            )
        )
        window.contentView?.cacheDisplay(
            in: window.contentView?.bounds ?? .zero,
            to: bitmap
        )

        XCTAssertNil((field.cell as? NSSearchFieldCell)?.searchButtonCell?.image)
        XCTAssertEqual(field.searchButtonBounds.width, 0, accuracy: 0.001)

        let textInk = try XCTUnwrap(
            darkInkBounds(in: bitmap, constrainedTo: field.searchTextBounds)
        )
        XCTAssertEqual(
            textInk.midY,
            field.bounds.midY,
            accuracy: 0.5,
            "The query's visible letters share the field's center"
        )
        XCTAssertGreaterThanOrEqual(
            field.searchTextBounds.maxY - textInk.maxY,
            1,
            "The Minimal title rectangle must leave visible clearance above every glyph"
        )
    }

    func testMinimalRowsCenterVisibleLettersOnTheFirstAndLastRow() throws {
        _ = NSApplication.shared
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .minimal))
        let entry = SearchEntry(
            id: "centered-row",
            kind: .application,
            title: "Alert",
            subtitle: "System Settings",
            iconKey: "app",
            target: .application(path: "/Applications/Alert.app", bundleIdentifier: nil)
        )
        let result = RankedResult(entry: entry, score: 1)
        let window = BroccoliAppTestWindows.window(
            size: NSSize(width: theme.width, height: theme.rowHeight * 2)
        )
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .white
        let content = try XCTUnwrap(window.contentView)

        func makeRow(y: CGFloat) -> ResultRowView {
            let row = ResultRowView(frame: NSRect(
                x: 0, y: y, width: theme.width, height: theme.rowHeight
            ))
            row.appearance = NSAppearance(named: .aqua)
            row.configure(
                result: result,
                icon: NSImage(size: NSSize(width: 32, height: 32)),
                confirmation: false,
                row: 0,
                selected: false,
                theme: theme
            )
            content.addSubview(row)
            return row
        }

        let rows = [makeRow(y: theme.rowHeight), makeRow(y: 0)]
        content.layoutSubtreeIfNeeded()
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        content.displayIfNeeded()
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)

        for row in rows {
            let labels = row.subviews.compactMap { $0 as? NSTextField }.filter {
                !$0.isHidden && $0.alignment != .right && !$0.stringValue.isEmpty
            }
            XCTAssertEqual(labels.count, 2)
            var probe = labels[0].convert(labels[0].bounds, to: content)
            for label in labels.dropFirst() {
                probe = probe.union(label.convert(label.bounds, to: content))
            }
            let rowRect = row.convert(row.bounds, to: content)
            let ink = try XCTUnwrap(darkInkBounds(
                in: bitmap,
                constrainedTo: probe.insetBy(dx: 4, dy: 0).intersection(rowRect)
            ))
            XCTAssertEqual(ink.midY, rowRect.midY, accuracy: 0.5)
        }
    }

    func testFullWidthResultTableInsetsCellsByTheNamedMargin() {
        _ = NSApplication.shared
        final class Probe: NSObject, NSTableViewDataSource, NSTableViewDelegate {
            func numberOfRows(in tableView: NSTableView) -> Int { 1 }
            func tableView(
                _ tableView: NSTableView,
                viewFor tableColumn: NSTableColumn?,
                row: Int
            ) -> NSView? { NSView() }
        }
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: LauncherMinimalMetrics.width, height: 80))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        column.width = LauncherMinimalMetrics.width
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .fullWidth
        table.rowHeight = LauncherMinimalMetrics.rowHeight
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        let source = Probe()
        table.dataSource = source
        table.delegate = source
        let scroll = NSScrollView(frame: table.frame)
        scroll.documentView = table
        let window = NSWindow(
            contentRect: table.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = scroll
        table.reloadData()
        table.layoutSubtreeIfNeeded()
        let cell = table.frameOfCell(atColumn: 0, row: 0)
        XCTAssertEqual(cell.minX, LauncherMinimalMetrics.resultTableHorizontalInset, accuracy: 0.001)
        XCTAssertEqual(
            table.bounds.width - cell.maxX,
            LauncherMinimalMetrics.resultTableHorizontalInset,
            accuracy: 0.001
        )
    }

    func testLiveMinimalPanelAutomaticallyCentersIconAndPlaceholder() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController()
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        preferences.mode = .light
        controller.applyAppearance(preferences, force: true)
        controller.setMode(.main)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }

        let window = controller.visibilityIsolationWindow
        let content = try XCTUnwrap(window.contentView)

        func searchField(in view: NSView) -> LauncherNativeSearchField? {
            if let field = view as? LauncherNativeSearchField { return field }
            for child in view.subviews {
                if let field = searchField(in: child) { return field }
            }
            return nil
        }

        let field = try XCTUnwrap(searchField(in: content))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertionPointColor = .clear
        field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
            "Search Broccoli",
            metrics: field.searchMetrics,
            color: NSColor.black
        ))
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()

        let fieldRect = content.convert(field.bounds, from: field)
        let textRect = content.convert(field.searchTextBounds, from: field)
        let bitmap = try XCTUnwrap(
            content.bitmapImageRepForCachingDisplay(in: content.bounds)
        )
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let textInk = try XCTUnwrap(darkInkBounds(in: bitmap, constrainedTo: textRect))

        XCTAssertNil((field.cell as? NSSearchFieldCell)?.searchButtonCell?.image)
        XCTAssertNil(field.centeredPlaceholderAttributedString?.attribute(
            .baselineOffset,
            at: 0,
            effectiveRange: nil
        ))
        XCTAssertEqual(
            fieldRect.midY,
            LauncherMinimalMetrics.searchHeight / 2,
            accuracy: 0.25
        )
        XCTAssertEqual(textRect.midY, fieldRect.midY, accuracy: 0.25)
        XCTAssertEqual(field.searchButtonBounds.width, 0, accuracy: 0.001)
        XCTAssertGreaterThan(textInk.minY, textRect.minY)
        XCTAssertLessThan(textInk.maxY, textRect.maxY)

        editor.string = "Search Broccoli"
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        field.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        let typedBitmap = try XCTUnwrap(
            content.bitmapImageRepForCachingDisplay(in: content.bounds)
        )
        content.cacheDisplay(in: content.bounds, to: typedBitmap)
        let typedInk = try XCTUnwrap(
            darkInkBounds(in: typedBitmap, constrainedTo: textRect)
        )
        XCTAssertEqual(typedInk.minY, textInk.minY, accuracy: 0.5)
        XCTAssertEqual(typedInk.maxY, textInk.maxY, accuracy: 0.5)
        XCTAssertEqual(typedInk.midY, textInk.midY, accuracy: 0.5)
    }

    func testLiveLiquidPanelUsesNativeCaretAndTracksArrowKeySelection() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController()
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .light
        controller.applyAppearance(preferences, force: true)
        controller.setMode(.main)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }

        func searchField(in view: NSView) -> LauncherNativeSearchField? {
            if let field = view as? LauncherNativeSearchField { return field }
            for child in view.subviews {
                if let field = searchField(in: child) { return field }
            }
            return nil
        }

        let content = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
        let field = try XCTUnwrap(searchField(in: content))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.string = "10 + 1"
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        var actualRange = NSRange(location: NSNotFound, length: 0)
        let before = editor.firstRect(
            forCharacterRange: editor.selectedRange(),
            actualRange: &actualRange
        )

        editor.moveLeft(nil)
        let after = editor.firstRect(
            forCharacterRange: editor.selectedRange(),
            actualRange: &actualRange
        )

        XCTAssertEqual(editor.selectedRange().location, 5)
        XCTAssertLessThan(after.minX, before.minX)
        XCTAssertTrue(editor.shouldDrawInsertionPoint)
    }

    func testRewritingMinimalQueryMovesTheNativeCaretToTheFinalPosition() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController()
        controller.applyAppearance(.defaults(design: .minimal), force: true)
        controller.setMode(.main)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }

        func searchField(in view: NSView) -> LauncherNativeSearchField? {
            if let field = view as? LauncherNativeSearchField { return field }
            for child in view.subviews {
                if let field = searchField(in: child) { return field }
            }
            return nil
        }

        let content = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
        let field = try XCTUnwrap(searchField(in: content))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.string = "long query"
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        var actualRange = NSRange(location: NSNotFound, length: 0)
        let longQueryCaret = editor.firstRect(
            forCharacterRange: editor.selectedRange(),
            actualRange: &actualRange
        )

        editor.string = "q"
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        field.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        let rewrittenCaret = editor.firstRect(
            forCharacterRange: editor.selectedRange(),
            actualRange: &actualRange
        )

        XCTAssertLessThan(rewrittenCaret.minX, longQueryCaret.minX)
        XCTAssertTrue(editor.shouldDrawInsertionPoint)
    }

    private func brightInkBounds(
        in bitmap: NSBitmapImageRep,
        constrainedTo rect: NSRect
    ) -> NSRect? {
        let scaleX = CGFloat(bitmap.pixelsWide) / bitmap.size.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / bitmap.size.height
        let pixelRect = NSRect(
            x: rect.minX * scaleX,
            y: rect.minY * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        ).integral.intersection(
            NSRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        )
        guard !pixelRect.isEmpty else { return nil }

        var minX = Int(pixelRect.maxX)
        var minY = Int(pixelRect.maxY)
        var maxX = Int(pixelRect.minX) - 1
        var maxY = Int(pixelRect.minY) - 1
        for y in Int(pixelRect.minY)..<Int(pixelRect.maxY) {
            for x in Int(pixelRect.minX)..<Int(pixelRect.maxX) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                else { continue }
                let luminance = color.redComponent * 0.2126
                    + color.greenComponent * 0.7152
                    + color.blueComponent * 0.0722
                guard color.alphaComponent > 0.1, luminance > 0.18 else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return NSRect(
            x: CGFloat(minX) / scaleX,
            y: CGFloat(minY) / scaleY,
            width: CGFloat(maxX - minX + 1) / scaleX,
            height: CGFloat(maxY - minY + 1) / scaleY
        )
    }

    private func darkInkBounds(
        in bitmap: NSBitmapImageRep,
        constrainedTo rect: NSRect
    ) -> NSRect? {
        let scaleX = CGFloat(bitmap.pixelsWide) / bitmap.size.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / bitmap.size.height
        let pixelRect = NSRect(
            x: rect.minX * scaleX,
            y: rect.minY * scaleY,
            width: rect.width * scaleX,
            height: rect.height * scaleY
        ).integral.intersection(
            NSRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        )
        guard !pixelRect.isEmpty else { return nil }

        var minX = Int(pixelRect.maxX)
        var minY = Int(pixelRect.maxY)
        var maxX = Int(pixelRect.minX) - 1
        var maxY = Int(pixelRect.minY) - 1
        for y in Int(pixelRect.minY)..<Int(pixelRect.maxY) {
            for x in Int(pixelRect.minX)..<Int(pixelRect.maxX) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                else { continue }
                let luminance = color.redComponent * 0.2126
                    + color.greenComponent * 0.7152
                    + color.blueComponent * 0.0722
                guard color.alphaComponent > 0.1, luminance < 0.72 else { continue }
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return NSRect(
            x: CGFloat(minX) / scaleX,
            y: CGFloat(minY) / scaleY,
            width: CGFloat(maxX - minX + 1) / scaleX,
            height: CGFloat(maxY - minY + 1) / scaleY
        )
    }

    func testLiquidSearchMagnifierTemplateRemainsStableAcrossExpansion() throws {
        _ = NSApplication.shared
        let surface = LauncherLiquidGlassSurfaceView(
            frame: NSRect(x: 0, y: 0, width: 640, height: LauncherLiquidGlassMetrics.searchHeight),
            interactive: false
        )
        let content = NSView(frame: surface.bounds)
        let field = LauncherNativeSearchField(
            frame: NSRect(x: 28, y: 12, width: 584, height: 34)
        )
        LauncherNativeSearchFieldStyle.apply(to: field)
        content.addSubview(field)
        surface.setContentView(content)
        surface.layoutSubtreeIfNeeded()

        let cell = try XCTUnwrap(field.cell as? NSSearchFieldCell)
        let image = try XCTUnwrap(cell.searchButtonCell?.image)
        let beforeBitmap = try XCTUnwrap(
            NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))
        )
        let before = try XCTUnwrap(
            beforeBitmap.representation(using: .png, properties: [:])
        )

        field.stringValue = "finder"
        surface.frame.size.height = 128
        content.frame = surface.bounds
        surface.layoutSubtreeIfNeeded()
        field.layoutSubtreeIfNeeded()

        let afterImage = try XCTUnwrap(cell.searchButtonCell?.image)
        let afterBitmap = try XCTUnwrap(
            NSBitmapImageRep(data: try XCTUnwrap(afterImage.tiffRepresentation))
        )
        let after = try XCTUnwrap(
            afterBitmap.representation(using: .png, properties: [:])
        )
        XCTAssertFalse(afterImage.isTemplate)
        XCTAssertEqual(before, after, "The magnifier pixels must not change during expansion")
    }

    func testLiquidSurfaceChangesMaterialOnlyWithAppearance() throws {
        let compactHeight = LauncherLiquidGlassMetrics.searchHeight
        let surface = LauncherLiquidGlassSurfaceView(
            frame: NSRect(x: 0, y: 0, width: 640, height: compactHeight),
            interactive: false
        )
        let glass = surface.glass
        let content = NSView()
        surface.setContentView(content)
        for (name, dark) in [
            (NSAppearance.Name.aqua, false), (.darkAqua, true),
            (.accessibilityHighContrastDarkAqua, true), (.accessibilityHighContrastAqua, false), (.aqua, false),
        ] {
            surface.appearance = NSAppearance(named: name)
            for height: CGFloat in [compactHeight, 450, compactHeight] {
                surface.frame.size.height = height
                surface.layoutSubtreeIfNeeded()
                XCTAssertTrue(surface.glass === glass)
                surface.assertNativeGlass(dark: dark, name.rawValue)
                XCTAssertTrue(content.superview === surface.contentHost,
                              "Content stays put, so the field editor and marked text survive")
            }
        }
        // A changed appearance retints without waiting for a layout pass.
        surface.appearance = NSAppearance(named: .darkAqua)
        surface.assertNativeGlass(dark: true, "Appearance updates before the next layout")
    }

    /// The reference interface's search ink blends with the glass: the whole field, typed query and caret
    /// included, is plus-lighter in Dark and plus-darker in Light, so the placeholder,
    /// magnifier, and clear button are not blended a second time inside it. Dark caps those
    /// three with a darkened gray copy that sits above the field, outside the field's blend.
    /// Minimal blends nothing.
    func testSearchInkBlendsTheWholeFieldAndCapsDarkAccessories() throws {
        _ = NSApplication.shared
        for design in LauncherDesign.allCases {
            for mode in [LauncherAppearanceMode.light, .dark] {
                var preferences = LauncherAppearancePreferences.defaults(design: design)
                preferences.mode = mode
                let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
                controller.applyAppearance(preferences, force: true)
                controller.showForAutomatedTests()
                defer { controller.dismiss(notify: false) }
                let window = controller.visibilityIsolationWindow
                let root = try XCTUnwrap(window.contentView)
                let field = try XCTUnwrap(launcherSearchField(in: root))
                let label = "\(design.title) \(mode)"

                controller.setMode(.main, initialQuery: "")
                let liquid = design == .liquidGlass
                let dark = mode == .dark
                let fieldBlend: LauncherInkBlend? = liquid ? (dark ? .plusLighter : .plusDarker) : nil
                XCTAssertEqual(LauncherInkBlend.applied(to: field), fieldBlend, label)
                XCTAssertNil(field.placeholderInkBlend, "Never blended twice. \(label)")
                XCTAssertNil(field.accessoryInkBlend, "Never blended twice. \(label)")
                let cell = try XCTUnwrap(field.cell as? NSSearchFieldCell)
                XCTAssertTrue(cell.cancelButtonCell?.isTransparent == true, "The accessory layer draws the clear button. \(label)")

                let ceiling = field.accessoryInkCeilingView
                if liquid && dark {
                    root.layoutSubtreeIfNeeded()
                    XCTAssertFalse(ceiling.isHidden, label)
                    XCTAssertTrue(ceiling.superview === field.superview, "Outside the field's blend. \(label)")
                    let siblings = try XCTUnwrap(field.superview).subviews
                    XCTAssertEqual(siblings.firstIndex(of: ceiling), try XCTUnwrap(siblings.firstIndex(of: field)) + 1, label)
                    XCTAssertEqual(ceiling.frame, field.frame, label)
                    XCTAssertEqual(ceiling.layer?.compositingFilter as? String, "darkenBlendMode", label)
                    XCTAssertNil(ceiling.hitTest(NSPoint(x: ceiling.frame.midX, y: ceiling.frame.midY)))
                    let placeholder = try XCTUnwrap(field.accessoryInkCeilingPlaceholder, label)
                    XCTAssertEqual(placeholder.string, field.centeredPlaceholderAttributedString?.string)
                    let ink = try XCTUnwrap(placeholder.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
                    let gray = try XCTUnwrap(ink.usingColorSpace(.sRGB))
                    XCTAssertEqual(gray.redComponent, 242.0 / 255, accuracy: 0.001, label)
                    XCTAssertEqual(gray.blueComponent, 242.0 / 255, accuracy: 0.001, label)
                    XCTAssertEqual(gray.alphaComponent, 1, label)
                    XCTAssertFalse(field.accessoryInkCeilingShowsCancelButton, label)
                } else {
                    XCTAssertTrue(ceiling.isHidden, label)
                }

                controller.setMode(.main, initialQuery: "screen")
                let editor = try XCTUnwrap(window.firstResponder as? NSTextView, label)
                XCTAssertTrue(editor.isDescendant(of: field), label)
                var blended: [NSView] = []
                var view: NSView? = editor
                while let current = view {
                    if LauncherInkBlend.applied(to: current) != nil { blended.append(current) }
                    view = current.superview
                }
                XCTAssertEqual(blended, liquid ? [field] : [], "The typed query blends with the field. \(label)")
                XCTAssertFalse(field.accessoryInkLayerView.isDescendant(of: editor), label)
                XCTAssertFalse(ceiling.isDescendant(of: field), label)
                if liquid && dark {
                    XCTAssertNil(field.accessoryInkCeilingPlaceholder, "The typed query is never capped. \(label)")
                    XCTAssertTrue(field.accessoryInkCeilingShowsCancelButton, label)
                }
                if !liquid {
                    let blendedViews = allDescendants(of: root).filter { LauncherInkBlend.applied(to: $0) != nil }
                    XCTAssertTrue(blendedViews.isEmpty, "Minimal blends nothing. \(label)")
                }
            }
        }
    }

    /// The accessory layer draws the magnifier at all times and the clear button only with a
    /// query, as the transparent button cells would have.
    func testAccessoryInkLayerDrawsMagnifierAndClearButtonWhereTheCellsTrack() throws {
        _ = NSApplication.shared
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .light
        let descriptor = LauncherThemeController().descriptor(for: preferences)
        let size = NSSize(
            width: descriptor.width - descriptor.searchLeadingInset - descriptor.searchHorizontalInset,
            height: descriptor.searchHeight - descriptor.searchControlVerticalInset * 2
        )
        let window = BroccoliAppTestWindows.window(size: size)
        defer { window.orderOut(nil) }
        let field = LauncherNativeSearchField(frame: NSRect(origin: .zero, size: size))
        LauncherNativeSearchFieldStyle.apply(
            to: field,
            metrics: descriptor.searchMetrics,
            iconColor: descriptor.searchIconColor,
            placeholderColor: descriptor.searchPlaceholderColor
        )
        window.contentView = field
        let layer = field.accessoryInkLayerView
        func ink(in rect: NSRect) throws -> Int {
            layer.needsDisplay = true
            let rep = try XCTUnwrap(layer.bitmapImageRepForCachingDisplay(in: layer.bounds))
            layer.cacheDisplay(in: layer.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / layer.bounds.width
            var count = 0
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                    if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 { count += 1 }
                }
            }
            return count
        }
        for query in ["", "screen", ""] {
            field.stringValue = query
            field.noteQueryChanged()
            field.layoutSubtreeIfNeeded()
            XCTAssertEqual(layer.frame, field.bounds)
            XCTAssertGreaterThan(try ink(in: field.searchButtonBounds), 0, "The magnifier is always drawn")
            if query.isEmpty {
                XCTAssertEqual(try ink(in: field.cancelButtonBounds), 0, "No clear button without a query")
            } else {
                XCTAssertGreaterThan(try ink(in: field.cancelButtonBounds), 0)
            }
            XCTAssertEqual(try ink(in: field.searchTextBounds), 0, "The layer never draws the query")
        }
    }

    private func allDescendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allDescendants(of: $0) }
    }

    func testLiquidHeaderSeparatorUsesSearchInkWithoutVibrancy() {
        let ink = NSColor(calibratedWhite: 0, alpha: 0.25)
        let separator = LauncherHeaderSeparatorView()
        separator.color = ink
        XCTAssertFalse(separator.allowsVibrancy)
        XCTAssertFalse(separator.isOpaque)
        XCTAssertFalse(separator.wantsLayer)
        XCTAssertEqual(separator.color, ink)
    }

    func testLiquidPlaceholderViewDoesNotUseVibrancy() {
        let ink = NSColor(calibratedWhite: 0, alpha: 1)
        let field = LauncherNativeSearchField(frame: NSRect(x: 0, y: 0, width: 640, height: 58))
        LauncherNativeSearchFieldStyle.apply(
            to: field,
            metrics: .figmaLiquidGlass,
            iconColor: ink,
            placeholderColor: ink
        )
        field.setCenteredPlaceholder(LauncherNativeSearchFieldStyle.placeholder(
            "Search Broccoli",
            metrics: .figmaLiquidGlass,
            color: ink
        ))
        let placeholder = field.subviews.compactMap { $0 as? NSTextView }.first
        XCTAssertEqual(placeholder?.allowsVibrancy, false)
        XCTAssertEqual(placeholder?.textColor, ink)
        XCTAssertEqual(
            field.centeredPlaceholderAttributedString?.attribute(
                .foregroundColor, at: 0, effectiveRange: nil
            ) as? NSColor,
            ink
        )
    }

    func testLiquidCancelControlKeepsTheXKnockout() throws {
        let ink = NSColor(calibratedWhite: 0, alpha: 1)
        let field = LauncherNativeSearchField(frame: NSRect(x: 0, y: 0, width: 640, height: 58))
        LauncherNativeSearchFieldStyle.apply(
            to: field,
            metrics: .figmaLiquidGlass,
            iconColor: ink,
            placeholderColor: ink
        )
        let cancel = try XCTUnwrap(
            (field.cell as? NSSearchFieldCell)?.cancelButtonCell?.image
        )
        XCTAssertFalse(cancel.isTemplate)
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(data: try XCTUnwrap(cancel.tiffRepresentation))
        )
        let center = try XCTUnwrap(
            bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)
        )
        let ring = try XCTUnwrap(
            bitmap.colorAt(
                x: bitmap.pixelsWide / 2 + max(2, bitmap.pixelsWide / 4),
                y: bitmap.pixelsHigh / 2
            )
        )
        XCTAssertLessThan(
            center.alphaComponent,
            0.25,
            "The X must stay knocked out so the control cannot read as a solid disc"
        )
        XCTAssertGreaterThan(
            ring.alphaComponent,
            0.5,
            "The circle must keep the same search ink as the query"
        )
    }

    func testResultCountChangesPreservePanelTopEdge() {
        _ = NSApplication.shared
        let descriptor = LauncherThemeController().descriptor(
            for: .defaults(design: .liquidGlass)
        )
        let screen = NSRect(x: 0, y: 48, width: 1_920, height: 1_032)
        var frame = LauncherPanelGeometry.positionedFrame(
            in: screen,
            preferredWidth: descriptor.width,
            height: descriptor.panelHeight(resultCount: 0),
            originX: descriptor.originX,
            originY: descriptor.originY
        )
        let fixedTopEdge = frame.maxY

        for resultCount in [1, 7, 2, 10, 0, 3] {
            frame = LauncherPanelGeometry.resizing(
                frame,
                toHeight: descriptor.panelHeight(resultCount: resultCount)
            )
            XCTAssertEqual(frame.maxY, fixedTopEdge, accuracy: 0.001)
        }
    }

    func testLiquidPresentationPositionsTheGlassAndWindowAtTheSameScreenFrame() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let controller = LauncherPanelController()
        let preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        controller.applyAppearance(preferences)
        let expected = LauncherPanelGeometry.positionedFrame(
            in: screen.visibleFrame,
            preferredWidth: LauncherLiquidGlassMetrics.width,
            height: LauncherLiquidGlassMetrics.searchHeight,
            originX: CGFloat(preferences.originX),
            originY: CGFloat(preferences.originY)
        )
        XCTAssertEqual(expected.midX, screen.visibleFrame.midX, accuracy: 0.5)
        XCTAssertEqual(
            expected.maxY,
            screen.visibleFrame.maxY - screen.visibleFrame.height * CGFloat(preferences.originY),
            accuracy: 0.5
        )

        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let root = try XCTUnwrap(window.contentView)
        let surface = try XCTUnwrap(root.subviews.compactMap { $0 as? LauncherLiquidGlassSurfaceView }.first)
        let visibleScreenFrame = window.convertToScreen(surface.convert(surface.bounds, to: nil))
        XCTAssertEqual(visibleScreenFrame, window.frame)
        XCTAssertEqual(visibleScreenFrame.width, LauncherLiquidGlassMetrics.width)
        XCTAssertEqual(visibleScreenFrame.height, LauncherLiquidGlassMetrics.searchHeight)
        XCTAssertLessThanOrEqual(window.frame.maxX, 0)
        XCTAssertLessThanOrEqual(window.frame.maxY, 0)
    }

    func testReduceTransparencyChangesMaterialWithoutChangingGeometry() {
        _ = NSApplication.shared
        let controller = LauncherThemeController()

        for design in LauncherDesign.allCases {
            var preferences = LauncherAppearancePreferences.defaults(design: design)
            preferences.mode = .light
            let standard = controller.descriptor(
                for: preferences,
                reducedTransparency: false,
                increasedContrast: false
            )
            let reduced = controller.descriptor(
                for: preferences,
                reducedTransparency: true,
                increasedContrast: false
            )

            assertSameGeometry(standard, reduced, design: design)
            if design == .minimal {
                XCTAssertEqual(reduced.surface, .opaque)
                XCTAssertNotEqual(standard.surface, reduced.surface)
            } else {
                XCTAssertEqual(reduced.surface, .glass)
                XCTAssertEqual(standard.surface, reduced.surface)
            }
        }
    }

    func testDefaultLauncherDesignIsLiquidGlass() {
        let preferences = AppPreferences(defaults: makeDefaults())
        XCTAssertEqual(preferences.appearance.design, .liquidGlass)
    }

    func testAppearanceSanitizationClampsOriginToVisibleFrame() {
        var preferences = LauncherAppearancePreferences.defaults()
        preferences.originX = -1
        preferences.originY = -1
        preferences.sanitize()
        XCTAssertEqual(preferences.originX, 0)
        XCTAssertEqual(preferences.originY, 0)

        preferences.originX = 1.8
        preferences.originY = 0.8
        preferences.sanitize()
        XCTAssertEqual(preferences.originX, 1)
        XCTAssertEqual(preferences.originY, 0.8)

        preferences.originX = .nan
        preferences.originY = .infinity
        preferences.sanitize()
        XCTAssertEqual(preferences.originX, LauncherAppearancePreferences.defaultOriginX)
        XCTAssertEqual(preferences.originY, LauncherAppearancePreferences.defaultOriginY)
    }

    func testAppearanceLayoutComparisonIgnoresOrigin() {
        var moved = LauncherAppearancePreferences.defaults()
        moved.originX = 0.1
        moved.originY = 0.9
        XCTAssertTrue(moved.hasSameLayout(as: .defaults()))

        var restyled = moved
        restyled.design = .minimal
        XCTAssertFalse(moved.hasSameLayout(as: restyled))
    }

    func testAppDefaultsHideRecentSelectionsForAnEmptyQueryAndPersistOptIn() {
        let defaults = makeDefaults()
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertFalse(preferences.recentItemsEnabled)
        XCTAssertFalse(preferences.searchPreferences.recentItemsEnabled)

        preferences.recentItemsEnabled = true

        let optedIn = AppPreferences(defaults: defaults)
        XCTAssertTrue(optedIn.recentItemsEnabled)
        XCTAssertTrue(optedIn.searchPreferences.recentItemsEnabled)
    }

    func testWebSearchDefaultsToGoogleAndKeepsAnEarlierOptOut() {
        let defaults = makeDefaults()
        XCTAssertEqual(AppPreferences(defaults: defaults).webSearchEngine, .google)

        let optedOut = makeDefaults()
        optedOut.set(false, forKey: "search.webSearchFallbackEnabled")
        XCTAssertEqual(AppPreferences(defaults: optedOut).webSearchEngine, .off)

        let preferences = AppPreferences(defaults: defaults)
        preferences.webSearchEngine = .duckDuckGo
        XCTAssertEqual(AppPreferences(defaults: defaults).webSearchEngine, .duckDuckGo)
    }

    func testAppearancePersistsWithoutRestart() {
        let defaults = makeDefaults()
        let preferences = AppPreferences(defaults: defaults)
        var changed = preferences.appearance
        changed.design = .minimal
        changed.mode = .dark
        changed.visibleResultCount = 10
        preferences.appearance = changed

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.appearance, changed)
    }

    func testRetiredAppearanceDesignFallsBackWithoutResettingOtherChoices() throws {
        let defaults = makeDefaults()
        let storedValue: [String: Any] = [
            "design": "retired-design",
            "mode": "dark",
            "visibleResultCount": 10,
            "screen": "pointer",
            "verticalPosition": 0.25,
            "showsSubtitles": false,
            "showsShortcuts": false,
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: storedValue,
            format: .binary,
            options: 0
        )
        defaults.set(data, forKey: "appearance.configuration.v1")

        let preferences = AppPreferences(defaults: defaults)

        XCTAssertEqual(preferences.appearance.design, .liquidGlass)
        XCTAssertEqual(preferences.appearance.mode, .dark)
        XCTAssertEqual(preferences.appearance.visibleResultCount, 10)
        XCTAssertEqual(preferences.appearance.screen, .pointer)
        XCTAssertEqual(preferences.appearance.originX, LauncherAppearancePreferences.defaultOriginX)
        XCTAssertEqual(preferences.appearance.originY, 0.25)
        XCTAssertFalse(preferences.appearance.showsSubtitles)
        XCTAssertFalse(preferences.appearance.showsShortcuts)
    }

    func testAppearanceMigratesLegacyVerticalPositionToCenteredOrigin() throws {
        let defaults = makeDefaults()
        let storedValue: [String: Any] = [
            "design": "liquidGlass",
            "mode": "system",
            "visibleResultCount": 7,
            "screen": "active",
            "verticalPosition": 0.32,
            "showsSubtitles": true,
            "showsShortcuts": true,
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: storedValue,
            format: .binary,
            options: 0
        )
        defaults.set(data, forKey: "appearance.configuration.v1")

        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.appearance.originX, 0.5)
        XCTAssertEqual(preferences.appearance.originY, 0.32)
    }

    func testAppearancePersistsNormalizedOriginWithoutWritingVerticalPosition() throws {
        let defaults = makeDefaults()
        let preferences = AppPreferences(defaults: defaults)
        var changed = preferences.appearance
        changed.originX = 0.2
        changed.originY = 0.65
        preferences.appearance = changed

        let reloaded = AppPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.appearance.originX, 0.2)
        XCTAssertEqual(reloaded.appearance.originY, 0.65)

        let stored = try XCTUnwrap(defaults.data(forKey: "appearance.configuration.v1"))
        let decoded = try PropertyListSerialization.propertyList(
            from: stored,
            options: [],
            format: nil
        ) as? [String: Any]
        XCTAssertNil(decoded?["verticalPosition"])
        XCTAssertEqual(decoded?["originX"] as? Double, 0.2)
        XCTAssertEqual(decoded?["originY"] as? Double, 0.65)
    }

    func testPositionedFrameUsesNormalizedOriginAndClampsToVisibleFrame() {
        let visible = NSRect(x: 100, y: 48, width: 1_440, height: 900)
        let width: CGFloat = 640
        let height: CGFloat = 58

        let centered = LauncherPanelGeometry.positionedFrame(
            in: visible,
            preferredWidth: width,
            height: height,
            originX: 0.5,
            originY: 0.18
        )
        XCTAssertEqual(centered.midX, visible.midX, accuracy: 0.001)
        XCTAssertEqual(centered.maxY, visible.maxY - visible.height * 0.18, accuracy: 0.001)
        XCTAssertEqual(centered.width, width)
        XCTAssertEqual(centered.height, height)

        let right = LauncherPanelGeometry.positionedFrame(
            in: visible,
            preferredWidth: width,
            height: height,
            originX: 1,
            originY: 0
        )
        XCTAssertEqual(right.maxX, visible.maxX, accuracy: 0.001)
        XCTAssertEqual(right.maxY, visible.maxY, accuracy: 0.001)

        let overflowing = LauncherPanelGeometry.positionedFrame(
            in: visible,
            preferredWidth: width,
            height: height,
            originX: -0.4,
            originY: 1.4
        )
        XCTAssertGreaterThanOrEqual(overflowing.minX, visible.minX)
        XCTAssertLessThanOrEqual(overflowing.maxX, visible.maxX)
        XCTAssertGreaterThanOrEqual(overflowing.minY, visible.minY)
        XCTAssertLessThanOrEqual(overflowing.maxY, visible.maxY)

        let clamped = LauncherPanelGeometry.clamped(
            NSRect(x: visible.maxX + 80, y: visible.minY - 40, width: width, height: height),
            to: visible
        )
        XCTAssertEqual(clamped.maxX, visible.maxX, accuracy: 0.001)
        XCTAssertEqual(clamped.minY, visible.minY, accuracy: 0.001)

        let placed = LauncherPanelGeometry.positionedFrame(
            in: visible,
            preferredWidth: width,
            height: height,
            originX: 0.2,
            originY: 0.4
        )
        let origin = LauncherPanelGeometry.normalizedOrigin(for: placed, in: visible)
        XCTAssertEqual(origin.x, 0.2, accuracy: 0.001)
        XCTAssertEqual(origin.y, 0.4, accuracy: 0.001)
    }

    /// A launcher dragged to within a few points of the middle used to stay there, so it
    /// opened visibly off-center on every display.
    func testPanelsNearTheHorizontalCenterOpenAndSettleCentered() {
        let laptop = NSRect(x: 0, y: 0, width: 1_440, height: 870)
        let external = NSRect(x: 1_440, y: -150, width: 1_680, height: 1_020)
        let width: CGFloat = 550
        let height: CGFloat = 55
        let snap = LauncherPanelGeometry.horizontalCenterSnapDistance
        XCTAssertEqual(snap, 20)

        // An origin saved 16 points right of center on the external display.
        let savedOriginX = 581.0 / 1_130.0
        for visible in [laptop, external] {
            let opened = LauncherPanelGeometry.positionedFrame(
                in: visible,
                preferredWidth: width,
                height: height,
                originX: savedOriginX,
                originY: 0.18
            )
            XCTAssertEqual(opened.midX, visible.midX, accuracy: 0.001)
        }

        let farOrigin = 0.5 + (snap + 1) / (laptop.width - width)
        let off = LauncherPanelGeometry.positionedFrame(
            in: laptop,
            preferredWidth: width,
            height: height,
            originX: farOrigin,
            originY: 0.18
        )
        XCTAssertEqual(off.midX - laptop.midX, snap + 1, accuracy: 0.001)

        let dropped = NSRect(x: laptop.midX - width / 2 - 12, y: 600, width: width, height: height)
        let settled = LauncherPanelGeometry.committedPlacement(frame: dropped, visibleFrame: laptop)
        XCTAssertEqual(settled.frame.midX, laptop.midX, accuracy: 0.001)
        XCTAssertEqual(settled.originX, 0.5, accuracy: 0.000_001)
        XCTAssertEqual(settled.frame.minY, dropped.minY)

        let placedAside = NSRect(x: 200, y: 600, width: width, height: height)
        let kept = LauncherPanelGeometry.committedPlacement(frame: placedAside, visibleFrame: laptop)
        XCTAssertEqual(kept.frame, placedAside)
    }

    func testDraggableChromeExcludesSearchFieldAndResults() {
        // Chrome mouse-downs are handed to Window Server via performDrag(with:). The search
        // field and result rows must keep their own tracking, or typing and selection break.
        let searchField = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        let results = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
        let document = NSView(frame: results.bounds)
        results.documentView = document
        let chrome = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))

        XCTAssertTrue(
            LauncherPanelGeometry.isDraggableChrome(
                hitView: chrome,
                searchField: searchField,
                resultsView: results
            )
        )
        XCTAssertTrue(
            LauncherPanelGeometry.isDraggableChrome(
                hitView: nil,
                searchField: searchField,
                resultsView: results
            )
        )
        XCTAssertFalse(
            LauncherPanelGeometry.isDraggableChrome(
                hitView: searchField,
                searchField: searchField,
                resultsView: results
            )
        )
        XCTAssertFalse(
            LauncherPanelGeometry.isDraggableChrome(
                hitView: document,
                searchField: searchField,
                resultsView: results
            )
        )
    }

    func testLauncherPanelStaysMovableSoWindowServerCanDragIt() {
        let controller = LauncherPanelController()
        XCTAssertTrue(controller.visibilityIsolationWindow.isMovable)
        XCTAssertFalse(controller.visibilityIsolationWindow.isMovableByWindowBackground)
    }

    func testCalculatorPreferenceMigrationPreservesOldEnablement() throws {
        let defaults = makeDefaults()
        let oldValue = try PropertyListSerialization.data(
            fromPropertyList: ["enabled": false],
            format: .binary,
            options: 0
        )
        defaults.set(oldValue, forKey: "calculator.configuration.v1")

        let preferences = AppPreferences(defaults: defaults)
        XCTAssertFalse(preferences.calculator.enabled)
        XCTAssertEqual(preferences.calculator.significantDigits, 12)
        XCTAssertFalse(preferences.calculator.usesGroupingSeparator)
    }

    func testSettingsSearchMatchesNavigationTerms() {
        XCTAssertEqual(PreferencesSection.privacy.title, "Permissions")
        XCTAssertFalse(SettingsSearchItem.all.contains { $0.id == "menu-bar" })
        for (query, section) in [
            ("liquid", PreferencesSection.appearance),
            ("hotkey", .general),
            ("automation", .privacy),
        ] {
            XCTAssertTrue(
                SettingsSearchItem.all.contains { $0.destination.section == section && $0.matches(query) },
                query
            )
        }
    }

    func testSettingsShellUsesCherrySceneGeometry() {
        XCTAssertEqual(SettingsShellLayout.sidebarWidth, 209)
        XCTAssertEqual(SettingsShellLayout.contentWidth, 980)
        XCTAssertEqual(SettingsShellLayout.searchFieldControlSize, .extraLarge)
        XCTAssertEqual(SettingsShellLayout.sidebarLabelFontSize, 14)
        XCTAssertEqual(
            SettingsShellLayout.searchFieldFontSize,
            SettingsShellLayout.sidebarLabelFontSize
        )
        XCTAssertEqual(SettingsShellLayout.sidebarRowContentHeight, 28)
        XCTAssertEqual(SettingsShellLayout.sidebarIconCanvasSize, 18)
        XCTAssertEqual(SettingsShellLayout.sidebarIconTrailingPadding, 3)
        XCTAssertEqual(SettingsWindowGeometry.initialContentSize.width, SettingsShellLayout.contentWidth)
        XCTAssertEqual(SettingsWindowGeometry.initialContentSize.height, 680)
    }

    func testLauncherDesignChooserShowsDesktopScreenshots() {
        XCTAssertEqual(LauncherDesign.allCases, [.minimal, .liquidGlass])
        XCTAssertEqual(LauncherDesignChooserLayout.designs, [.liquidGlass, .minimal])
        XCTAssertEqual(
            LauncherDesignChooserLayout.designs.map(\.title),
            ["Liquid Glass", "Minimal"]
        )
        XCTAssertEqual(LauncherDesignChooserLayout.accessibilityLabel, "Launcher Design")
        XCTAssertEqual(
            LauncherDesignChooserLayout.pickerWidth,
            LauncherDesignChooserLayout.thumbnailWidth * 2
                + LauncherDesignChooserLayout.thumbnailSpacing,
            accuracy: 0.001
        )
        XCTAssertEqual(
            LauncherDesignChooserLayout.neighbor(of: .liquidGlass, offset: 1),
            .minimal
        )
        XCTAssertNil(LauncherDesignChooserLayout.neighbor(of: .liquidGlass, offset: -1))
        XCTAssertEqual(
            LauncherDesignChooserLayout.neighbor(of: .minimal, offset: -1),
            .liquidGlass
        )
        XCTAssertNil(LauncherDesignChooserLayout.neighbor(of: .minimal, offset: 1))

        let artwork = LauncherDesignChooserLayout.artworkPixelSize
        XCTAssertEqual(
            LauncherDesignChooserLayout.thumbnailHeight / LauncherDesignChooserLayout.thumbnailWidth,
            artwork.height / artwork.width,
            accuracy: 0.001
        )
        XCTAssertEqual(LauncherDesignChooserLayout.thumbnailHeight, 84.141, accuracy: 0.001)
    }

    func testLauncherDesignArtworkUsesTheCloserFrames() throws {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Support/LauncherDesign")
        let expected: [String: CGSize] = [
            "LauncherDesignLiquidGlass.jpg": CGSize(width: 240, height: 159),
            "LauncherDesignMinimal.jpg": CGSize(width: 240, height: 168),
        ]
        for (name, size) in expected {
            let url = directory.appendingPathComponent(name)
            let image = try XCTUnwrap(NSImage(contentsOf: url))
            let rep = try XCTUnwrap(image.representations.first)
            XCTAssertEqual(rep.pixelsWide, Int(size.width), name)
            XCTAssertEqual(rep.pixelsHigh, Int(size.height), name)
            let fittedHeight = LauncherDesignChooserLayout.thumbnailWidth * size.height / size.width
            XCTAssertLessThanOrEqual(
                fittedHeight,
                LauncherDesignChooserLayout.thumbnailHeight + 0.01,
                "\(name) must fit the shared well without clipping"
            )
        }
    }

    func testLauncherDesignChooserKeepsSelectionChromeOnTheClickedCard() {
        XCTAssertTrue(LauncherDesignChooserLayout.disablesGroupFocusEffect)
        XCTAssertEqual(LauncherDesignChooserLayout.unselectedStrokeNSColor, .separatorColor)
        XCTAssertGreaterThan(
            LauncherDesignChooserLayout.selectedLineWidth,
            LauncherDesignChooserLayout.unselectedLineWidth
        )
        XCTAssertLessThan(
            LauncherDesignChooserLayout.thumbnailWidth,
            LauncherDesignChooserLayout.pickerWidth,
            "Selection chrome is one card, not the whole chooser"
        )
        XCTAssertLessThan(
            LauncherDesignChooserLayout.pickerWidth,
            SettingsShellLayout.contentWidth - SettingsShellLayout.sidebarWidth,
            "Chooser cards must not span the full Appearance row"
        )
    }

    func testSettingsSidebarUsesCherryStyleFilledSymbols() {
        let expectedSymbols: [PreferencesSection: String] = [
            .general: "gearshape.fill",
            .appearance: "paintbrush.fill",
            .search: "magnifyingglass",
            .files: "folder.fill",
            .calculator: "function",
            .clipboard: "clipboard.fill",
            .windows: "macwindow",
            .actions: "bolt.fill",
            .privacy: "hand.raised.fill",
            .about: "info.circle.fill",
        ]

        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: PreferencesSection.allCases.map { ($0, $0.symbol) }),
            expectedSymbols
        )
        for symbol in expectedSymbols.values {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
            let icon = SettingsSidebarSymbolImage.image(
                symbol: symbol,
                isSelected: false,
                windowIsKey: true
            )
            XCTAssertFalse(icon.isTemplate, "\(symbol) must not be retinted by the sidebar cell")
            XCTAssertEqual(
                icon.size,
                NSSize(
                    width: SettingsShellLayout.sidebarIconCanvasSize,
                    height: SettingsShellLayout.sidebarIconCanvasSize
                )
            )
            let selected = SettingsSidebarSymbolImage.image(
                symbol: symbol,
                isSelected: true,
                windowIsKey: true
            )
            XCTAssertNotEqual(icon.tiffRepresentation, selected.tiffRepresentation)
        }
    }

    func testSettingsSidebarTitlesFitOnOneLine() {
        let font = NSFont.systemFont(
            ofSize: SettingsShellLayout.sidebarLabelFontSize,
            weight: .medium
        )
        let widestTitle = PreferencesSection.allCases
            .map { ($0.title as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        // Row insets (20), icon (20), icon spacing (9), and a comfortable trailing margin.
        let availableTitleWidth = SettingsShellLayout.sidebarWidth - 20 - 20 - 9 - 16

        XCTAssertLessThanOrEqual(widestTitle, availableTitleWidth)
    }

    func testSettingsNativeSearchFieldUsesSelectorHeightAndProportionalText() {
        let field = NSSearchField()

        SettingsNativeSearchFieldAppearance.apply(to: field)

        XCTAssertEqual(field.controlSize, .extraLarge)
        XCTAssertEqual(field.intrinsicContentSize.height, 36)
        XCTAssertEqual(field.font?.pointSize, SettingsShellLayout.searchFieldFontSize)
    }

    func testLauncherVisibilitySessionTemporarilySuppressesOnlyOtherVisibleWindows() {
        let launcher = BroccoliAppTestWindows.panel(
            size: NSSize(width: 100, height: 40),
            deferred: true
        )
        let settings = BroccoliAppTestWindows.window(
            size: NSSize(width: 200, height: 160),
            styleMask: .titled,
            deferred: true
        )
        let alreadyHidden = BroccoliAppTestWindows.window(
            size: NSSize(width: 100, height: 100),
            styleMask: .titled,
            deferred: true
        )
        defer {
            launcher.orderOut(nil)
            settings.orderOut(nil)
            alreadyHidden.orderOut(nil)
        }

        launcher.orderFront(nil)
        settings.orderFront(nil)
        XCTAssertTrue(launcher.isVisible)
        XCTAssertTrue(settings.isVisible)
        XCTAssertFalse(alreadyHidden.isVisible)

        let session = LauncherWindowVisibilitySession()
        session.suppress(
            windows: [settings, alreadyHidden, launcher],
            excluding: launcher
        )

        XCTAssertTrue(launcher.isVisible)
        XCTAssertFalse(settings.isVisible)
        XCTAssertFalse(alreadyHidden.isVisible)
        XCTAssertEqual(session.suppressedWindowCount, 1)

        session.restore()
        XCTAssertTrue(settings.isVisible)
        XCTAssertFalse(alreadyHidden.isVisible)
        XCTAssertEqual(session.suppressedWindowCount, 0)
    }

    func testLauncherVisibilitySessionKeepsTheForegroundBroccoliWindowVisible() {
        let launcher = BroccoliAppTestWindows.panel(
            size: NSSize(width: 100, height: 40),
            deferred: true
        )
        let foregroundSettings = BroccoliAppTestWindows.window(
            size: NSSize(width: 200, height: 160),
            styleMask: .titled,
            deferred: true
        )
        let backgroundBroccoliWindow = BroccoliAppTestWindows.window(
            size: NSSize(width: 180, height: 140),
            styleMask: .titled,
            deferred: true
        )
        defer {
            launcher.orderOut(nil)
            foregroundSettings.orderOut(nil)
            backgroundBroccoliWindow.orderOut(nil)
        }

        launcher.orderFront(nil)
        backgroundBroccoliWindow.orderFront(nil)
        foregroundSettings.orderFront(nil)

        let session = LauncherWindowVisibilitySession()
        session.suppress(
            windows: [foregroundSettings, backgroundBroccoliWindow, launcher],
            excluding: launcher,
            preserving: foregroundSettings
        )

        XCTAssertTrue(launcher.isVisible)
        XCTAssertTrue(foregroundSettings.isVisible)
        XCTAssertFalse(backgroundBroccoliWindow.isVisible)
        XCTAssertEqual(session.suppressedWindowCount, 1)

        session.restore()
        XCTAssertTrue(foregroundSettings.isVisible)
        XCTAssertTrue(backgroundBroccoliWindow.isVisible)
    }

    func testIgnoredApplicationSelectionCopyPluralizesImmediateResult() {
        XCTAssertNil(IgnoredApplicationsCopy.invalidSelectionMessage(count: 0))
        XCTAssertEqual(
            IgnoredApplicationsCopy.invalidSelectionMessage(count: 1),
            "1 selected application did not provide a valid bundle identifier and was not added."
        )
        XCTAssertEqual(
            IgnoredApplicationsCopy.invalidSelectionMessage(count: 2),
            "2 selected applications did not provide a valid bundle identifier and were not added."
        )
    }

    func testSettingsShellKeepsToolbarHistoryAndSelectionSynchronized() {
        let shell = SettingsShellModel()

        XCTAssertEqual(shell.selection, .general)
        XCTAssertEqual(shell.destination, .section(.general))
        XCTAssertEqual(shell.destination.title, "General")
        XCTAssertFalse(shell.canGoBack)
        XCTAssertFalse(shell.canGoForward)

        shell.navigate(to: .launcherPreview)
        XCTAssertEqual(shell.selection, .appearance)
        XCTAssertEqual(shell.destination, .launcherPreview)
        XCTAssertEqual(shell.destination.title, "Launcher Preview")
        XCTAssertTrue(shell.canGoBack)
        XCTAssertFalse(shell.canGoForward)

        shell.goBack()
        XCTAssertEqual(shell.destination, .section(.general))
        XCTAssertFalse(shell.canGoBack)
        XCTAssertTrue(shell.canGoForward)

        shell.goForward()
        XCTAssertEqual(shell.destination, .launcherPreview)
        XCTAssertTrue(shell.canGoBack)
        XCTAssertFalse(shell.canGoForward)
    }

    func testSettingsShellSectionChangeResetsSearch() {
        let shell = SettingsShellModel()

        shell.searchQuery = "preview"
        shell.isSearchPresented = true

        shell.navigate(to: .launcherPreview)
        shell.selectSection(.files)
        XCTAssertEqual(shell.searchQuery, "")
        XCTAssertFalse(shell.isSearchPresented)
        XCTAssertEqual(shell.selection, .files)
        XCTAssertEqual(shell.destination, .section(.files))
        XCTAssertFalse(shell.canGoBack)
        XCTAssertFalse(shell.canGoForward)
    }

    func testSettingsShellCanKeepCherrySearchWhileChangingVisibleSelection() {
        let shell = SettingsShellModel()
        shell.searchQuery = "clipboard"

        shell.selectSection(.clipboard, clearingSearch: false)

        XCTAssertEqual(shell.selection, .clipboard)
        XCTAssertEqual(shell.destination, .section(.clipboard))
        XCTAssertEqual(shell.searchQuery, "clipboard")
    }

    func testSettingsPaneRestorationRoundTripsAndRejectsUnknownValues() {
        let suite = "BroccoliSettingsPaneTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(SettingsPaneRestoration.restoredSection(from: defaults), .general)
        SettingsPaneRestoration.save(.windows, to: defaults)
        XCTAssertEqual(SettingsPaneRestoration.restoredSection(from: defaults), .windows)

        defaults.set("missing-pane", forKey: SettingsPaneRestoration.defaultsKey)
        XCTAssertEqual(SettingsPaneRestoration.restoredSection(from: defaults), .general)
    }

    func testSettingsShellStartsOnRestoredPaneAndPersistsNavigation() {
        let shell = SettingsShellModel(initialSection: .appearance)
        var persisted: [PreferencesSection] = []
        shell.selectionDidChange = { persisted.append($0) }

        XCTAssertEqual(shell.selection, .appearance)
        XCTAssertEqual(shell.destination, .section(.appearance))
        XCTAssertEqual(shell.destination.title, "Appearance")

        shell.selectSection(.windows)
        shell.navigate(to: .automation)
        shell.goBack()

        XCTAssertEqual(persisted, [.windows, .privacy, .windows])
    }

    func testSettingsShellNativeSearchClearsSidebarSelection() {
        let shell = SettingsShellModel()

        XCTAssertEqual(shell.sidebarSelection, .general)

        shell.searchQuery = "preview"
        XCTAssertNil(shell.sidebarSelection)

        shell.searchQuery = ""
        XCTAssertEqual(shell.sidebarSelection, .general)
    }

    func testApplicationBundleRunsInTheBackgroundUntilSettingsOpens() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let infoURL = repositoryRoot.appendingPathComponent("Support/Info.plist")
        let data = try Data(contentsOf: infoURL)
        let info = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )

        XCTAssertEqual(info["LSUIElement"] as? Bool, true)
        XCTAssertEqual(info["CFBundleIconName"] as? String, "Broccoli")
    }

    func testApplicationPresentationModeTracksSettingsWithoutChangingDuringTermination() {
        var lifecycle = ApplicationLifecycleState()
        XCTAssertEqual(lifecycle.presentationMode, .background)

        lifecycle.beginSettingsPresentation()
        XCTAssertEqual(lifecycle.presentationMode, .settings)

        lifecycle.endSettingsPresentation()
        XCTAssertEqual(lifecycle.presentationMode, .background)

        lifecycle.beginSettingsPresentation()
        lifecycle.beginTermination()
        lifecycle.endSettingsPresentation()

        XCTAssertTrue(lifecycle.isTerminating)
        XCTAssertEqual(lifecycle.presentationMode, .settings)
    }

    func testApplicationIconControllerRestoresAdaptiveBundleArtwork() {
        var appliedImages: [NSImage?] = []
        let controller = ApplicationIconController(imageSetter: { appliedImages.append($0) })
        controller.restoreBundleIcon()
        controller.restoreBundleIcon()
        XCTAssertEqual(appliedImages.count, 2)
        XCTAssertTrue(appliedImages.allSatisfy { $0 == nil },
            "Dock artwork must come from the adaptive bundle, without a flattened PNG override")
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "BroccoliAppTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func assertSameGeometry(
        _ lhs: LauncherThemeDescriptor,
        _ rhs: LauncherThemeDescriptor,
        design: LauncherDesign,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(lhs.width, rhs.width, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.cornerRadius, rhs.cornerRadius, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.searchHeight, rhs.searchHeight, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.rowHeight, rhs.rowHeight, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.searchFontSize, rhs.searchFontSize, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.searchMetrics, rhs.searchMetrics, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.searchHorizontalInset, rhs.searchHorizontalInset, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.searchVerticalInset, rhs.searchVerticalInset, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.resultHorizontalInset, rhs.resultHorizontalInset, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.resultTopInset, rhs.resultTopInset, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.resultBottomInset, rhs.resultBottomInset, "\(design)", file: file, line: line)
        XCTAssertEqual(lhs.rowSpacing, rhs.rowSpacing, "\(design)", file: file, line: line)
    }

    private func assertColor(
        _ color: NSColor,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        alpha: CGFloat,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let resolved = color.usingColorSpace(.deviceRGB) else {
            return XCTFail("Expected an RGB color", file: file, line: line)
        }
        XCTAssertEqual(resolved.redComponent, red, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(resolved.greenComponent, green, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(resolved.blueComponent, blue, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(resolved.alphaComponent, alpha, accuracy: 0.001, file: file, line: line)
    }

    private func assertColor(
        _ color: NSColor,
        equals expectedColor: NSColor,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let resolved = color.usingColorSpace(.deviceRGB),
              let expected = expectedColor.usingColorSpace(.deviceRGB) else {
            return XCTFail("Expected RGB colors", file: file, line: line)
        }
        XCTAssertEqual(
            resolved.redComponent,
            expected.redComponent,
            accuracy: 0.001,
            file: file,
            line: line
        )
        XCTAssertEqual(
            resolved.greenComponent,
            expected.greenComponent,
            accuracy: 0.001,
            file: file,
            line: line
        )
        XCTAssertEqual(
            resolved.blueComponent,
            expected.blueComponent,
            accuracy: 0.001,
            file: file,
            line: line
        )
        XCTAssertEqual(
            resolved.alphaComponent,
            expected.alphaComponent,
            accuracy: 0.001,
            file: file,
            line: line
        )
    }
}

private final class TableRows: NSObject, NSTableViewDataSource {
    let count: Int
    init(count: Int) { self.count = count }
    func numberOfRows(in tableView: NSTableView) -> Int { count }
}
