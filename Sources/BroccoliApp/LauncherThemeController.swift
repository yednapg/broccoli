@preconcurrency import AppKit
import BroccoliCore

/// Shared text ink for translucent surfaces. Resolve in the drawing appearance so
/// the live launcher and its preview use the same foreground over native materials.
enum LauncherSemanticInk {
    static let secondaryOpacity: CGFloat = 0.72
    static let secondary = NSColor(name: "LauncherSecondaryInk") { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return (dark ? NSColor.white : NSColor.black).withAlphaComponent(secondaryOpacity)
    }

    // Match native accent selections, including white text on the blue band.
    // A custom contrast threshold incorrectly switched that selection to black.
    static let accentText = NSColor.alternateSelectedControlTextColor
}

/// The query and a complete calculator answer share one line only when both fit.
/// Live search and its Settings preview use the same font measurement and spacing.
@MainActor
enum LauncherInlineSuggestionLayout {
    static let queryGap: CGFloat = 8
    static let trailingPadding: CGFloat = 2

    static func suggestionOriginX(query: String, font: NSFont, textOriginX: CGFloat) -> CGFloat {
        let queryWidth = (query as NSString).size(withAttributes: [.font: font]).width
        return ceil(textOriginX + queryWidth + queryGap)
    }

    static func requiredWidth(
        query: String, suggestion: String, font: NSFont, textOriginX: CGFloat = 0
    ) -> CGFloat {
        let answerWidth = (suggestion as NSString).size(withAttributes: [.font: font]).width
        return suggestionOriginX(query: query, font: font, textOriginX: textOriginX)
            - textOriginX + ceil(answerWidth) + trailingPadding
    }

    static func fits(
        query: String, suggestion: String, font: NSFont,
        availableWidth: CGFloat, textOriginX: CGFloat = 0
    ) -> Bool {
        guard availableWidth.isFinite, availableWidth > 0,
              !query.contains(where: \.isNewline), !suggestion.contains(where: \.isNewline) else { return false }
        return requiredWidth(query: query, suggestion: suggestion, font: font, textOriginX: textOriginX)
            <= floor(availableWidth)
    }
}

/// Screen-space feedback while Window Server moves the launcher.
enum LauncherAlignmentMetrics {
    /// A stable screen-space target; dragging the launcher never changes these anchors.
    static let referenceOriginX = LauncherAppearancePreferences.defaultOriginX
    static let referenceOriginY = LauncherAppearancePreferences.defaultOriginY
    static let edgeOffset: CGFloat = 2
    static let lineWidth: CGFloat = 1.5
    static let dashLength: CGFloat = 6
    static let dashGap: CGFloat = 10
    static let grayLevel: CGFloat = 0.6
    static let opacity: CGFloat = 0.45
}

/// Minimal keeps its authored controls and typography in a 550-point shell.
/// The live panel and Settings preview share these metrics so text, icons, rows,
/// and vertical rhythm cannot shrink accidentally with the window.
enum LauncherMinimalMetrics {
    static let width: CGFloat = 550
    static let cornerRadius: CGFloat = 3
    /// The collapsed bar stays at this height. Result rows are shorter.
    static let searchHeight: CGFloat = 55
    static let rowHeight: CGFloat = 50
    static let searchFontSize: CGFloat = 26
    static let searchFontWeight = NSFont.Weight.regular
    /// The query, result icons, and header rule share this outer horizontal inset.
    /// Shortcuts and the clear button end the same distance from the right edge.
    static let contentHorizontalInset: CGFloat = 12
    static var searchHorizontalInset: CGFloat { contentHorizontalInset }
    /// The caret runs from the query font's ascender to its descender.
    static var searchCaretHeight: CGFloat {
        let font = NSFont.systemFont(ofSize: searchFontSize, weight: searchFontWeight)
        return font.ascender - font.descender
    }
    /// The bar leaves this much space above and below the caret, rounded to a Retina pixel.
    static var searchCaretMargin: CGFloat {
        ((searchHeight - searchCaretHeight) / 2 * 2).rounded() / 2
    }
    /// The caret's ink is this wide and centered on its insertion line.
    static let insertionPointWidth: CGFloat = 2
    /// The query's insertion line, measured from the panel's left edge. The caret is centered
    /// on it and a text selection starts on it.
    static var searchLeadingInset: CGFloat { contentHorizontalInset }
    /// The field's alignment rect is what the leading constraint positions, but AppKit draws
    /// the query two points to the left of it and the caret another half point before that.
    static let queryOriginCorrection: CGFloat = 2.5
    static var queryLeadingInset: CGFloat { queryOriginCorrection }
    /// Room the field editor keeps around the font's line box so ascenders are not clipped.
    static let searchFieldHeadroom: CGFloat = 4
    static var searchLineHeight: CGFloat {
        let font = NSFont.systemFont(ofSize: searchFontSize, weight: searchFontWeight)
        return ceil(font.ascender - font.descender + font.leading)
    }
    /// Inset of the font's line box inside the shared bar.
    static var searchVerticalInset: CGFloat {
        (searchHeight - searchLineHeight) / 2
    }
    static var searchControlVerticalInset: CGFloat {
        (searchHeight - (searchLineHeight + searchFieldHeadroom * 2)) / 2
    }
    /// Gap used after a scope token. Minimal has no magnifier, so this is not the query inset.
    static let searchSymbolTextGap: CGFloat = 20
    // Deliberately large diagnostic correction used to make the query shift unmistakable.
    static let nativeTextLeadingCompensation: CGFloat = -10
    // Give the SF Symbol just enough optical correction to fill its search-size box.
    static let searchSymbolDrawingScale: CGFloat = 1.08
    static let searchSymbolDrawingVerticalScale: CGFloat = 1.10
    static var separatorLeadingInset: CGFloat { contentHorizontalInset }
    static var separatorTrailingInset: CGFloat { contentHorizontalInset }
    static let separatorThickness: CGFloat = 1
    /// The rule occupies the last point of the shared bar.
    static var separatorTopInset: CGFloat { searchHeight - separatorThickness }
    // The Minimal selection is an edge-to-edge rectangular band. Content retains its own
    // leading inset instead of using an outer table inset that narrows the blue fill.
    static let resultHorizontalInset: CGFloat = 0
    /// Visible edge of every result icon, measured from the panel's left edge. Icons start on
    /// the query's insertion line, so the query and the results share one leading edge.
    static var resultIconLeadingInset: CGFloat { searchLeadingInset }
    /// Space between a result icon's visible edge and its title.
    static let resultIconTitleGap: CGFloat = 8
    /// Where result titles and subtitles begin, measured from the panel's left edge.
    static var resultTextLeadingInset: CGFloat {
        resultIconLeadingInset + resultIconBody + resultIconTitleGap
    }
    static let resultTopInset: CGFloat = 0
    static let resultBottomInset: CGFloat = 0
    static let rowSpacing: CGFloat = 0
    static let resultNativeIconSize: CGFloat = 35
    static let resultNativeIconOpticalSize: CGFloat = 35
    /// One column for every Minimal result icon. It is wide enough that a square
    /// glyph and a wide symbol can share the same height.
    static let resultIconBox: CGFloat = 44
    static let resultIconBody: CGFloat = 34
    /// SF Symbols sit on a plate the size of a Settings icon. The glyph is smaller than the plate.
    static let resultSymbolGlyphSize: CGFloat = 18
    /// Balance the clipboard strokes inside its plate (measured at Retina scale).
    static let clipboardSymbolOpticalOffset = NSPoint(x: 0.5, y: 0.5)
    static let resultSymbolTileCornerRatio: CGFloat = 0.22
    /// Sampled from the dark Settings pane artwork, which reads as a plate rather than pure black.
    static let resultSymbolTileDark = NSColor(srgbRed: 28.0 / 255, green: 28.0 / 255, blue: 28.0 / 255, alpha: 1)
    static let resultSymbolTileLight = NSColor(srgbRed: 0.95, green: 0.95, blue: 0.96, alpha: 1)
    static let resultTemplatePointSize: CGFloat = resultNativeIconOpticalSize
    static let resultSettingsBadgeSize: CGFloat = 15
    static let resultTitleFontSize: CGFloat = 18
    static let resultSubtitleFontSize: CGFloat = 12
    static let resultShortcutFontSize: CGFloat = 16
    static let resultShortcutFontWeight = NSFont.Weight.regular
    /// Subtitles and unselected shortcuts share one ink: the label color at this opacity.
    static let secondaryInkOpacity = LauncherSemanticInk.secondaryOpacity
    /// Resolved against the drawing appearance, as a semantic label color is.
    static let secondaryInk = LauncherSemanticInk.secondary
    /// Lowers a centered title stack so the rendered letters share the row's midpoint.
    /// The line boxes sit one point high once AppKit has drawn them.
    static let resultTextOpticalLift: CGFloat = -1
    /// `NSTableView` full-width style still insets each cell by this much on both sides.
    /// Row content is laid out inside that cell, so this margin is not added again.
    static let resultTableHorizontalInset: CGFloat = 6
    /// Leading edge of the icon box inside a row. The plate is centered in that box, so its
    /// visible edge lands on `resultIconLeadingInset`. The box may start before the cell.
    static var resultIconSlotLeadingInset: CGFloat {
        resultIconLeadingInset - resultTableHorizontalInset - (resultIconBox - resultIconBody) / 2
    }
    /// Gap between the icon box and the title that puts the title on `resultTextLeadingInset`.
    static var resultTitleSpacingAfterIconSlot: CGFloat {
        resultTextLeadingInset - resultTableHorizontalInset - resultIconSlotLeadingInset - resultIconBox
    }
    /// Trailing inset inside a row for the shortcut and for titles in rows without one.
    static var resultTrailingInset: CGFloat {
        contentHorizontalInset - resultTableHorizontalInset
    }
    // AppKit's public behind-window effect is less opaque than Figma's Ultra Thick recipe.
    // The light wash brings the sampled surface toward the reference's light fill.
    static let lightTintOpacity: CGFloat = 0.60
    /// One device pixel. A full point is two pixels on a Retina display and reads as a bold stroke.
    static func rimWidth(forBackingScale scale: CGFloat) -> CGFloat {
        1 / max(scale, 1)
    }

    /// Minimal has no hairline. The fill, including a selected row, runs to the window edge.
    static func fillInset(forBackingScale scale: CGFloat) -> CGFloat {
        _ = scale
        return 0
    }

    static let lightRimOpacity: CGFloat = 0.20
    static let lightRimOpacityIncreasedContrast: CGFloat = 0.38
    /// White at this opacity over the dark fill is only visible up close.
    static let darkRimOpacity: CGFloat = 0.06
    static let darkRimOpacityIncreasedContrast: CGFloat = 0.12
    /// The rule between the search bar and the first result. 25% white read as a gray
    /// stroke on the black fill; this sits just above that fill.
    static let darkSeparatorOpacity: CGFloat = 0.10
    static let darkSeparatorOpacityIncreasedContrast: CGFloat = 0.18
    /// The Dark fill when Reduce Transparency or Increase Contrast removes the blur.
    static let darkOpaqueBackground = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    /// The Dark fill over the window-server blur. About 15% of the blurred desktop shows through.
    static let darkBlurredBackground = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 216.0 / 255)
    /// Radius of the window-server blur behind the Dark fill.
    static let darkBackdropBlurRadius = 15

    static func rimColor(isDark: Bool, increasedContrast: Bool) -> NSColor {
        if isDark {
            let alpha = increasedContrast ? darkRimOpacityIncreasedContrast : darkRimOpacity
            return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha)
        }
        let alpha = increasedContrast ? lightRimOpacityIncreasedContrast : lightRimOpacity
        return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: alpha)
    }
}

/// The first "Liquid Glass" group in the Figma file is authored at 900 × 75 points. The live
/// launcher keeps the reference interface's measured 640 × 57 footprint, so every internal measure is
/// reduced by the same vertical scale. This preserves the designed optical rhythm instead
/// of mixing the 57-point shell with unscaled icon, type, and inset values.
enum LauncherLiquidGlassMetrics {
    static let figmaSearchHeight: CGFloat = 75
    static let figmaSearchVerticalInset: CGFloat = 16
    static let figmaSeparatorThickness: CGFloat = 1
    static let figmaSeparatorAngleDegrees: CGFloat = 0

    static let width: CGFloat = 640
    /// A zero-area anchor keeps min(path width, path height) constant through every resize.
    static let fixedMaterialExtent: CGFloat = width
    static let searchHeight: CGFloat = 57
    /// The reference interface result icons repeat every 112 pixels in a 2× capture.
    static let rowHeight: CGFloat = 56
    static let scale = searchHeight / figmaSearchHeight
    /// The reference interface's compact capsule has round ends. A half-height continuous curve
    /// narrows into a point at each end instead of meeting with a smooth tangent.
    static let cornerRadius: CGFloat = 27.5
    /// The reference interface's expanded corner, measured on the 2× captures from 18 Oct 2026: a
    /// continuous curve of 27.5 pt, top and bottom.
    static let expandedCornerRadius: CGFloat = 27.5
    static let expandedCornerCurve: CALayerCornerCurve = .continuous
    static let cornerCurve: CALayerCornerCurve = .circular

    static func surfaceCornerRadius(forHeight height: CGFloat) -> CGFloat {
        let radius = height > searchHeight ? expandedCornerRadius : cornerRadius
        return min(radius, max(0, height) / 2)
    }

    static func surfaceCornerCurve(forHeight height: CGFloat) -> CALayerCornerCurve {
        height > searchHeight ? expandedCornerCurve : cornerCurve
    }

    static let searchFontSize: CGFloat = 26
    /// The clear button's side. The magnifier's side uses `searchLeadingInset`.
    static let searchHorizontalInset: CGFloat = 20
    /// Distance from the bar's left edge to the field, which puts the magnifier's ink
    /// 22.5 points from that edge, as in the reference interface.
    static let searchLeadingInset: CGFloat = 22
    static let searchVerticalInset = figmaSearchVerticalInset * scale
    /// The reference interface sets its query's cap height one point above the bar's center: 18 points
    /// above the caps and 20 below the baseline. The magnifier, query, caret, scope token,
    /// and clear button rise together by this much.
    static let searchOpticalLift: CGFloat = 1
    // The reference interface's magnifier has slightly more optical height than its 26-point query. Give the
    // symbol a real 28-point canvas instead of asking a 26-point bitmap to scale past its bounds
    // (which was clamped and therefore produced no visible size change).
    static let searchSymbolSize: CGFloat = 28
    static let searchSymbolPointSize: CGFloat = 27.8
    static let searchTextHorizontalOffset: CGFloat = -6.5
    static let searchSymbolTextGap: CGFloat = 20
    // The output canvas now carries the intended optical size directly, so no ineffective
    // post-render enlargement is needed and the magnifier handle remains safely inside it.
    static let searchSymbolDrawingScale: CGFloat = 1
    static let searchSymbolDrawingVerticalScale: CGFloat = 1
    /// Positive in the flipped search field. SF Symbols align with text through their
    /// alignment rect, which spans the cap height above the baseline; Apple centers that box
    /// on the text's cap height. The square canvas and AppKit's top-aligned button image
    /// leave the magnifier's box slightly high, so this moves it down to the query's cap
    /// height. Measured on the rendered field, not derived, because the button inset is
    /// AppKit's.
    static let searchSymbolVerticalOffset: CGFloat = 0.5
    /// The reference interface's selection band is inset this far from the panel's left and right edges.
    static let resultSelectionHorizontalInset: CGFloat = 10
    /// The results viewport's inset. `NSTableView`'s full-width cell inset makes up the rest
    /// of the band's inset, so each row cell spans exactly the band's width.
    static let resultHorizontalInset =
        resultSelectionHorizontalInset - LauncherMinimalMetrics.resultTableHorizontalInset
    /// The reference interface's selection band fills its 56-point result row.
    static let resultSelectionHeight: CGFloat = 56
    static let resultSelectionVerticalInset = (rowHeight - resultSelectionHeight) / 2
    /// The reference interface's band corners fit a circular arc of this radius.
    static let resultSelectionCornerRadius: CGFloat = 18
    static let resultSelectionCornerCurve: CALayerCornerCurve = .circular
    /// The reference interface adds 35 per channel over both (32,32,32) and (55,57,57) Dark
    /// surfaces. Add opaque neutral gray with plus-lighter so the lift stays constant.
    static let darkSelectionLift: CGFloat = 35.0 / 255
    /// Light keeps its measured black overlay until equivalent paired evidence is available.
    static let lightSelectionOpacity: CGFloat = 0.11
    /// The reference interface's app icons show a 36.5-point body, which macOS draws inside a 45-point
    /// canvas. Symbol plates match that visible body within the same column.
    static let resultIconSize: CGFloat = 45
    static let resultIconBody: CGFloat = 36.5
    /// The reference interface's app-icon body starts this far from the panel's left edge.
    static let resultIconVisibleLeadingInset: CGFloat = 17.5
    /// The reference interface's result titles start this far from the panel's left edge.
    static let resultTitleLeadingInset: CGFloat = 71.5
    /// A 17-point title label draws its first letter this far after its alignment rect's
    /// leading edge.
    static let resultTitleInkInset: CGFloat = 1
    /// Shortcuts, and titles in rows without one, end this far from the panel's right edge.
    static let resultContentTrailingInset: CGFloat = 28
    /// Leading edge of the icon column inside a row cell, on a Retina pixel. AppKit would round
    /// the exact 3.25 to 3.5; 3 puts the app-icon body within a quarter point of
    /// `resultIconVisibleLeadingInset`.
    static let resultIconSlotLeadingInset =
        ((resultIconVisibleLeadingInset - resultSelectionHorizontalInset - (resultIconSize - resultIconBody) / 2)
            * 2).rounded(.down) / 2
    /// Gap between the icon column and the title label that puts the title's first letter on
    /// `resultTitleLeadingInset`.
    static let resultTitleSpacingAfterIconSlot =
        resultTitleLeadingInset - resultTitleInkInset - resultSelectionHorizontalInset
            - resultIconSlotLeadingInset - resultIconSize
    static let resultTrailingInset = resultContentTrailingInset - resultSelectionHorizontalInset
    static let resultActionIconOpticalSize: CGFloat = 30
    static let resultClipboardIconOpticalSize: CGFloat = 48
    /// The Settings plate created for Minimal, at this body's size. The glyph keeps
    /// the same share of the plate.
    static let resultSymbolGlyphSize: CGFloat =
        LauncherMinimalMetrics.resultSymbolGlyphSize
            * resultIconBody
            / LauncherMinimalMetrics.resultIconBody
    // The System Settings icon that marks a Settings pane result, at its bottom-right corner:
    // two-fifths of the icon column.
    static let resultSettingsBadgeSize: CGFloat = 18
    static let statusIconSize: CGFloat = 22
    // Keep result selection bars clear of both the header rule and the rounded lower edge.
    // Matching top and bottom insets preserves the panel's rhythm at every result count.
    static let resultTopInset: CGFloat = 8
    static let resultBottomInset: CGFloat = 8
    // Enlarge the invisible native field equally above and below the authored inset. This
    // provides font-rendering headroom without changing either centered midY.
    static let searchControlVerticalOutset: CGFloat = 8
    /// The reference interface's header rule starts 56 points below the panel's top edge, on the bar's last
    /// point, and stops 20 points short of each side.
    static let separatorTopInset: CGFloat = 56
    static let separatorHorizontalInset: CGFloat = 20
    // A one-point divider stays one Retina point after the surrounding geometry is resized.
    static let separatorThickness = figmaSeparatorThickness
    static let separatorAngleDegrees = figmaSeparatorAngleDegrees

    /// Regular glass matches the reference captures; `.clear` draws a much brighter rim.
    static let glassStyle: NSGlassEffectView.Style = .regular
    /// Untinted Light glass measured 8 to 10 luminance darker than the reference interface's fill; this
    /// tint closes that gap to within 6 per channel.
    static let lightGlassTint = NSColor(white: 1, alpha: 0.12)
    /// Keep Dark's native adaptive material. A constant tint changes its translucency
    /// and cannot reproduce the reference interface over different desktop content.
    static let darkGlassTint: NSColor? = nil

    static func glassTint(isDark: Bool) -> NSColor? {
        isDark ? darkGlassTint : lightGlassTint
    }

    /// Colour lives above the native material, strongest at the top and transparent
    /// at the search band's bottom. Never tint the entire native glass effect.
    static let maximumCustomColourOpacity = 0.96
    static let customColourMiddleOpacity = 0.45
    static let customColourMiddleLocation = 0.45

    static func glassColourGradient(_ customization: LauncherGlassColourPreferences) -> [CGColor]? {
        var colour = customization
        colour.sanitize()
        guard colour.enabled, colour.strength > 0 else { return nil }
        let base = NSColor(srgbRed: colour.red, green: colour.green, blue: colour.blue, alpha: 1)
        return [maximumCustomColourOpacity, customColourMiddleOpacity, 0].map {
            base.withAlphaComponent($0 * colour.strength).cgColor
        }
    }

    static func glassColourGradientLocations(forHeight height: CGFloat) -> [NSNumber] {
        let fraction = height.isFinite && height > 0 ? min(1, searchHeight / height) : 1
        return [0, customColourMiddleLocation * fraction, fraction].map { NSNumber(value: Double($0)) }
    }

    /// Every Dark ink is a neutral lift added to the glass (plus-lighter), so its color
    /// comes from the wallpaper. The placeholder also needs 4.5:1 over controlled
    /// Dark surfaces, so its lift is stronger than the original +125 sample.
    static let darkInkLift: CGFloat = 0.55
    /// The reference interface's placeholder, magnifier, and clear button stop brightening at this gray:
    /// over bright glass they measured a neutral (242,242,242), min(fill + 125, 242) per
    /// channel. Glyph copies in this gray take the darker of themselves and what is beneath.
    static let darkInkCeiling: CGFloat = 242.0 / 255
    static let darkQueryLift: CGFloat = 0.88
    static let darkRuleLift: CGFloat = 0.12
    /// Light placeholder, magnifier, and clear button: black at this opacity subtracted from
    /// the glass (plus-darker). The contrast-tested strength keeps the wallpaper
    /// hue while meeting 4.5:1 over the controlled Light surfaces.
    static let lightInkOpacity: CGFloat = 0.55
    /// Light typed query: black at this opacity subtracted from the glass, the reference interface's
    /// fill − 179 per channel, the same hue-carrying ink as its result titles.
    static let lightQueryOpacity: CGFloat = 0.70
    /// Light header rule: the reference interface's rule is 25 below the fill.
    static let lightRuleOpacity: CGFloat = 0.125
    /// The reference interface's Dark result titles are pure white.
    static let darkResultTitleColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    /// The reference interface shows the selected result's icon at the field's trailing end, in place of
    /// the clear button. Its body measured 26 to 26.4 points against the same artwork drawn
    /// in a 32-point icon at 25.6, so the icon is 32.5 points. It is centered 36 points
    /// from the panel's right edge: 16 points inside the clear button's trailing edge.
    static let searchResultIconSize: CGFloat = 32.5
    static let searchResultIconCenterInset: CGFloat = 16
    /// The reference interface centers the trailing icon and the completion highlight 28 points below the
    /// panel's top: half a point below the query's center, which rises a full point.
    static let searchResultAccessoryVerticalOffset: CGFloat = 0.5
    /// The reference interface's completion highlight is the 32-point line box with 8-point corners. It
    /// starts on the caret's pixel and ends this far after the completion's last advance.
    static let searchCompletionHighlightHeight: CGFloat = 32
    static let searchCompletionHighlightCornerRadius: CGFloat = 8
    static let searchCompletionHighlightTrailingPadding: CGFloat = 7.25
    /// The highlight is a flat 38 per channel over the glass: added in Dark, subtracted in
    /// Light, so it keeps the wallpaper's hue.
    static let searchCompletionHighlightLift: CGFloat = 38.0 / 255
    /// Light completion letters subtract 128 per channel from the highlight beneath them,
    /// against the typed query's 179. The reference interface's Dark completion saturates to white over
    /// its measured glass, so Dark uses the placeholder's lift, uncapped.
    static let lightCompletionInkOpacity: CGFloat = 0.50
    static let darkCompletionInkLift: CGFloat = darkInkLift

    /// The reference interface's category chips sit 10 points below the header rule and 11 above the first
    /// selection band: 39 points more than the results keep below the rule without them.
    static let categoryRowHeight: CGFloat = 39
    static let categoryChipTopInset: CGFloat = 10
    static let categoryChipHeight: CGFloat = 26
    /// With no result rows below the chips, keep the bottom edge clear of their corners.
    static let categoryOnlyBottomInset: CGFloat = 11
    /// The reference interface's chip corners fit a circular arc of this radius; they are not capsules.
    static let categoryChipCornerRadius: CGFloat = 9
    /// The first chip starts on the header rule's leading edge.
    static let categoryChipLeadingInset: CGFloat = separatorHorizontalInset
    static let categoryChipSpacing: CGFloat = 8
    /// Each side of the label's advance. The reference interface rounds the chip up to a Retina pixel.
    static let categoryChipHorizontalPadding: CGFloat = 8
    static let categoryChipFontSize: CGFloat = 15
    // Ordinary translucent ink stays readable when the native glass or scroll view
    // isolates a layer group. Keep live and preview colors on these shared metrics.
    static let lightCategoryChipFillOpacity: CGFloat = 0.50
    static let darkCategoryChipFillOpacity: CGFloat = 0.10
    static let lightCategoryChipLabelOpacity: CGFloat = 0.55
    static let darkCategoryChipLabelOpacity: CGFloat = 0.82
    static let darkActiveCategoryChipFillOpacity: CGFloat = 0.22

    /// The reference interface's Tab hint on the selected row: a phrase in Regular 10, then a keycap that
    /// reads “tab” in Semibold 10.5. The keycap is the label's advance plus 5 points a side,
    /// rounded up to a Retina pixel (27.5 points), 18 points tall with 5-point circular
    /// corners, and starts 7.5 points after the phrase's advance.
    static let tabHintFontSize: CGFloat = 10
    static let tabHintKeycapLabel = "tab"
    static let tabHintKeycapFontSize: CGFloat = 10.5
    static let tabHintKeycapFontWeight = NSFont.Weight.semibold
    static let tabHintKeycapHorizontalPadding: CGFloat = 5
    static let tabHintKeycapHeight: CGFloat = 18
    static let tabHintKeycapCornerRadius: CGFloat = 5
    static let tabHintSpacing: CGFloat = 7.5
    /// The keycap ends this far from the panel's right edge, 10 points inside the band, and
    /// is centered on the band.
    static let tabHintTrailingInset: CGFloat = 20
    /// The phrase and the keycap's label share a baseline this far below the band's center.
    static let tabHintBaselineOffset: CGFloat = 4
    /// Over the reference interface's Dark band the phrase measured a flat 66 per channel brighter and the
    /// keycap 35; its label is white.
    static let darkTabHintTextLift: CGFloat = 66.0 / 255
    static let darkTabHintKeycapLift: CGFloat = 35.0 / 255
    /// The reference interface's Light hint was not captured. Light mirrors Dark: the phrase takes the
    /// −128 secondary ink of the completion and chips, and the keycap subtracts 35.
    static let lightTabHintTextOpacity: CGFloat = lightCompletionInkOpacity
    static let lightTabHintKeycapOpacity: CGFloat = 35.0 / 255
}

/// Motion for the launcher's height change while a search is showing, and Liquid Glass's
/// appearance. Dismissal is instant, and so is Minimal's appearance. Reduce Motion replaces
/// all of it with the instant commit.
///
/// The Liquid Glass values were measured from a 60 fps recording of the reference interface on macOS 27,
/// by tracking the 1-pixel contact line outside its glass rim in every frame.
enum LauncherMotionMetrics {
    /// Minimal settles a height change in 80 ms with an ease-out curve, quick enough that a
    /// changing result count does not linger.
    static let minimalExpansionAnimationDuration: TimeInterval = 0.08
    static let minimalExpansionAnimationCurve: NSAnimation.Curve = .easeOut

    /// A shrink waits this long so a quick burst of keystrokes that briefly narrows the
    /// results does not collapse the panel and grow it again a moment later.
    static let minimalShrinkDelay: TimeInterval = 0.05
    /// The reference interface's collapse began 50 ms after its field cleared; a growth began 33 ms after
    /// a keystroke. Liquid Glass grows on the next main-loop turn, so a shrink waits 50 ms.
    static let liquidGlassShrinkDelay: TimeInterval = 0.05
    /// Main search gives files this long to contribute before offering the web fallback.
    static let mainSearchFileWait: TimeInterval = 0.30
    /// A quick file batch can join the catalog before a shorter list is displayed.
    static let mainSearchShrinkWait: Duration = .milliseconds(120)

    /// The reference interface's expand and collapse fit one spring (least squares over both, 9.7-pixel
    /// RMS on a 819-pixel travel): ζ 0.82, ω 22 rad/s. The bottom edge passes its target at
    /// 0.2 s, overshoots 1.1% of the travel at 0.25 s, and is still within half a point at
    /// 0.42 s. A collapse overshoots above the bar's rest height, so the bar squashes about
    /// 4.5 points and springs back; a growth runs about 4 points past its rows.
    static let liquidGlassHeightSpring = LauncherSpring(dampingRatio: 0.82, naturalFrequency: 22)

    /// The recorded reference opens about 8% wide, narrows through rest at 75 ms, and
    /// reaches its 1.1% undershoot near 125 ms. Fit the entire clean opening, including
    /// its faint first frame, rather than treating an already-moving frame as the start.
    /// The second capture and the phase-aligned first capture fit this spring with a
    /// 0.65-pixel RMS error on the 1282-pixel contact width. Capture timing and WindowServer
    /// presentation still require a new live recording to verify the installed motion.
    static let liquidGlassAppearSpring = LauncherSpring(dampingRatio: 0.592, naturalFrequency: 24.25)
    /// Horizontal scale and scale change per second at the first appearing frame.
    static let liquidGlassAppearInitialScale: Double = 1.0786
    static let liquidGlassAppearInitialVelocity: Double = -1.2565

    /// Recorded text contrast rises from about 30% to full strength over five 60 Hz
    /// frames. One opacity envelope keeps the glass, rim, text, and shadow together.
    static let liquidGlassAppearInitialOpacity: Double = 0.30
    static let liquidGlassAppearFadeDuration: TimeInterval = 1.0 / 12
    static let liquidGlassAppearFadeExponent: Double = 1.5

    /// AppKit rounds a window's frame out to whole points, so a spring is at rest once it can
    /// no longer move an edge by half a point.
    static let springRestTolerance: CGFloat = 0.5

    static func shrinkDelay(for design: LauncherDesign) -> TimeInterval {
        switch design {
        case .liquidGlass: liquidGlassShrinkDelay
        case .minimal: minimalShrinkDelay
        }
    }
}

/// Ordinary results fit their current rows immediately when the list gets shorter.
enum LauncherResultResizePolicy: Equatable {
    case standard
    case ordinarySearch
}

struct LauncherPendingResize: Equatable {
    let height: CGFloat
    private let requestedAt: TimeInterval
    let startsAt: TimeInterval

    init(height: CGFloat, delay: TimeInterval, now: TimeInterval, previous: Self?) {
        self.height = height
        // Repeated requests for the same size share their original deadline.
        requestedAt = previous.flatMap { $0.height == height ? $0.requestedAt : nil } ?? now
        startsAt = requestedAt + delay
    }
}

/// Search retains more matches than the Appearance viewport can show at once.
/// `visibleResultCount` (3...10) is how many complete rows fit on screen; this cap is
/// the bounded result set those rows can scroll through.
enum LauncherSearchLimits {
    static let resultSetCap = 50
    /// Background application-icon warmup stays well below the result-set cap so launch
    /// does not decode every catalog app. Visible rows still promote their own loads.
    static let iconPrewarmCap = 16
}

@MainActor
struct LauncherThemeDescriptor {
    static let minimumShortcutWidth: CGFloat = 38
    static let minimumTitleWidthBesideFileHint: CGFloat = 24

    enum Surface: Equatable {
        case opaque
        case ultraThick
        /// A translucent fill over the window-server blur of the desktop behind the panel.
        case blurredFill
        case glass
    }

    let environment: LauncherAppearanceEnvironment
    let design: LauncherDesign
    let isDark: Bool
    let width: CGFloat
    let cornerRadius: CGFloat
    let searchHeight: CGFloat
    let rowHeight: CGFloat
    let searchFontSize: CGFloat
    let searchHorizontalInset: CGFloat
    let searchVerticalInset: CGFloat
    let resultHorizontalInset: CGFloat
    let resultTopInset: CGFloat
    let resultBottomInset: CGFloat
    let rowSpacing: CGFloat
    let surface: Surface
    let appearance: NSAppearance?
    let backgroundColor: NSColor
    let selectionColor: NSColor
    let selectedTextColor: NSColor
    let selectedShortcutTextColor: NSColor
    let hasShadow: Bool
    let subtitleKinds: Set<LauncherSubtitleKind>
    let showsShortcuts: Bool
    let originX: CGFloat
    let originY: CGFloat
    /// How many complete rows fit in the viewport. Minimal uses the stored preference
    /// (3...10). Liquid Glass uses that preference capped at `liquidGlassVisibleResultCap`.
    /// Panel height and the result table both read this value.
    let visibleResultCount: Int
    var glassColour = LauncherGlassColourPreferences()

    /// Liquid Glass shows at most this many rows at once. Extra matches still scroll.
    static let liquidGlassVisibleResultCap = 7

    static func visibleResultCount(for design: LauncherDesign, preference: Int) -> Int {
        switch design {
        case .liquidGlass: min(preference, liquidGlassVisibleResultCap)
        case .minimal: preference
        }
    }

    var iconContext: IconRenderContext {
        // Native artwork follows macOS, independently of the launcher's color override.
        environment.iconContext(mode: .system,
            pointSize: design == .liquidGlass ? LauncherLiquidGlassMetrics.resultIconSize : LauncherMinimalMetrics.resultNativeIconSize)
    }

    var drawingAppearance: NSAppearance {
        environment.iconContext(mode: isDark ? .dark : .light, pointSize: 40).drawingAppearance
    }

    /// The color a Minimal surface draws in place of its material. `nil` shows the material.
    var surfaceFill: NSColor? {
        switch surface {
        case .opaque, .blurredFill: backgroundColor
        case .ultraThick, .glass: nil
        }
    }

    /// Radius of the window-server blur behind the panel. Zero turns the blur off.
    var windowBackdropBlurRadius: Int {
        surface == .blurredFill ? LauncherMinimalMetrics.darkBackdropBlurRadius : 0
    }

    /// Radius of the window's own rounded shape. `nil` keeps AppKit's shape. Liquid Glass
    /// needs it as well: without a window shape, WindowServer traces the expanded panel's
    /// shadow and contact line as a rectangle with square or stepped corners.
    var windowCornerMaskRadius: CGFloat? { cornerRadius }

    /// Liquid Glass asks for the reference interface's deep window shadow where the system supports it.
    /// Minimal keeps the system's borderless shadow.
    var usesDeepWindowShadow: Bool { design == .liquidGlass && hasShadow }

    var resultSubtitleColor: NSColor {
        switch design {
        case .minimal: minimalSecondaryInk
        case .liquidGlass: LauncherSemanticInk.secondary
        }
    }

    var resultShortcutColor: NSColor {
        switch design {
        case .minimal: minimalSecondaryInk
        case .liquidGlass: LauncherSemanticInk.secondary
        }
    }

    /// Increase Contrast uses the system's full-strength label.
    private var minimalSecondaryInk: NSColor {
        environment.increasesContrast ? .labelColor : LauncherMinimalMetrics.secondaryInk
    }

    var searchPlaceholderColor: NSColor {
        switch design {
        case .liquidGlass:
            // The magnifier's ink and blend. No catalog color or vibrancy setting reproduces
            // The reference interface's placeholder over glass.
            return searchIconColor
        case .minimal:
            return LauncherSemanticInk.secondary
        }
    }

    /// Distance from the panel's left edge to the search field. `searchHorizontalInset`
    /// remains the right-hand inset.
    var searchLeadingInset: CGFloat {
        switch design {
        case .minimal: LauncherMinimalMetrics.searchLeadingInset
        case .liquidGlass: LauncherLiquidGlassMetrics.searchLeadingInset
        }
    }

    /// Where the search field's center sits, measured down from the panel's top edge.
    /// Everything in the field is positioned from that center.
    var searchCenterY: CGFloat {
        switch design {
        case .minimal: searchHeight / 2
        case .liquidGlass: searchHeight / 2 - LauncherLiquidGlassMetrics.searchOpticalLift
        }
    }

    var searchMetrics: LauncherSearchMetrics {
        switch design {
        case .minimal: .figmaMinimal
        case .liquidGlass: .figmaLiquidGlass
        }
    }

    var searchControlVerticalInset: CGFloat {
        switch design {
        case .minimal: return LauncherMinimalMetrics.searchControlVerticalInset
        case .liquidGlass:
            return max(
                0,
                searchVerticalInset - LauncherLiquidGlassMetrics.searchControlVerticalOutset
            )
        }
    }

    var searchTextColor: NSColor {
        switch design {
        case .minimal:
            // Solid ink. A translucent white is drawn lighter in the collapsed bar than
            // beside an open result row, so the same letters look like a different weight.
            return isDark ? .white : .black
        case .liquidGlass:
            return isDark
                ? Self.additiveLift(LauncherLiquidGlassMetrics.darkQueryLift)
                : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: LauncherLiquidGlassMetrics.lightQueryOpacity)
        }
    }

    /// The blend for the whole search field, including the typed query and caret. Dark
    /// Liquid Glass ink is opaque neutral gray added to the glass; Light ink is translucent
    /// black subtracted from it.
    var searchFieldInkBlend: LauncherInkBlend? {
        guard design == .liquidGlass else { return nil }
        return isDark ? .plusLighter : .plusDarker
    }

    /// The blend for the placeholder, magnifier, and clear button.
    var searchAccessoryInkBlend: LauncherInkBlend? {
        guard design == .liquidGlass else { return nil }
        return isDark ? .plusLighter : .plusDarker
    }

    /// The brightest the placeholder, magnifier, and clear button may draw. `nil` leaves
    /// their blended ink uncapped.
    var searchAccessoryInkCeiling: NSColor? {
        guard design == .liquidGlass, isDark else { return nil }
        return Self.additiveLift(LauncherLiquidGlassMetrics.darkInkCeiling)
    }

    var headerSeparatorInkBlend: LauncherInkBlend? {
        design == .liquidGlass && isDark ? .plusLighter : nil
    }

    /// Liquid Glass shows the selected result's icon and title completion in the search
    /// field, as the reference interface does. Minimal keeps the plain field.
    var showsSearchResultAccessories: Bool { design == .liquidGlass }

    /// The completion highlight and letters draw inside the blended search field, so these
    /// are lifts in Dark and subtractions in Light, like the query's own ink.
    var searchCompletionInk: LauncherSearchCompletionInk? {
        guard showsSearchResultAccessories else { return nil }
        let highlight = LauncherLiquidGlassMetrics.searchCompletionHighlightLift
        return isDark
            ? LauncherSearchCompletionInk(
                highlight: Self.additiveLift(highlight),
                text: Self.additiveLift(LauncherLiquidGlassMetrics.darkCompletionInkLift)
            )
            : LauncherSearchCompletionInk(
                highlight: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: highlight),
                text: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: LauncherLiquidGlassMetrics.lightCompletionInkOpacity)
            )
    }

    /// Plus-lighter adds display (sRGB) components, so the lift is specified there.
    private static func additiveLift(_ amount: CGFloat) -> NSColor {
        NSColor(srgbRed: amount, green: amount, blue: amount, alpha: 1)
    }

    var searchIconColor: NSColor {
        switch design {
        case .liquidGlass:
            return isDark
                ? Self.additiveLift(LauncherLiquidGlassMetrics.darkInkLift)
                : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: LauncherLiquidGlassMetrics.lightInkOpacity)
        case .minimal:
            return isDark
                ? NSColor.white.withAlphaComponent(0.85)
                : NSColor.black.withAlphaComponent(0.85)
        }
    }

    var headerSeparatorColor: NSColor {
        if design == .liquidGlass {
            return isDark
                ? Self.additiveLift(LauncherLiquidGlassMetrics.darkRuleLift)
                : NSColor(calibratedWhite: 0, alpha: LauncherLiquidGlassMetrics.lightRuleOpacity)
        }
        if isDark {
            let alpha = environment.increasesContrast
                ? LauncherMinimalMetrics.darkSeparatorOpacityIncreasedContrast
                : LauncherMinimalMetrics.darkSeparatorOpacity
            return NSColor.white.withAlphaComponent(alpha)
        }
        return NSColor.black.withAlphaComponent(0.25)
    }

    var showsHeaderSeparator: Bool { true }

    /// Minimal's first selected result is a continuation of the header edge. Its blue row
    /// replaces the divider instead of leaving a one-point rule visible above the selection.
    func shouldShowHeaderSeparator(hasResults: Bool, selectedRow: Int) -> Bool {
        showsHeaderSeparator
            && hasResults
            && !(design == .minimal && selectedRow == 0)
    }

    var headerSeparatorLeadingInset: CGFloat {
        design == .liquidGlass
            ? LauncherLiquidGlassMetrics.separatorHorizontalInset
            : LauncherMinimalMetrics.separatorLeadingInset
    }

    var headerSeparatorTrailingInset: CGFloat {
        design == .liquidGlass
            ? LauncherLiquidGlassMetrics.separatorHorizontalInset
            : LauncherMinimalMetrics.separatorTrailingInset
    }

    var headerSeparatorTopInset: CGFloat {
        design == .liquidGlass
            ? LauncherLiquidGlassMetrics.separatorTopInset
            : LauncherMinimalMetrics.separatorTopInset
    }

    var headerSeparatorThickness: CGFloat {
        design == .liquidGlass
            ? LauncherLiquidGlassMetrics.separatorThickness
            : LauncherMinimalMetrics.separatorThickness
    }

    var headerSeparatorAngleDegrees: CGFloat {
        design == .liquidGlass ? LauncherLiquidGlassMetrics.separatorAngleDegrees : 0
    }

    var headerSeparatorLayoutHeight: CGFloat {
        let run = max(0, width - headerSeparatorLeadingInset - headerSeparatorTrailingInset)
        let rise = abs(tan(headerSeparatorAngleDegrees * .pi / 180) * run)
        return max(headerSeparatorThickness, rise + headerSeparatorThickness)
    }

    var resultTableStyle: NSTableView.Style {
        .fullWidth
    }

    var resultSelectionCornerRadius: CGFloat {
        switch design {
        case .minimal: 0
        case .liquidGlass: LauncherLiquidGlassMetrics.resultSelectionCornerRadius
        }
    }

    /// Space the selection band leaves above and below itself inside a row.
    var resultSelectionVerticalInset: CGFloat {
        switch design {
        case .minimal: 0
        case .liquidGlass: LauncherLiquidGlassMetrics.resultSelectionVerticalInset
        }
    }

    /// Whether a selected row trades its title, subtitle, shortcut, and symbol colors for the
    /// selected text colors. Liquid Glass's neutral band keeps the row's own colors;
    /// its Increase Contrast accent band does not.
    var selectionRecolorsContent: Bool {
        design == .minimal || environment.increasesContrast
    }

    /// Only the neutral Dark band adds to the glass. Keep this blend on its own view so
    /// selection does not brighten the row's text or artwork. Accent bands blend normally.
    var selectionBandInkBlend: LauncherInkBlend? {
        design == .liquidGlass && isDark && !environment.increasesContrast ? .plusLighter : nil
    }

    var resultTitleColor: NSColor {
        design == .liquidGlass && isDark ? LauncherLiquidGlassMetrics.darkResultTitleColor : .labelColor
    }

    /// Liquid Glass names an application by its bundle's file name, “Avec.app”, as the reference interface
    /// does, and the field's completion continues that name. Only the shown text changes:
    /// search, ranking, usage, and VoiceOver keep the entry's own title.
    var showsApplicationFileNames: Bool { design == .liquidGlass }

    func displayedTitle(for entry: SearchEntry) -> String {
        guard showsApplicationFileNames else { return entry.title }
        return Self.applicationFileName(for: entry) ?? entry.title
    }

    /// The bundle's file name for an application titled by it, or `nil` for any other entry.
    nonisolated static func applicationFileName(for entry: SearchEntry) -> String? {
        guard entry.kind == .application, case .application(let path, _) = entry.target else { return nil }
        let url = URL(fileURLWithPath: path)
        guard url.pathExtension.caseInsensitiveCompare("app") == .orderedSame,
              url.deletingPathExtension().lastPathComponent == entry.title else { return nil }
        return url.lastPathComponent
    }

    /// Liquid Glass shows the reference interface's Tab hint on a selected row that Tab acts on.
    var showsTabHint: Bool { design == .liquidGlass }

    /// The hint draws only on the selected band. The neutral band takes the reference interface's lifted
    /// phrase and keycap; Increase Contrast's accent band takes its selected text color for
    /// the phrase and an inverted keycap, a solid plate with the accent as its label.
    var tabHintInk: LauncherTabHintInk {
        tabHintInk(selectionColor: selectionColor, recolorsContent: selectionRecolorsContent)
    }

    /// A user-directed accent band takes the same hint ink as Increase Contrast's accent.
    func tabHintInk(selectionColor: NSColor, recolorsContent: Bool) -> LauncherTabHintInk {
        if recolorsContent {
            return LauncherTabHintInk(
                text: selectedTextColor, textBlend: nil,
                keycapFill: selectedTextColor, keycapFillBlend: nil,
                keycapLabel: selectionColor, keycapLabelBlend: nil
            )
        }
        typealias Metrics = LauncherLiquidGlassMetrics
        return isDark
            ? LauncherTabHintInk(
                text: Self.additiveLift(Metrics.darkTabHintTextLift), textBlend: .plusLighter,
                keycapFill: Self.additiveLift(Metrics.darkTabHintKeycapLift), keycapFillBlend: .plusLighter,
                keycapLabel: resultTitleColor, keycapLabelBlend: nil
            )
            : LauncherTabHintInk(
                text: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: Metrics.lightTabHintTextOpacity),
                textBlend: .plusDarker,
                keycapFill: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: Metrics.lightTabHintKeycapOpacity),
                keycapFillBlend: .plusDarker,
                keycapLabel: resultTitleColor, keycapLabelBlend: nil
            )
    }

    func displayedResultCount(for resultCount: Int) -> Int {
        min(max(0, resultCount), visibleResultCount)
    }

    func resultVerticalInsets(resultCount: Int) -> (top: CGFloat, bottom: CGFloat) {
        guard displayedResultCount(for: resultCount) > 0 else { return (0, 0) }
        return (resultTopInset, resultBottomInset)
    }

    func panelHeight(resultCount: Int, showsCategoryRow: Bool = false) -> CGFloat {
        // The window grows in complete viewport rows so query changes do not leave an empty
        // band or make the launcher jump. Extra matches stay in the document and scroll
        // inside that fixed viewport. Status messages occupy the same row as ordinary
        // results; geometry depends on count, never result kind.
        // NSTableView reserves its vertical intercell spacing after every row, including the
        // last one. Keep the visual bottom inset outside the scroll viewport so a short list
        // still sizes the viewport to its document, and a long list scrolls in complete rows.
        let insets = resultVerticalInsets(resultCount: resultCount)
        return searchHeight + categoryRowHeight(resultCount: resultCount, showsCategoryRow: showsCategoryRow)
            + insets.top + resultsViewportHeight(resultCount: resultCount) + insets.bottom
    }

    /// Liquid Glass narrows a search by result category with a row of chips under the rule.
    var showsCategoryChips: Bool { design == .liquidGlass }

    /// The band stays when the active category has no rows, with its own bottom clearance
    /// instead of relying on the result list's insets to separate chips from the glass edge.
    func categoryRowHeight(resultCount: Int, showsCategoryRow: Bool) -> CGFloat {
        guard showsCategoryChips, showsCategoryRow, resultCount >= 0 else { return 0 }
        if resultCount == 0 {
            return max(LauncherLiquidGlassMetrics.categoryRowHeight,
                       LauncherLiquidGlassMetrics.categoryChipTopInset
                       + LauncherLiquidGlassMetrics.categoryChipHeight
                       + LauncherLiquidGlassMetrics.categoryOnlyBottomInset)
        }
        return LauncherLiquidGlassMetrics.categoryRowHeight
    }

    /// Where the result viewport starts, measured down from the panel's top edge.
    func resultsTopOffset(resultCount: Int, showsCategoryRow: Bool) -> CGFloat {
        searchHeight + categoryRowHeight(resultCount: resultCount, showsCategoryRow: showsCategoryRow)
            + resultVerticalInsets(resultCount: resultCount).top
    }

    /// Chips use ordinary source-over compositing. A nearly black opaque source with a
    /// private additive filter can become a black chip when a native host isolates its
    /// compositing group. Translucent white remains readable in either hierarchy.
    func categoryChipInk(isActive: Bool) -> LauncherCategoryChipInk {
        let contrast = environment.increasesContrast
        let label = contrast ? NSColor.labelColor
            : NSColor(white: isDark ? 1 : 0, alpha: isDark ? LauncherLiquidGlassMetrics.darkCategoryChipLabelOpacity : LauncherLiquidGlassMetrics.lightCategoryChipLabelOpacity)
        guard isActive else {
            return LauncherCategoryChipInk(
                fill: contrast ? .controlBackgroundColor : NSColor(white: 1, alpha: isDark ? LauncherLiquidGlassMetrics.darkCategoryChipFillOpacity : LauncherLiquidGlassMetrics.lightCategoryChipFillOpacity),
                fillBlend: nil, label: label, labelBlend: nil
            )
        }
        // Increase Contrast's band is the solid accent, which takes its selected text.
        return selectionRecolorsContent
            ? LauncherCategoryChipInk(fill: selectionColor, fillBlend: nil, label: selectedTextColor, labelBlend: nil)
            : LauncherCategoryChipInk(
                fill: NSColor(white: isDark ? 1 : 0, alpha: isDark ? LauncherLiquidGlassMetrics.darkActiveCategoryChipFillOpacity : LauncherLiquidGlassMetrics.lightSelectionOpacity),
                fillBlend: nil, label: label, labelBlend: nil)
    }

    func resultsDocumentHeight(resultCount: Int) -> CGFloat {
        rowStackHeight(rowCount: max(0, resultCount))
    }

    func resultsViewportHeight(resultCount: Int) -> CGFloat {
        rowStackHeight(rowCount: displayedResultCount(for: resultCount))
    }

    private func rowStackHeight(rowCount: Int) -> CGFloat {
        CGFloat(max(0, rowCount)) * (rowHeight + rowSpacing)
    }
}

@MainActor
final class LauncherThemeController {
    func descriptor(for preferences: LauncherAppearancePreferences) -> LauncherThemeDescriptor {
        descriptor(for: preferences, environment: .current)
    }

    func descriptor(for preferences: LauncherAppearancePreferences,
                    reducedTransparency: Bool, increasedContrast: Bool,
                    resolvedSystemDark: Bool? = nil) -> LauncherThemeDescriptor {
        let current = LauncherAppearanceEnvironment.current
        return descriptor(for: preferences, environment: .init(
            reducesTransparency: reducedTransparency, increasesContrast: increasedContrast,
            resolvedAppearance: resolvedSystemDark.map { $0 ? .dark : .light } ?? current.resolvedAppearance,
            reducesMotion: current.reducesMotion, backingScale: current.backingScale,
            nativeIconAppearance: current.nativeIconAppearance))
    }

    func descriptor(for preferences: LauncherAppearancePreferences,
                    environment: LauncherAppearanceEnvironment) -> LauncherThemeDescriptor {
        let context = environment.iconContext(mode: preferences.mode, pointSize: 40)
        let appearance: NSAppearance? = preferences.mode == .system ? nil : context.drawingAppearance
        let dark = context.appearance == .dark
        let reducedTransparency = environment.reducesTransparency
        let contrast = environment.increasesContrast

        switch preferences.design {
        case .minimal:
            // Light uses the material and Dark a black fill over the window-server blur.
            // Reduce Transparency and Increase Contrast make either one opaque.
            let surface: LauncherThemeDescriptor.Surface = if reducedTransparency || contrast {
                .opaque
            } else if dark {
                LauncherWindowBackdropBlur.isAvailable ? .blurredFill : .opaque
            } else {
                .ultraThick
            }
            return LauncherThemeDescriptor(
                environment: environment,
                design: .minimal,
                isDark: dark,
                width: LauncherMinimalMetrics.width,
                cornerRadius: LauncherMinimalMetrics.cornerRadius,
                searchHeight: LauncherMinimalMetrics.searchHeight,
                rowHeight: LauncherMinimalMetrics.rowHeight,
                searchFontSize: LauncherMinimalMetrics.searchFontSize,
                searchHorizontalInset: LauncherMinimalMetrics.searchHorizontalInset,
                searchVerticalInset: LauncherMinimalMetrics.searchVerticalInset,
                resultHorizontalInset: LauncherMinimalMetrics.resultHorizontalInset,
                resultTopInset: LauncherMinimalMetrics.resultTopInset,
                resultBottomInset: LauncherMinimalMetrics.resultBottomInset,
                rowSpacing: LauncherMinimalMetrics.rowSpacing,
                surface: surface,
                appearance: appearance,
                backgroundColor: dark
                    ? (surface == .blurredFill
                        ? LauncherMinimalMetrics.darkBlurredBackground
                        : LauncherMinimalMetrics.darkOpaqueBackground)
                    : NSColor(calibratedWhite: 0.93, alpha: 1),
                selectionColor: .controlAccentColor,
                selectedTextColor: LauncherSemanticInk.accentText,
                selectedShortcutTextColor: LauncherSemanticInk.accentText,
                hasShadow: true,
                subtitleKinds: preferences.subtitleKinds,
                showsShortcuts: preferences.showsShortcuts,
                originX: CGFloat(preferences.originX),
                originY: CGFloat(preferences.originY),
                visibleResultCount: LauncherThemeDescriptor.visibleResultCount(
                    for: preferences.design, preference: preferences.visibleResultCount)
            )
        case .liquidGlass:
            return LauncherThemeDescriptor(
                environment: environment,
                design: .liquidGlass,
                isDark: dark,
                width: LauncherLiquidGlassMetrics.width,
                cornerRadius: LauncherLiquidGlassMetrics.cornerRadius,
                searchHeight: LauncherLiquidGlassMetrics.searchHeight,
                // Results keep the reference interface's 56-point pitch independently of the search capsule.
                rowHeight: LauncherLiquidGlassMetrics.rowHeight,
                searchFontSize: LauncherLiquidGlassMetrics.searchFontSize,
                searchHorizontalInset: LauncherLiquidGlassMetrics.searchHorizontalInset,
                searchVerticalInset: LauncherLiquidGlassMetrics.searchVerticalInset,
                resultHorizontalInset: LauncherLiquidGlassMetrics.resultHorizontalInset,
                resultTopInset: LauncherLiquidGlassMetrics.resultTopInset,
                resultBottomInset: LauncherLiquidGlassMetrics.resultBottomInset,
                rowSpacing: 0,
                surface: .glass,
                appearance: appearance,
                backgroundColor: dark ? NSColor(calibratedWhite: 0.035, alpha: 0.99) : NSColor(calibratedWhite: 0.99, alpha: 0.99),
                // Increase Contrast keeps the solid accent band and its selected text colors.
                selectionColor: contrast
                    ? .controlAccentColor
                    : (dark
                        ? NSColor(
                            srgbRed: LauncherLiquidGlassMetrics.darkSelectionLift,
                            green: LauncherLiquidGlassMetrics.darkSelectionLift,
                            blue: LauncherLiquidGlassMetrics.darkSelectionLift, alpha: 1)
                        : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: LauncherLiquidGlassMetrics.lightSelectionOpacity)),
                selectedTextColor: LauncherSemanticInk.accentText,
                selectedShortcutTextColor: LauncherSemanticInk.accentText,
                // The glass brings no shadow of its own. The native window shadow, tracing
                // the capsule, draws the contact line and the rim at the capsule's ends.
                hasShadow: true,
                subtitleKinds: preferences.subtitleKinds,
                showsShortcuts: preferences.showsShortcuts,
                originX: CGFloat(preferences.originX),
                originY: CGFloat(preferences.originY),
                visibleResultCount: LauncherThemeDescriptor.visibleResultCount(
                    for: preferences.design, preference: preferences.visibleResultCount),
                glassColour: preferences.glassColour
            )
        }
    }
}
