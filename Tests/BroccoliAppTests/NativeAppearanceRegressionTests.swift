import AppKit
import BroccoliCore
import SwiftUI
import XCTest
@testable import BroccoliApp

@MainActor
final class NativeAppearanceRegressionTests: XCTestCase {
    func testLauncherOverridesKeepSystemArtworkWhileChangingSurfaceAppearance() throws {
        // An adaptive source makes a wrong appearance visible in the resulting pixels,
        // without depending on which icon renditions this version of macOS ships.
        let adaptiveIcon = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { rect in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            (dark ? NSColor.blue : NSColor.red).setFill()
            rect.fill()
            return true
        }
        for systemAppearance in [LauncherPreviewResolvedAppearance.light, .dark] {
            for contrast in [false, true] {
                let environment = LauncherAppearanceEnvironment(
                    reducesTransparency: false, increasesContrast: contrast,
                    resolvedAppearance: systemAppearance, backingScale: 2)
                for design in LauncherDesign.allCases {
                    var fingerprints: Set<Int> = []
                    for mode in [LauncherAppearanceMode.system, .light, .dark] {
                        var preferences = LauncherAppearancePreferences.defaults(design: design)
                        preferences.mode = mode
                        let theme = LauncherThemeController().descriptor(for: preferences, environment: environment)
                        XCTAssertEqual(theme.iconContext.appearance, systemAppearance)
                        XCTAssertEqual(theme.iconContext.increasesContrast, contrast)
                        XCTAssertEqual(theme.iconContext.backingScale, 2)
                        let expectedDark = mode == .system ? systemAppearance == .dark : mode == .dark
                        XCTAssertEqual(theme.isDark, expectedDark)
                        XCTAssertEqual(theme.drawingAppearance.bestMatch(from: [.aqua, .darkAqua]),
                                       expectedDark ? .darkAqua : .aqua)
                        let key = LauncherPreviewCacheKey(design: design, appearance: mode, environment: environment)
                        XCTAssertEqual(key.iconContext, theme.iconContext, "Preview and launcher share native artwork")

                        var icon: MaterializedSystemSettingsIcon?
                        theme.iconContext.drawingAppearance.performAsCurrentDrawingAppearance {
                            icon = SystemSettingsNativeIconResolver.materializeImage(
                                adaptiveIcon, pointSize: theme.iconContext.pointSize, backingScale: 2)
                        }
                        fingerprints.insert(try XCTUnwrap(icon).fingerprint)
                    }
                    XCTAssertEqual(fingerprints.count, 1, "Launcher overrides must preserve native icon pixels")
                }
            }
        }
    }

    func testLiquidSurfaceGlassAcrossAppearanceAndAccessibilityMatrix() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            for transparency in [false, true] {
                for contrast in [false, true] {
                    for motion in [false, true] {
                        let environment = LauncherAppearanceEnvironment(
                            reducesTransparency: transparency, increasesContrast: contrast,
                            resolvedAppearance: dark ? .dark : .light, reducesMotion: motion,
                            backingScale: 2)
                        let theme = LauncherThemeController().descriptor(
                            for: .defaults(design: .liquidGlass), environment: environment)
                        XCTAssertEqual(theme.environment, environment)
                        XCTAssertEqual(theme.isDark, dark)
                        XCTAssertEqual(theme.surface, .glass)
                        XCTAssertTrue(theme.hasShadow)
                        XCTAssertEqual(theme.iconContext.pointSize, 45)
                        let surface = LauncherLiquidGlassSurfaceView(
                            frame: NSRect(x: 0, y: 0, width: theme.width, height: theme.searchHeight))
                        surface.appearance = theme.drawingAppearance
                        surface.layoutSubtreeIfNeeded()
                        // The persistent glass carries every appearance/accessibility
                        // combination. Native accessibility material changes still need
                        // live inspection; injecting these flags checks our policy only.
                        surface.assertNativeGlass(dark: dark)
                        XCTAssertEqual(theme.usesDeepWindowShadow, true)
                        XCTAssertEqual(theme.searchFieldInkBlend, dark ? .plusLighter : .plusDarker)
                        XCTAssertEqual(theme.searchAccessoryInkBlend, dark ? .plusLighter : .plusDarker)
                        XCTAssertEqual(theme.searchAccessoryInkCeiling != nil, dark)
                        // The reference interface's neutral band keeps row colors; Increase Contrast keeps
                        // the solid accent band and the selected text colors.
                        XCTAssertEqual(theme.selectionRecolorsContent, contrast)
                        if contrast {
                            XCTAssertTrue(theme.selectionColor.isEqual(NSColor.controlAccentColor))
                            XCTAssertNil(theme.selectionBandInkBlend)
                        } else {
                            let band = try XCTUnwrap(theme.selectionColor.usingColorSpace(.sRGB))
                            XCTAssertEqual(band.redComponent, dark ? 35.0 / 255 : 0, accuracy: 0.0001)
                            XCTAssertEqual(band.alphaComponent, dark ? 1 : 0.11, accuracy: 0.0001)
                            XCTAssertEqual(theme.selectionBandInkBlend, dark ? .plusLighter : nil)
                        }
                        let minimal = LauncherThemeController().descriptor(
                            for: .defaults(design: .minimal), environment: environment)
                        let expectedMinimalSurface: LauncherThemeDescriptor.Surface =
                            transparency || contrast ? .opaque : (dark ? .blurredFill : .ultraThick)
                        XCTAssertEqual(minimal.surface, expectedMinimalSurface)
                    }
                }
            }
        }
    }

    func testVisibleAppearanceChangesPreserveEditorCompositionRowsAndScroll() throws {
        _ = NSApplication.shared
        let panel = LauncherPanelController()
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .light
        panel.applyAppearance(preferences)
        panel.showForAutomatedTests()
        defer { panel.dismiss(notify: false) }
        panel.setMode(.main, initialQuery: "screen")
        panel.apply(LauncherPreviewFixture.standard.results)
        let window = panel.visibilityIsolationWindow
        let root = try XCTUnwrap(window.contentView)
        let field = try XCTUnwrap(descendants(root).compactMap { $0 as? NSSearchField }.first)
        let cell = field.cell
        let nativeField = try XCTUnwrap(field as? LauncherNativeSearchField)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        _ = panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:)))
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        editor.setMarkedText("入力", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: editor.selectedRange())
        let text = editor.string
        let query = panel.query
        let marked = editor.markedRange()
        let caret = editor.selectedRange()
        let selection = panel.selectedResultID
        let scroll = try XCTUnwrap(descendants(root).compactMap { $0 as? NSScrollView }.first)
        let scrollOrigin = scroll.contentView.bounds.origin
        for mode in [LauncherAppearanceMode.dark, .light, .dark] {
            preferences.mode = mode
            panel.applyAppearance(preferences, force: true)
            XCTAssertTrue(window.contentView === root)
            XCTAssertTrue(window.firstResponder === editor)
            XCTAssertTrue(field.cell === cell)
            XCTAssertEqual(nativeField.centeredPlaceholderAttributedString?.string, "Search Broccoli")
            XCTAssertEqual(
                nativeField.centeredPlaceholderAttributedString?.attribute(
                    .foregroundColor, at: 0, effectiveRange: nil
                ) as? NSColor,
                LauncherThemeController().descriptor(for: preferences).searchPlaceholderColor
            )
            XCTAssertEqual(editor.string, text)
            XCTAssertEqual(panel.query, query)
            XCTAssertEqual(editor.selectedRange(), caret)
            XCTAssertEqual(editor.markedRange(), marked)
            XCTAssertEqual(panel.selectedResultID, selection)
            XCTAssertEqual(scroll.contentView.bounds.origin, scrollOrigin)
            XCTAssertEqual(
                field.textColor,
                LauncherThemeController().descriptor(for: preferences).searchTextColor
            )
            XCTAssertNotNil((field.cell as? NSSearchFieldCell)?.searchButtonCell?.image)
        }
        editor.unmarkText()
        var executed: String?
        panel.onExecute = { executed = $0.entry.id }
        XCTAssertTrue(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(executed, selection)
        XCTAssertTrue(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
    }

    func testLayerSelectionResolvesInEffectiveAppearanceAfterAChange() throws {
        _ = NSApplication.shared
        let result = LauncherPreviewFixture.standard.results[2]
        let row = ResultRowView()
        // Increase Contrast keeps the accent band, a dynamic color.
        let theme = LauncherThemeController().descriptor(
            for: .defaults(design: .liquidGlass), reducedTransparency: false, increasedContrast: true)
        row.configure(result: result, icon: IconCache(startsNativeIconResolution: false).image(for: result.entry),
                      confirmation: false, row: 0, selected: true, theme: theme)
        let band = row.selectionBandView
        for name in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastDarkAqua] {
            row.appearance = NSAppearance(named: name)
            row.viewDidChangeEffectiveAppearance()
            row.effectiveAppearance.performAsCurrentDrawingAppearance {
                XCTAssertEqual(band.layer?.backgroundColor, NSColor.controlAccentColor.cgColor)
            }
        }
        row.setSelected(false)
        XCTAssertEqual(band.layer?.backgroundColor, NSColor.clear.cgColor)
    }

    func testInteractivePreviewKeepsContentQuerySelectionAndFocusDuringAppearanceUpdate() throws {
        _ = NSApplication.shared
        let renderer = LauncherPreviewRenderer()
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .light
        let host = LauncherInteractivePreviewHostView(configuration: renderer.interactiveConfiguration(for: preferences),
                                                      interactive: true, fillsWidth: false)
        let window = BroccoliAppTestWindows.window(
            size: NSSize(width: 640, height: 300),
            styleMask: [.titled]
        )
        window.contentView = host
        defer { window.orderOut(nil) }
        let content = try XCTUnwrap(host.content)
        content.setInteractiveQuery("screen")
        XCTAssertTrue(content.moveInteractiveSelection(up: false))
        window.makeFirstResponder(content.previewSearchField)
        let responder = window.firstResponder
        let selected = content.selectedResultID
        for mode in [LauncherAppearanceMode.dark, .light] {
            preferences.mode = mode
            host.update(configuration: renderer.interactiveConfiguration(for: preferences), interactive: true, fillsWidth: false)
            XCTAssertTrue(host.content === content)
            XCTAssertEqual(content.interactiveQuery, "screen")
            XCTAssertEqual(content.selectedResultID, selected)
            XCTAssertTrue(window.firstResponder === responder)
            XCTAssertEqual(content.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), mode == .dark ? .darkAqua : .aqua)
        }
    }

    func testPreviewCacheIdentityIncludesMotionAndBackingScale() {
        let standard = LauncherPreviewEnvironment(reducesTransparency: false, increasesContrast: false)
        let motion = LauncherPreviewEnvironment(reducesTransparency: false, increasesContrast: false, reducesMotion: true)
        let scale = LauncherPreviewEnvironment(reducesTransparency: false, increasesContrast: false, backingScale: 1)
        let keys = [standard, motion, scale].map {
            LauncherPreviewCacheKey(design: .liquidGlass, appearance: .light, environment: $0)
        }
        XCTAssertEqual(Set(keys).count, 3)
    }

    func testOnlyDarkMinimalBlursTheDesktopBehindThePanel() {
        _ = NSApplication.shared
        XCTAssertTrue(LauncherWindowBackdropBlur.isAvailable)
        let panel = LauncherPanelController(
            environmentProvider: { .init(reducesTransparency: false, increasesContrast: false) },
            expansionAnimationDuration: { 0 })
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        preferences.mode = .dark
        panel.applyAppearance(preferences)
        XCTAssertEqual(panel.windowBackdropBlurRadius, LauncherMinimalMetrics.darkBackdropBlurRadius)

        preferences.mode = .light
        panel.applyAppearance(preferences)
        XCTAssertEqual(panel.windowBackdropBlurRadius, 0, "Light uses its material, not the window blur")

        preferences.mode = .dark
        panel.applyAppearance(preferences)
        preferences.design = .liquidGlass
        panel.applyAppearance(preferences)
        XCTAssertEqual(panel.windowBackdropBlurRadius, 0, "Liquid Glass supplies its own backdrop")
    }

    /// WindowServer clips the backdrop blur and the shadow's rim to the window's shape. A
    /// rounded fill inside a rectangular window left a square edge with blurred desktop
    /// showing inside each corner.
    func testMinimalWindowShapeFollowsTheRoundedSurface() throws {
        _ = NSApplication.shared
        let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
        let window = panel.visibilityIsolationWindow
        let radius = LauncherMinimalMetrics.cornerRadius
        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
            preferences.mode = mode
            panel.applyAppearance(preferences)
            let mask = try XCTUnwrap(window.value(forKey: "_cornerMask") as? NSImage, "\(mode)")
            XCTAssertEqual(mask.size, NSSize(width: radius * 2 + 1, height: radius * 2 + 1))
            XCTAssertEqual(mask.capInsets.top, radius)
            XCTAssertEqual(mask.capInsets.left, radius)
            XCTAssertEqual(mask.capInsets.bottom, radius)
            XCTAssertEqual(mask.capInsets.right, radius)
            XCTAssertEqual(mask.resizingMode, .stretch)

            let pixels = Int(mask.size.width * 2)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            bitmap.size = mask.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            mask.draw(in: NSRect(origin: .zero, size: mask.size))
            NSGraphicsContext.restoreGraphicsState()
            XCTAssertLessThan(bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0.1, "The corner is cut")
            XCTAssertEqual(bitmap.colorAt(x: pixels / 2, y: pixels / 2)?.alphaComponent ?? 0, 1, accuracy: 0.01)
        }

        panel.applyAppearance(.defaults(design: .liquidGlass))
        let glassMask = try XCTUnwrap(
            window.value(forKey: "_cornerMask") as? NSImage,
            "Without a window shape the expanded panel's shadow is traced with square corners"
        )
        let glassRadius = LauncherLiquidGlassMetrics.cornerRadius
        let glassGeometry = LauncherWindowCornerMask.key(
            radius: glassRadius, continuous: window.frame.height > LauncherLiquidGlassMetrics.searchHeight,
            height: window.frame.height,
            scale: window.backingScaleFactor)
        XCTAssertEqual(glassMask.size, glassGeometry.size)
        XCTAssertEqual(glassMask.capInsets.top, glassGeometry.capInsets.top)
        XCTAssertEqual(glassMask.capInsets.left, glassGeometry.capInsets.left)
    }

    func testLiquidPanelWindowBoundaryMatchesSurfaceAcrossExpansion() throws {
        _ = NSApplication.shared
        let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
        let window = panel.visibilityIsolationWindow
        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = mode
            panel.applyAppearance(preferences)
            panel.setMode(.main, initialQuery: "screen")
            for results in [[], LauncherPreviewFixture.standard.results, []] {
                panel.apply(results)
                let root = try XCTUnwrap(window.contentView)
                root.layoutSubtreeIfNeeded()
                let surface = try XCTUnwrap(descendants(root).compactMap { $0 as? LauncherLiquidGlassSurfaceView }.first)
                XCTAssertTrue(window.hasShadow)
                XCTAssertFalse(window.isOpaque)
                XCTAssertFalse(root.isOpaque)
                XCTAssertEqual(window.backgroundColor, .clear)
                XCTAssertEqual(surface.frame, root.bounds, "The shadow window must not surround an inset second surface rectangle")
                XCTAssertEqual(window.frame.size, surface.frame.size)
                XCTAssertEqual(surface.frame.width, LauncherLiquidGlassMetrics.width)
                for glass in [surface.glass] {
                    XCTAssertTrue(glass.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == (mode == .dark ? .darkAqua : .aqua))
                }
                surface.assertNativeGlass(dark: mode == .dark)
                let boundary = try XCTUnwrap(root.layer)
                let clip = try XCTUnwrap(surface.contentHost.layer)
                // The glass draws its own edge. The only other rounded clip is the content's,
                // and the window boundary does not clip a second time.
                XCTAssertFalse(boundary.masksToBounds)
                let clippingLayers = ([boundary] + descendants(root).compactMap(\.layer)).filter {
                    $0.masksToBounds && $0.cornerRadius == clip.cornerRadius
                }
                XCTAssertEqual(clippingLayers, [clip])
                XCTAssertEqual(boundary.borderWidth, 0)
                XCTAssertEqual(boundary.shadowOpacity, 0, "Retain AppKit's window shadow, without a second layer shadow")
                try assertTransparentWindowCorners(root: boundary, clip: clip)
            }
        }
        panel.applyAppearance(.defaults(design: .minimal))
        XCTAssertTrue(window.hasShadow)
        let minimalRoot = try XCTUnwrap(window.contentView)
        minimalRoot.layoutSubtreeIfNeeded()
        XCTAssertTrue(descendants(minimalRoot).filter { $0 is NSGlassEffectView }.isEmpty)
        let minimalSurface = try XCTUnwrap(
            descendants(minimalRoot).compactMap { $0 as? LauncherMinimalMaterialSurfaceView }.first
        )
        XCTAssertEqual(minimalSurface.frame, minimalRoot.bounds)
        XCTAssertEqual(window.frame.size, minimalSurface.frame.size)
        XCTAssertEqual(minimalSurface.layer?.shadowOpacity ?? 0, 0)
        XCTAssertFalse(minimalSurface.layer?.masksToBounds == true)
        XCTAssertTrue(minimalSurface.materialClip.layer?.masksToBounds == true)
        XCTAssertEqual(minimalSurface.rim.layer?.borderWidth ?? 0, 0, accuracy: 0.001)
        XCTAssertTrue(minimalSurface.rim.isHidden)
        XCTAssertFalse(minimalSurface.rim.layer?.masksToBounds == true)
        let minimalRimWidth = LauncherMinimalMetrics.rimWidth(
            forBackingScale: minimalSurface.window?.backingScaleFactor ?? 2
        )
        XCTAssertEqual(
            minimalSurface.rim.frame,
            minimalSurface.bounds.insetBy(dx: minimalRimWidth / 2, dy: minimalRimWidth / 2)
        )
        let minimalFillInset = LauncherMinimalMetrics.fillInset(
            forBackingScale: minimalSurface.window?.backingScaleFactor ?? 2
        )
        XCTAssertEqual(
            minimalSurface.materialClip.frame,
            minimalSurface.bounds.insetBy(dx: minimalFillInset, dy: minimalFillInset)
        )
    }

    /// The reference interface's deep shadow comes from the window's private shadow type. Only Liquid Glass
    /// asks for it, only on macOS 27 and later, and Minimal keeps the system's borderless
    /// shadow even after Liquid Glass has installed the override.
    func testOnlyLiquidGlassAsksForNativeDeepWindowShadow() throws {
        // Dispatch as AppKit's own message send does. Key-value coding caches a class's
        // accessor, so it would keep answering with AppKit's method after the override is added.
        func shadowOptions(_ window: NSWindow) throws -> UInt64 {
            let selector = NSSelectorFromString("shadowOptions")
            let implementation = try XCTUnwrap(class_getMethodImplementation(object_getClass(window), selector))
            typealias Function = @convention(c) (AnyObject, Selector) -> UInt64
            return unsafeBitCast(implementation, to: Function.self)(window, selector)
        }
        _ = NSApplication.shared
        let plain = BroccoliAppTestWindows.panel(
            size: NSSize(width: 100, height: 100),
            styleMask: [.borderless, .nonactivatingPanel]
        )
        plain.hasShadow = true
        let systemOptions = try shadowOptions(plain)
        XCTAssertEqual(systemOptions, 2, "A borderless window with a shadow gets the token shadow")

        let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
        let window = panel.visibilityIsolationWindow
        panel.applyAppearance(.defaults(design: .minimal))
        XCTAssertFalse(panel.usesDeepWindowShadow)
        XCTAssertEqual(try shadowOptions(window), systemOptions)
        let minimalShadow = window.value(forKey: "shadowParameters") as? NSDictionary

        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = mode
            panel.applyAppearance(preferences)
            XCTAssertTrue(window.hasShadow)
            XCTAssertTrue(panel.usesDeepWindowShadow)
            if #available(macOS 27, *) {
                XCTAssertEqual(try shadowOptions(window), 1, "the reference interface's deep shadow")
            } else {
                XCTAssertEqual(try shadowOptions(window), systemOptions)
            }
        }

        panel.applyAppearance(.defaults(design: .minimal))
        XCTAssertTrue(window.hasShadow)
        XCTAssertFalse(panel.usesDeepWindowShadow)
        XCTAssertEqual(try shadowOptions(window), systemOptions, "Minimal keeps the system's borderless shadow")
        XCTAssertEqual(window.value(forKey: "shadowParameters") as? NSDictionary, minimalShadow)
        window.hasShadow = false
        XCTAssertEqual(try shadowOptions(window), 0, "The override still defers to AppKit without a shadow")
        window.hasShadow = true
        XCTAssertEqual(try shadowOptions(plain), systemOptions, "Other windows are unaffected")
    }

    /// The glass fades its content after an appearance change, even while the launcher is
    /// hidden. Opening the launcher stays instant: it does not inherit that fade.
    func testPresentationDoesNotInheritTheGlassAppearanceFade() async throws {
        _ = NSApplication.shared
        let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .light
        panel.applyAppearance(preferences, force: true)
        panel.showForAutomatedTests()
        panel.dismiss(notify: false)
        preferences.mode = .dark
        panel.applyAppearance(preferences)
        // The glass adds its fade on a later turn.
        try await Task.sleep(for: .milliseconds(50))
        let root = try XCTUnwrap(panel.visibilityIsolationWindow.contentView)
        let surface = try XCTUnwrap(descendants(root).compactMap { $0 as? LauncherLiquidGlassSurfaceView }.first)
        panel.showForAutomatedTests()
        defer { panel.dismiss(notify: false) }
        XCTAssertNil(surface.contentHost.layer?.animation(forKey: kCATransition))
        XCTAssertTrue(surface.contentHost.layer?.animationKeys()?.isEmpty ?? true)
    }

    func testVisibleExpansionPreservesCompactSurfaceConfigurationAndFocus() async throws {
        _ = NSApplication.shared
        let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .light
        panel.applyAppearance(preferences)
        panel.showForAutomatedTests()
        defer { panel.dismiss(notify: false) }
        panel.setMode(.main, initialQuery: "screen")
        panel.apply([])
        let window = panel.visibilityIsolationWindow
        XCTAssertTrue(window.isKeyWindow, "The glass shows its full treatment only in a key window")
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let surface = try XCTUnwrap(descendants(root).compactMap { $0 as? LauncherLiquidGlassSurfaceView }.first)
        let glass = surface.glass
        let content = surface.contentHost.subviews.first
        let glasses = Set([ObjectIdentifier(glass)])
        let responder = window.firstResponder
        let fixtures = LauncherPreviewFixture.standard.results

        for mode in [LauncherAppearanceMode.light, .dark, .light] {
            preferences.mode = mode
            panel.applyAppearance(preferences)
            for results in [Array(fixtures.prefix(1)), fixtures, []] {
                panel.apply(results)
                try await Task.sleep(for: .milliseconds(10))
                root.layoutSubtreeIfNeeded()
                XCTAssertTrue(window.contentView === root)
                XCTAssertEqual(Set(descendants(root).filter { $0 is NSGlassEffectView }.map(ObjectIdentifier.init)), glasses,
                               "Expansion must retain the compact bar's visible glass")
                XCTAssertTrue(surface.glass === glass)
                XCTAssertTrue(surface.contentHost.subviews.first === content)
                surface.assertNativeGlass(dark: mode == .dark, "\(mode) \(results.count)")
                let field = try XCTUnwrap(descendants(root).compactMap { $0 as? LauncherNativeSearchField }.first)
                XCTAssertEqual(LauncherInkBlend.applied(to: field), mode == .dark ? .plusLighter : .plusDarker)
                XCTAssertNil(field.accessoryInkBlend)
                XCTAssertEqual(field.accessoryInkCeilingView.isHidden, mode != .dark)
                XCTAssertTrue(window.firstResponder === responder)
                XCTAssertTrue(window.isKeyWindow)
                XCTAssertEqual(panel.query, "screen")
                XCTAssertEqual(root.layer?.borderWidth, 0)
                XCTAssertEqual(root.layer?.backgroundColor?.alpha ?? 0, 0)
            }
        }
    }

    private func assertTransparentWindowCorners(root: CALayer, clip boundary: CALayer) throws {
        XCTAssertEqual(boundary.bounds.size, root.bounds.size)
        // A solid probe exercises the surface's outer clipping, independent of the
        // material's sampling. This checks corner alpha, not blur or native shadow fidelity.
        let probe = CALayer()
        probe.frame = boundary.bounds
        probe.backgroundColor = NSColor.red.cgColor
        boundary.addSublayer(probe)
        defer { probe.removeFromSuperlayer() }
        let width = Int(boundary.bounds.width)
        let height = Int(boundary.bounds.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            boundary.render(in: context)
        }
        for (x, y) in [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)] {
            XCTAssertEqual(pixels[(y * width + x) * 4 + 3], 0, "Rounded window corners must remain transparent")
        }
        XCTAssertEqual(pixels[((height / 2) * width + width / 2) * 4 + 3], 255)
    }

    func testSurfaceRetainsItsGlassAcrossAppearanceScaleAndExpansion() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            for contrast in [false, true] {
                for scale: CGFloat in [1, 2] {
                    let environment = LauncherAppearanceEnvironment(
                        reducesTransparency: false, increasesContrast: contrast,
                        resolvedAppearance: dark ? .dark : .light, backingScale: scale)
                    let height = LauncherLiquidGlassMetrics.searchHeight
                    let surface = LauncherLiquidGlassSurfaceView(frame: NSRect(x: 0, y: 0, width: 160, height: height))
                    surface.appearance = environment.iconContext(mode: .system, pointSize: 40).drawingAppearance
                    let glass = surface.glass
                    let content = NSView()
                    surface.setContentView(content)
                    for height: CGFloat in [height, 200, height] {
                        surface.frame.size.height = height
                        surface.layoutSubtreeIfNeeded()
                        XCTAssertTrue(surface.glass === glass)
                        surface.assertNativeGlass(dark: dark, "contrast \(contrast) scale \(scale)")
                        XCTAssertEqual(content.convert(content.bounds, to: surface), surface.bounds)
                        XCTAssertTrue(content.superview === surface.contentHost)
                    }
                }
            }
        }
    }

    func testStructuralThemeChangesRetireOldSearchHeightConstraints() throws {
        _ = NSApplication.shared
        let panel = LauncherPanelController()
        for design in [LauncherDesign.liquidGlass, .minimal, .liquidGlass] {
            let preferences = LauncherAppearancePreferences.defaults(design: design)
            panel.applyAppearance(preferences)
            let root = try XCTUnwrap(panel.visibilityIsolationWindow.contentView)
            root.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(descendants(root).compactMap { $0 as? NSSearchField }.first)
            let theme = LauncherThemeController().descriptor(for: preferences)
            XCTAssertEqual(field.frame.height, theme.searchHeight - theme.searchControlVerticalInset * 2, accuracy: 1 / panel.visibilityIsolationWindow.backingScaleFactor)
            let ownedHeights = field.constraints.filter {
                $0.isActive && $0.identifier == "Broccoli.searchHeight"
            }
            XCTAssertEqual(ownedHeights.count, 1, "Reused search controls must not accumulate incompatible heights")
        }
    }

    func testMinimalAccessibilityFallbackKeepsInteractivePreviewEditingState() throws {
        _ = NSApplication.shared
        let environment = MutableAppearanceEnvironment(.init(reducesTransparency: false, increasesContrast: false))
        let renderer = LauncherPreviewRenderer(environmentProvider: { environment.value })
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        preferences.mode = .light
        let host = LauncherInteractivePreviewHostView(configuration: renderer.interactiveConfiguration(for: preferences),
                                                      interactive: true, fillsWidth: false)
        let content = try XCTUnwrap(host.content)
        content.setInteractiveQuery("screen")
        XCTAssertTrue(content.moveInteractiveSelection(up: false))
        let selection = content.selectedResultID
        for reduced in [true, false] {
            environment.value = LauncherAppearanceEnvironment(reducesTransparency: reduced, increasesContrast: reduced)
            host.update(configuration: renderer.interactiveConfiguration(for: preferences), interactive: true, fillsWidth: false)
            XCTAssertTrue(host.content === content)
            XCTAssertEqual(content.surfaceKind, reduced ? .opaque : .ultraThick)
            XCTAssertEqual(content.interactiveQuery, "screen")
            XCTAssertEqual(content.selectedResultID, selection)
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}

@MainActor
private final class MutableAppearanceEnvironment {
    var value: LauncherAppearanceEnvironment
    init(_ value: LauncherAppearanceEnvironment) { self.value = value }
}
