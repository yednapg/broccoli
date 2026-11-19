import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// Liquid Glass rows replicate the reference interface's, measured against it on macOS 27: a neutral 56-point
/// band inset 10 points from the panel's sides with 18-point circular corners, a 45-point icon
/// column whose app-icon body starts 17.5 points in, titles from 71.5 points, and the header
/// rule 56 points down and 20 points from each side. The live launcher and its Settings
/// preview lay rows out identically.
@MainActor
final class LauncherNativeRowTests: XCTestCase {
    func testLiquidGlassRowMetricsMatchNative() {
        typealias Metrics = LauncherLiquidGlassMetrics
        XCTAssertEqual(Metrics.resultSelectionHorizontalInset, 10)
        XCTAssertEqual(Metrics.resultHorizontalInset, 4, "Plus NSTableView's 6-point full-width cell inset")
        XCTAssertEqual(Metrics.resultSelectionHeight, 56)
        XCTAssertEqual(Metrics.resultSelectionVerticalInset, 0)
        XCTAssertEqual(Metrics.resultSelectionCornerRadius, 18)
        XCTAssertEqual(Metrics.resultSelectionCornerCurve, .circular)
        XCTAssertEqual(Metrics.darkSelectionLift, 35.0 / 255)
        XCTAssertEqual(Metrics.lightSelectionOpacity, 0.11)
        XCTAssertEqual(Metrics.resultIconSize, 45)
        XCTAssertEqual(Metrics.resultIconBody, 36.5)
        XCTAssertEqual(Metrics.resultIconVisibleLeadingInset, 17.5)
        XCTAssertEqual(Metrics.resultTitleLeadingInset, 71.5)
        XCTAssertEqual(Metrics.resultIconSlotLeadingInset, 3)
        XCTAssertEqual(Metrics.resultTitleSpacingAfterIconSlot, 12.5)
        XCTAssertEqual(Metrics.resultTrailingInset, 18)
        XCTAssertEqual(Metrics.resultSettingsBadgeSize, 18)
        XCTAssertEqual(Metrics.resultSymbolGlyphSize, 18 * 36.5 / 34, accuracy: 0.0001)
        XCTAssertEqual(Metrics.separatorTopInset, 56)
        XCTAssertEqual(Metrics.separatorHorizontalInset, 20)
        XCTAssertEqual(Metrics.separatorThickness, 1)
        // Search keeps its capsule height while result rows keep the reference interface's measured pitch.
        let theme = LauncherThemeController().descriptor(for: .defaults(design: .liquidGlass))
        XCTAssertEqual(theme.searchHeight, 57)
        XCTAssertEqual(theme.rowHeight, 56)
        XCTAssertEqual(theme.resultSelectionVerticalInset * 2 + Metrics.resultSelectionHeight, theme.rowHeight)
    }

    func testLiveLauncherAndPreviewShareNativeRowGeometry() throws {
        _ = NSApplication.shared
        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = mode
            let theme = LauncherThemeController().descriptor(
                for: preferences, reducedTransparency: false, increasedContrast: false)
            let results = LauncherPreviewFixture.standard.results

            let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
            controller.applyAppearance(preferences)
            controller.showForAutomatedTests()
            defer { controller.dismiss(notify: false) }
            controller.setMode(.main, initialQuery: "screen")
            // The fixture spans three kinds, so the launcher shows their chips above the rows.
            controller.apply(results, categoryChips: LauncherCategoryChips(
                categories: LauncherResultCategory.categories(in: results), active: nil))
            let live = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
            live.layoutSubtreeIfNeeded()
            try assertNativeRows(in: live, theme: theme, "live \(mode)")

            let preview = LauncherPreviewContentView(
                descriptor: theme, fixture: .standard,
                iconProvider: LauncherPreviewIconProvider(), interactive: true)
            preview.prepareForCapture()
            try assertNativeRows(in: preview, theme: theme, "preview \(mode)")
        }
    }

    func testNeutralBandKeepsRowColorsAndIncreaseContrastKeepsTheAccent() throws {
        _ = NSApplication.shared
        let result = try XCTUnwrap(LauncherPreviewFixture.standard.results.first)
        for dark in [false, true] {
            for contrast in [false, true] {
                var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
                preferences.mode = dark ? .dark : .light
                let theme = LauncherThemeController().descriptor(
                    for: preferences, reducedTransparency: false, increasedContrast: contrast)
                let label = "dark \(dark) contrast \(contrast)"
                let row = ResultRowView()
                row.frame = NSRect(x: 0, y: 0, width: 620, height: theme.rowHeight)
                row.configure(
                    result: result, icon: LauncherPreviewIconProvider().image(for: result.entry),
                    confirmation: false, row: 0, selected: false, theme: theme)
                let fields = row.subviews.compactMap { $0 as? NSTextField }
                let title = try XCTUnwrap(fields.first { $0.stringValue == theme.displayedTitle(for: result.entry) })
                let shortcut = try XCTUnwrap(fields.first {
                    $0.stringValue == LauncherNumericShortcut.label(forRow: 0, visibleResultCount: theme.visibleResultCount)
                })
                let unselectedTitle = try XCTUnwrap(title.textColor)
                if dark {
                    // The reference interface's Dark titles are pure white.
                    let white = try XCTUnwrap(unselectedTitle.usingColorSpace(.sRGB))
                    XCTAssertEqual(white.redComponent, 1, label)
                    XCTAssertEqual(white.blueComponent, 1, label)
                    XCTAssertEqual(white.alphaComponent, 1, label)
                } else {
                    XCTAssertTrue(unselectedTitle.isEqual(NSColor.labelColor), label)
                }
                let band = row.selectionBandView
                XCTAssertEqual(band.layer?.backgroundColor?.alpha ?? 1, 0, label)

                XCTAssertNil(LauncherInkBlend.applied(to: band), label)
                row.setSelected(true)
                XCTAssertEqual(LauncherInkBlend.applied(to: band), dark && !contrast ? .plusLighter : nil, label)
                XCTAssertNil(LauncherInkBlend.applied(to: row), label)
                XCTAssertNil(LauncherInkBlend.applied(to: title), label)
                for icon in row.subviews.compactMap({ $0 as? NSImageView }) {
                    XCTAssertNil(LauncherInkBlend.applied(to: icon), label)
                }
                row.effectiveAppearance.performAsCurrentDrawingAppearance {
                    XCTAssertEqual(band.layer?.backgroundColor, theme.selectionColor.cgColor, label)
                }
                XCTAssertEqual(row.layer?.backgroundColor?.alpha ?? 1, 0, "The band, not the cell, carries the selection. \(label)")
                if contrast {
                    XCTAssertTrue(theme.selectionColor.isEqual(NSColor.controlAccentColor), label)
                    XCTAssertTrue(title.textColor?.isEqual(LauncherSemanticInk.accentText) == true, label)
                    XCTAssertTrue(shortcut.textColor?.isEqual(LauncherSemanticInk.accentText) == true, label)
                } else {
                    let selection = try XCTUnwrap(theme.selectionColor.usingColorSpace(.sRGB))
                    XCTAssertEqual(selection.redComponent, dark ? 35.0 / 255 : 0, accuracy: 0.0001, label)
                    XCTAssertEqual(selection.greenComponent, dark ? 35.0 / 255 : 0, accuracy: 0.0001, label)
                    XCTAssertEqual(selection.alphaComponent, dark ? 1 : 0.11, accuracy: 0.0001, label)
                    XCTAssertTrue(title.textColor?.isEqual(unselectedTitle) == true, "Selected titles keep their color. \(label)")
                    XCTAssertTrue(shortcut.textColor?.isEqual(LauncherSemanticInk.secondary) == true, label)
                }
                row.setSelected(false)
                XCTAssertNil(LauncherInkBlend.applied(to: band), label)
            }
        }
    }

    /// Minimal keeps its edge-to-edge accent row, its geometry, and its selected text colors.
    func testMinimalSelectionAndRowGeometryAreUnchanged() throws {
        _ = NSApplication.shared
        for mode in [LauncherAppearanceMode.light, .dark] {
            for contrast in [false, true] {
                var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
                preferences.mode = mode
                let theme = LauncherThemeController().descriptor(
                    for: preferences, reducedTransparency: false, increasedContrast: contrast)
                let label = "\(mode) contrast \(contrast)"
                XCTAssertTrue(theme.selectionColor.isEqual(NSColor.controlAccentColor), label)
                XCTAssertTrue(theme.selectedTextColor.isEqual(LauncherSemanticInk.accentText), label)
                XCTAssertTrue(theme.selectionRecolorsContent, label)
                XCTAssertTrue(theme.resultTitleColor.isEqual(NSColor.labelColor), label)
                XCTAssertEqual(theme.resultHorizontalInset, 0, label)
                XCTAssertEqual(theme.resultSelectionCornerRadius, 0, label)
                XCTAssertEqual(theme.resultSelectionVerticalInset, 0, label)
                XCTAssertEqual(theme.headerSeparatorTopInset, 54, label)
                XCTAssertEqual(theme.headerSeparatorLeadingInset, 12, label)
                XCTAssertNil(theme.searchFieldInkBlend, label)
                XCTAssertNil(theme.searchAccessoryInkCeiling, label)
                let lightRule = try XCTUnwrap(theme.headerSeparatorColor.usingColorSpace(.sRGB))
                if mode == .light { XCTAssertEqual(lightRule.alphaComponent, 0.25, accuracy: 0.0001, label) }
            }
        }

        let theme = LauncherThemeController().descriptor(for: .defaults(design: .minimal))
        let result = try XCTUnwrap(LauncherPreviewFixture.standard.results.first)
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: 538, height: theme.rowHeight)
        row.configure(
            result: result, icon: LauncherPreviewIconProvider().image(for: result.entry),
            confirmation: false, row: 0, selected: true, theme: theme)
        row.layoutSubtreeIfNeeded()
        XCTAssertEqual(row.selectionBandView.layer?.backgroundColor?.alpha ?? 1, 0, "Minimal selects the table row")
        let title = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == result.entry.title })
        XCTAssertTrue(title.textColor?.isEqual(LauncherSemanticInk.accentText) == true)
        XCTAssertEqual(
            title.alignmentRect(forFrame: title.frame).minX + LauncherMinimalMetrics.resultTableHorizontalInset,
            LauncherMinimalMetrics.resultTextLeadingInset,
            accuracy: 0.001
        )
    }

    func testLiquidGlassShowsAtMostSevenRows() {
        var glassPreferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        var minimalPreferences = LauncherAppearancePreferences.defaults(design: .minimal)
        glassPreferences.visibleResultCount = 9
        minimalPreferences.visibleResultCount = 9
        let glass = LauncherThemeController().descriptor(for: glassPreferences)
        let minimal = LauncherThemeController().descriptor(for: minimalPreferences)
        XCTAssertEqual(glassPreferences.visibleResultCount, 9, "The stored preference stays 3...10")
        XCTAssertEqual(glass.visibleResultCount, 7)
        XCTAssertEqual(minimal.visibleResultCount, 9)
        XCTAssertEqual(glass.panelHeight(resultCount: 9), glass.panelHeight(resultCount: 7))
        XCTAssertEqual(glass.resultsViewportHeight(resultCount: 9), glass.resultsViewportHeight(resultCount: 7))
        XCTAssertGreaterThan(glass.resultsDocumentHeight(resultCount: 9), glass.resultsViewportHeight(resultCount: 9))
        XCTAssertEqual(
            minimal.resultsViewportHeight(resultCount: 9),
            CGFloat(9) * (minimal.rowHeight + minimal.rowSpacing)
        )

        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(glassPreferences)
        let fixtures = (0..<9).map { index in
            RankedResult(
                entry: SearchEntry(id: "fixture:\(index)", kind: .application, title: "Fixture \(index)", target: .none),
                score: 9 - index
            )
        }
        controller.setMode(.main, initialQuery: "fixture")
        controller.apply(fixtures)
        XCTAssertEqual(controller.listedResultIDs.count, 9, "Extra matches stay in the list and scroll")
        XCTAssertEqual(controller.currentPanelHeight, glass.panelHeight(resultCount: 9))
    }

    func testLiquidGlassApplicationRowShowsTheCatalogLocation() throws {
        _ = NSApplication.shared
        let path = "/Applications/Safari.app"
        let application = RankedResult(entry: SearchEntry(
            id: "app:\(path)", kind: .application, title: "Safari", subtitle: path,
            iconKey: path, target: .application(path: path, bundleIdentifier: "com.apple.Safari")
        ), score: 1)
        let volume = FileManager.default.displayName(atPath: "/")
        let location = try XCTUnwrap(LauncherApplicationLocation.line(for: application.entry))
        XCTAssertEqual(location, "\(volume) › Applications")
        XCTAssertFalse(location.contains("Safari"))
        XCTAssertNil(LauncherApplicationLocation.line(for: SearchEntry(
            id: "app:missing", kind: .application, title: "Safari", target: .none
        )))

        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.subtitleKinds.insert(.apps)
        let theme = LauncherThemeController().descriptor(for: preferences)
        let row = configuredRow(application, theme: theme, width: 620)
        let fields = row.subviews.compactMap { $0 as? NSTextField }
        let subtitle = try XCTUnwrap(fields.first { $0.stringValue == location })
        XCTAssertFalse(subtitle.isHidden)
        XCTAssertTrue(subtitle.textColor?.isEqual(theme.resultSubtitleColor) == true)
        let shortcut = try XCTUnwrap(fields.first { !$0.isHidden && $0.alignment == .right })
        XCTAssertFalse(shortcut.stringValue.isEmpty, "The shortcut column stays")
        XCTAssertLessThanOrEqual(subtitle.frame.maxX, shortcut.frame.minX + 0.5)
        XCTAssertEqual(row.accessibilityLabel(), "Safari")

        let setting = try XCTUnwrap(LauncherPreviewFixture.standard.results.first { $0.entry.kind == .systemSetting })
        let action = try XCTUnwrap(LauncherPreviewFixture.standard.results.first { $0.entry.kind == .action })
        let file = RankedResult(entry: SearchEntry(
            id: "file:/tmp/Notes.txt", kind: .file, title: "Notes.txt", subtitle: "/tmp",
            target: .file(path: "/tmp/Notes.txt", isDirectory: false)
        ), score: 0)
        let clip = RankedResult(entry: SearchEntry(
            id: "clip:1", kind: .clipboard, title: "Copied", subtitle: "Text · Today",
            target: .clipboardItem(id: "1")
        ), score: 0)
        for other in [setting, action, file, clip] {
            let otherRow = configuredRow(other, theme: theme, width: 620)
            let otherFields = otherRow.subviews.compactMap { $0 as? NSTextField }
            let detail = try XCTUnwrap(otherFields.dropFirst().first)
            XCTAssertEqual(detail.isHidden, other.entry.kind != .file, other.entry.id)
            if case .clipboardItem = other.entry.target {
                XCTAssertFalse(otherFields.contains { !$0.isHidden && $0.alignment == .right }, "Unselected clipboard items keep their existing shortcut behavior")
            } else {
                XCTAssertTrue(otherFields.contains { !$0.isHidden && $0.alignment == .right }, other.entry.id)
            }
        }

        preferences.design = .minimal
        let minimal = LauncherThemeController().descriptor(for: preferences)
        let minimalRow = configuredRow(application, theme: minimal, width: 538)
        let minimalSubtitle = try XCTUnwrap(minimalRow.subviews.compactMap { $0 as? NSTextField }.first { $0.font?.pointSize == 12 })
        XCTAssertEqual(minimalSubtitle.stringValue, location, "Both designs use the same application location")

        let preview = LauncherPreviewContentView(
            descriptor: theme, fixture: .standard, iconProvider: LauncherPreviewIconProvider(), interactive: false)
        preview.prepareForCapture()
        let previewTable = try XCTUnwrap(descendants(preview).compactMap { $0 as? NSTableView }.first)
        let previewApplication = try XCTUnwrap(previewTable.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ResultRowView)
        previewApplication.layoutSubtreeIfNeeded()
        let previewLocation = try XCTUnwrap(LauncherApplicationLocation.line(for: LauncherPreviewFixture.standard.results[0].entry))
        XCTAssertEqual(previewLocation, "\(volume) › System › Applications › Utilities")
        let previewFields = previewApplication.subviews.compactMap { $0 as? NSTextField }
        XCTAssertTrue(previewFields.contains { !$0.isHidden && $0.stringValue == previewLocation })
        XCTAssertEqual(previewApplication.accessibilityLabel(), "Screen Sharing")
        let previewSetting = try XCTUnwrap(previewTable.view(atColumn: 0, row: 1, makeIfNecessary: true) as? ResultRowView)
        let settingSubtitle = previewSetting.subviews.compactMap { $0 as? NSTextField }.filter { $0.alignment != .right }.dropFirst()
        XCTAssertTrue(settingSubtitle.allSatisfy(\.isHidden))
    }

    private func configuredRow(_ result: RankedResult, theme: LauncherThemeDescriptor, width: CGFloat) -> ResultRowView {
        let row = ResultRowView()
        row.frame = NSRect(x: 0, y: 0, width: width, height: theme.rowHeight)
        row.configure(
            result: result, icon: LauncherPreviewIconProvider().image(for: result.entry),
            confirmation: false, row: 0, selected: false, theme: theme)
        row.layoutSubtreeIfNeeded()
        return row
    }

    // MARK: - Helpers

    private func assertNativeRows(
        in root: NSView,
        theme: LauncherThemeDescriptor,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let table = try XCTUnwrap(descendants(root).compactMap { $0 as? NSTableView }.first, label, file: file, line: line)
        XCTAssertGreaterThan(table.numberOfRows, 1, label, file: file, line: line)
        XCTAssertEqual(table.rowHeight, 56, label, file: file, line: line)
        XCTAssertEqual(table.intercellSpacing.height, 0, label, file: file, line: line)
        let rowTop = theme.searchHeight + LauncherLiquidGlassMetrics.categoryRowHeight + theme.resultTopInset
        for rowIndex in 0..<min(table.numberOfRows, theme.visibleResultCount) {
            let cell = try XCTUnwrap(
                table.view(atColumn: 0, row: rowIndex, makeIfNecessary: true) as? ResultRowView,
                label, file: file, line: line)
            cell.layoutSubtreeIfNeeded()
            let top = rowTop + CGFloat(rowIndex) * theme.rowHeight
            let band = panelRect(cell.selectionBandView, in: root)
            XCTAssertEqual(band.minX, 10, accuracy: 0.001, "\(label) row \(rowIndex)", file: file, line: line)
            XCTAssertEqual(band.width, 620, accuracy: 0.001, "\(label) row \(rowIndex)", file: file, line: line)
            XCTAssertEqual(band.minY, top, accuracy: 0.001, "\(label) row \(rowIndex)", file: file, line: line)
            XCTAssertEqual(band.height, 56, accuracy: 0.001, "\(label) row \(rowIndex)", file: file, line: line)
            XCTAssertEqual(cell.selectionBandView.layer?.cornerRadius, 18, label, file: file, line: line)
            XCTAssertEqual(cell.selectionBandView.layer?.cornerCurve, .circular, label, file: file, line: line)

            let icon = try XCTUnwrap(cell.subviews.compactMap { $0 as? NSImageView }.first, label, file: file, line: line)
            let iconFrame = panelRect(icon, in: root)
            XCTAssertEqual(iconFrame.width, 45, accuracy: 0.001, label, file: file, line: line)
            XCTAssertEqual(iconFrame.minX, 13, accuracy: 0.001, "On a Retina pixel. \(label)", file: file, line: line)
            XCTAssertEqual(
                iconFrame.minX + (45 - LauncherLiquidGlassMetrics.resultIconBody) / 2, 17.5,
                accuracy: 0.25, "The app-icon body starts 17.5 points in. \(label)", file: file, line: line)
            XCTAssertEqual(iconFrame.midY, top + theme.rowHeight / 2, accuracy: 0.5, label, file: file, line: line)

            let labels = cell.subviews.compactMap { $0 as? NSTextField }
            let title = try XCTUnwrap(labels.first { !$0.isHidden && $0.alignment != .right }, label, file: file, line: line)
            // Detached previews use the main display, just as ResultRowView does.
            let scale = root.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            XCTAssertEqual(
                panelRect(title, in: root, alignment: true).minX + LauncherLiquidGlassMetrics.resultTitleInkInset,
                (71.5 * scale).rounded() / scale,
                accuracy: 0.001, "Titles start 71.5 points in. \(label)", file: file, line: line)
            if let shortcut = labels.first(where: { !$0.isHidden && $0.alignment == .right }) {
                XCTAssertEqual(panelRect(shortcut, in: root, alignment: true).maxX, 640 - 28, accuracy: 0.001, label, file: file, line: line)
            }
        }
        let rule = try XCTUnwrap(descendants(root).compactMap { $0 as? LauncherHeaderSeparatorView }.first, label, file: file, line: line)
        let ruleFrame = panelRect(rule, in: root)
        XCTAssertEqual(ruleFrame.minY, 56, accuracy: 0.001, label, file: file, line: line)
        XCTAssertEqual(ruleFrame.minX, 20, accuracy: 0.001, label, file: file, line: line)
        XCTAssertEqual(ruleFrame.maxX, 620, accuracy: 0.001, label, file: file, line: line)
        XCTAssertEqual(ruleFrame.height, 1, accuracy: 0.001, label, file: file, line: line)
    }

    /// A view's rect, or its alignment rect, measured from the panel's top-left corner.
    private func panelRect(_ view: NSView, in root: NSView, alignment: Bool = false) -> NSRect {
        let local = alignment ? view.alignmentRect(forFrame: view.frame) : view.frame
        let rect = (view.superview ?? view).convert(local, to: root)
        let top = root.isFlipped ? rect.minY : root.bounds.height - rect.maxY
        return NSRect(x: rect.minX, y: top, width: rect.width, height: rect.height)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
