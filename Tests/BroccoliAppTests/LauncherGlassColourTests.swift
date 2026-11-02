import AppKit
import QuartzCore
import XCTest
@testable import BroccoliApp

/// Detached views only: these checks never order a window or acquire keyboard focus.
@MainActor
final class LauncherGlassColourTests: XCTestCase {
    func testExistingPreferencesKeepTheirAppearanceAndDisableCustomColour() throws {
        let data = Data(#"{"design":"liquidGlass","mode":"dark","visibleResultCount":5,"originX":0.2,"showsShortcuts":false}"#.utf8)
        let value = try JSONDecoder().decode(LauncherAppearancePreferences.self, from: data)
        XCTAssertFalse(value.glassColour.enabled)
        XCTAssertEqual(value.mode, .dark)
        XCTAssertEqual(value.visibleResultCount, 5)
        XCTAssertEqual(value.originX, 0.2)
        XCTAssertFalse(value.showsShortcuts)
    }

    func testMalformedCustomizationDoesNotResetOtherPreferences() throws {
        let data = Data(#"{"mode":"light","visibleResultCount":4,"glassColour":{"enabled":true,"red":"invalid"}}"#.utf8)
        let value = try JSONDecoder().decode(LauncherAppearancePreferences.self, from: data)
        XCTAssertFalse(value.glassColour.enabled)
        XCTAssertEqual(value.mode, .light)
        XCTAssertEqual(value.visibleResultCount, 4)
    }

    func testSavedColourRoundTripsWhileDisabledOrUsingMinimal() throws {
        var value = LauncherAppearancePreferences.defaults(design: .minimal)
        value.glassColour = .init(enabled: false, red: 0.8, green: 0.1, blue: 0.3, strength: 0.7)
        let encoded = try PropertyListEncoder().encode(value)
        XCTAssertEqual(try PropertyListDecoder().decode(LauncherAppearancePreferences.self, from: encoded), value)
    }

    func testComponentsSanitizeWithoutChangingOtherSettings() {
        var value = LauncherAppearancePreferences.defaults()
        value.glassColour = .init(enabled: true, red: .nan, green: -1, blue: 2, strength: .infinity)
        value.sanitize()
        XCTAssertEqual(value.glassColour, .init(enabled: true, red: 0.2, green: 0, blue: 1, strength: 0.5))
        XCTAssertEqual(value.mode, .system)
        XCTAssertEqual(value.visibleResultCount, 7)
    }

    func testDisabledAndZeroStrengthRemoveTheColourWash() {
        var colour = LauncherGlassColourPreferences()
        XCTAssertNil(LauncherLiquidGlassMetrics.glassColourGradient(colour))
        colour.enabled = true
        colour.strength = 0
        XCTAssertNil(LauncherLiquidGlassMetrics.glassColourGradient(colour))
    }

    func testColourIsAVisualChangeAndKeepsTheSameLayout() {
        let original = LauncherAppearancePreferences.defaults()
        var changed = original
        changed.glassColour.enabled = true
        changed.glassColour.red = 0.8
        XCTAssertTrue(changed.hasSameLayout(as: original))
        changed.visibleResultCount = 3
        XCTAssertFalse(changed.hasSameLayout(as: original))
    }

    func testSurfaceKeepsCustomColourAcrossResizeAndAppearanceWithoutReplacingContent() throws {
        let surface = LauncherLiquidGlassSurfaceView(stabilizesMaterial: false)
        let glass = surface.glass
        let content = NSView()
        surface.setContentView(content)
        var preferences = LauncherAppearancePreferences.defaults()
        preferences.glassColour = .init(enabled: true, red: 0.1, green: 0.3, blue: 0.9, strength: 0.6)
        for (mode, name) in [(LauncherAppearanceMode.light, NSAppearance.Name.aqua), (.dark, .darkAqua)] {
            preferences.mode = mode
            surface.appearance = NSAppearance(named: name)
            surface.updateAppearance(theme(preferences))
            for height: CGFloat in [57, 400, 57] {
                surface.setFrameSize(NSSize(width: 640, height: height))
                surface.layoutSubtreeIfNeeded()
                XCTAssertTrue(surface.glass === glass)
                XCTAssertTrue(content.superview === surface.contentHost)
                XCTAssertEqual(glass.tintColor, LauncherLiquidGlassMetrics.glassTint(isDark: mode == .dark),
                               "Custom colour must never become a uniform native material tint")
                let gradient = try XCTUnwrap(surface.colourGradientLayer)
                let colours = try XCTUnwrap(gradient.colors as? [CGColor])
                let top = try XCTUnwrap(NSColor(cgColor: colours[0])?.usingColorSpace(.sRGB))
                XCTAssertEqual(top.redComponent, 0.1, accuracy: 0.001)
                XCTAssertEqual(top.blueComponent, 0.9, accuracy: 0.001)
                XCTAssertEqual(top.alphaComponent, 0.576, accuracy: 0.001)
                XCTAssertEqual(colours.last?.alpha, 0)
                let end = try XCTUnwrap(gradient.locations?.last).doubleValue
                XCTAssertEqual(end * Double(height), 57, accuracy: 0.001,
                               "Result expansion must not stretch the colour fade")
                XCTAssertNil(gradient.animationKeys())
            }
        }
        preferences.glassColour.enabled = false
        surface.updateAppearance(theme(preferences))
        XCTAssertNil(glass.tintColor, "Disabling customization restores untinted Dark glass immediately")
        XCTAssertNil(surface.colourGradientLayer)
    }

    func testAccessibilityOverridesAndMinimalIgnoreCustomColour() {
        var preferences = LauncherAppearancePreferences.defaults()
        preferences.mode = .light
        preferences.glassColour.enabled = true
        let surface = LauncherLiquidGlassSurfaceView(stabilizesMaterial: false)
        surface.appearance = NSAppearance(named: .aqua)
        for environment in [
            LauncherAppearanceEnvironment(reducesTransparency: true, increasesContrast: false),
            LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: true),
        ] {
            surface.updateAppearance(LauncherThemeController().descriptor(for: preferences, environment: environment))
            XCTAssertEqual(surface.glass.tintColor, LauncherLiquidGlassMetrics.lightGlassTint)
            XCTAssertNil(surface.colourGradientLayer)
        }
        preferences.design = .minimal
        XCTAssertFalse(theme(preferences).glassColour.enabled)
        XCTAssertTrue(preferences.glassColour.enabled, "Switching design retains the saved choice")
    }

    func testPreviewAppliesColourInPlaceAndPreservesQueryAndSelection() throws {
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: false, increasesContrast: false)
        })
        var preferences = LauncherAppearancePreferences.defaults()
        preferences.mode = .dark
        let host = LauncherInteractivePreviewHostView(
            configuration: renderer.interactiveConfiguration(for: preferences),
            interactive: true, fillsWidth: false)
        let content = try XCTUnwrap(host.content)
        content.setInteractiveQuery("screen")
        let selection = content.selectedResultID
        let surface = try XCTUnwrap(content.subviews.first as? LauncherLiquidGlassSurfaceView)
        let glass = surface.glass
        preferences.glassColour.enabled = true
        host.update(configuration: renderer.interactiveConfiguration(for: preferences),
                    interactive: true, fillsWidth: false)
        XCTAssertTrue(host.content === content)
        XCTAssertTrue(surface.glass === glass)
        XCTAssertEqual(content.interactiveQuery, "screen")
        XCTAssertEqual(content.selectedResultID, selection)
        XCTAssertNil(glass.tintColor)
        XCTAssertNotNil(surface.colourGradientLayer)
        XCTAssertEqual(surface.colourGradientLayer?.colors as? [CGColor],
                       LauncherLiquidGlassMetrics.glassColourGradient(preferences.glassColour))
        preferences.glassColour.enabled = false
        host.update(configuration: renderer.interactiveConfiguration(for: preferences),
                    interactive: true, fillsWidth: false)
        XCTAssertTrue(host.content === content)
        XCTAssertNil(glass.tintColor)
        XCTAssertNil(surface.colourGradientLayer)
    }

    func testGradientCompositesAtTheTopAndExposesTheBackdropBelow() throws {
        let surface = LauncherLiquidGlassSurfaceView(stabilizesMaterial: false)
        surface.setFrameSize(NSSize(width: 640, height: 400))
        var preferences = LauncherAppearancePreferences.defaults()
        preferences.glassColour = .init(enabled: true, red: 0, green: 0, blue: 0, strength: 1)
        surface.updateAppearance(theme(preferences))
        let context = try XCTUnwrap(CGContext(data: nil, width: 640, height: 400,
            bitsPerComponent: 8, bytesPerRow: 640 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.8, green: 0.6, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
        let gradient = try XCTUnwrap(surface.colourGradientLayer)
        gradient.render(in: context)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        func red(atY y: Int) -> Int { Int(pixels[(y * 640 + 320) * 4]) }
        // Bitmap scanlines run top to bottom; the wash must fade downward.
        XCTAssertLessThan(red(atY: 0), 20, "No hard untreated strip beside the shared clip")
        XCTAssertLessThan(abs(red(atY: 0) - red(atY: 1)), 10)
        XCTAssertLessThan(red(atY: 4), 40, "The selected black must be concentrated at the top")
        XCTAssertGreaterThan(red(atY: 35), red(atY: 4))
        XCTAssertEqual(red(atY: 60), 204, accuracy: 1, "Results retain the native backdrop")
        XCTAssertEqual(red(atY: 200), 204, accuracy: 1)
        XCTAssertEqual(red(atY: 395), 204, accuracy: 1)
        XCTAssertTrue(gradient.superlayer === surface.contentHost.layer)
        XCTAssertNil(gradient.mask, "Use the original content clip instead of a second rounded boundary")
    }

    func testDisabledAndToggledOffRestoreTheOriginalHierarchy() throws {
        let surface = LauncherLiquidGlassSurfaceView(stabilizesMaterial: false)
        let content = NSView()
        surface.setContentView(content)
        let glass = surface.glass
        let originalSubviews = surface.subviews.map(ObjectIdentifier.init)
        let originalLayers = surface.contentHost.layer?.sublayers?.map(ObjectIdentifier.init) ?? []
        let originalRadius = surface.contentHost.layer?.cornerRadius
        let originalCurve = surface.contentHost.layer?.cornerCurve
        var preferences = LauncherAppearancePreferences.defaults()
        surface.updateAppearance(theme(preferences))
        XCTAssertNil(surface.colourGradientLayer)
        XCTAssertEqual(surface.contentHost.layer?.sublayers?.map(ObjectIdentifier.init) ?? [], originalLayers)
        for _ in 0..<3 {
            preferences.glassColour.enabled = true
            surface.updateAppearance(theme(preferences))
            let gradient = try XCTUnwrap(surface.colourGradientLayer)
            XCTAssertTrue(surface.contentHost.layer?.sublayers?.first === gradient)
            preferences.glassColour.red = 0.75
            surface.updateAppearance(theme(preferences))
            XCTAssertTrue(surface.colourGradientLayer === gradient)
            preferences.glassColour.enabled = false
            surface.updateAppearance(theme(preferences))
            XCTAssertNil(surface.colourGradientLayer)
            XCTAssertNil(gradient.superlayer)
            XCTAssertTrue(surface.glass === glass)
            XCTAssertEqual(surface.subviews.map(ObjectIdentifier.init), originalSubviews)
            XCTAssertEqual(surface.contentHost.layer?.sublayers?.map(ObjectIdentifier.init) ?? [], originalLayers)
            XCTAssertEqual(surface.contentHost.layer?.cornerRadius, originalRadius)
            XCTAssertEqual(surface.contentHost.layer?.cornerCurve, originalCurve)
            XCTAssertTrue(content.superview === surface.contentHost)
        }
    }

    func testZeroStrengthRemovesLayerAndCanRestoreTheSameColourAfterResize() throws {
        let surface = LauncherLiquidGlassSurfaceView(stabilizesMaterial: false)
        var preferences = LauncherAppearancePreferences.defaults()
        preferences.glassColour.enabled = true
        surface.updateAppearance(theme(preferences))
        let previous = try XCTUnwrap(surface.colourGradientLayer)
        preferences.glassColour.strength = 0
        surface.updateAppearance(theme(preferences))
        XCTAssertNil(surface.colourGradientLayer)
        XCTAssertNil(previous.superlayer)
        surface.setFrameSize(NSSize(width: 640, height: 449))
        preferences.glassColour.strength = 0.5
        surface.updateAppearance(theme(preferences))
        let gradient = try XCTUnwrap(surface.colourGradientLayer)
        XCTAssertEqual(gradient.frame, surface.contentHost.bounds)
        XCTAssertEqual(try XCTUnwrap(gradient.locations?.last).doubleValue * 449, 57, accuracy: 0.001)
    }

    func testAccessibilityAndDesignTransitionsDetachAndRestoreColour() throws {
        let surface = LauncherLiquidGlassSurfaceView(stabilizesMaterial: false)
        var preferences = LauncherAppearancePreferences.defaults()
        preferences.glassColour.enabled = true
        for environment in [
            LauncherAppearanceEnvironment(reducesTransparency: true, increasesContrast: false),
            LauncherAppearanceEnvironment(reducesTransparency: false, increasesContrast: true),
        ] {
            surface.updateAppearance(theme(preferences))
            let gradient = try XCTUnwrap(surface.colourGradientLayer)
            surface.updateAppearance(LauncherThemeController().descriptor(for: preferences, environment: environment))
            XCTAssertNil(surface.colourGradientLayer)
            XCTAssertNil(gradient.superlayer)
            surface.updateAppearance(theme(preferences))
            XCTAssertNotNil(surface.colourGradientLayer)
        }
        preferences.design = .minimal
        var minimal = theme(preferences)
        // Eligibility must check the design even if a caller supplies a custom value.
        minimal.glassColour = preferences.glassColour
        surface.updateAppearance(minimal)
        XCTAssertNil(surface.colourGradientLayer)
        preferences.design = .liquidGlass
        surface.updateAppearance(theme(preferences))
        XCTAssertNotNil(surface.colourGradientLayer)
    }

    func testRepeatedUpdatesKeepLayerColoursAndLocationsWithoutAnimations() throws {
        let surface = LauncherLiquidGlassSurfaceView(stabilizesMaterial: false)
        surface.setFrameSize(NSSize(width: 640, height: 337))
        var preferences = LauncherAppearancePreferences.defaults()
        preferences.glassColour.enabled = true
        let descriptor = theme(preferences)
        surface.updateAppearance(descriptor)
        let gradient = try XCTUnwrap(surface.colourGradientLayer)
        let colours = try XCTUnwrap(gradient.colors as? [CGColor])
        let locations = gradient.locations
        for _ in 0..<100 {
            surface.updateAppearance(descriptor)
            surface.layoutSubtreeIfNeeded()
            XCTAssertTrue(surface.colourGradientLayer === gradient)
            let updated = try XCTUnwrap(gradient.colors as? [CGColor])
            XCTAssertTrue(colours[0] === updated[0], "Do not rebuild colours on identical updates")
            XCTAssertEqual(gradient.locations, locations)
            XCTAssertNil(gradient.mask)
            XCTAssertNil(gradient.animationKeys())
        }
    }

    func testSettingsSearchFindsColourAndStrength() {
        for term in ["glass", "colour", "color", "tint", "strength"] {
            XCTAssertTrue(SettingsSearchItem.all.contains { $0.id == "glass-colour" && $0.matches(term) })
        }
    }

    private func theme(_ preferences: LauncherAppearancePreferences) -> LauncherThemeDescriptor {
        LauncherThemeController().descriptor(for: preferences, environment: .init(
            reducesTransparency: false, increasesContrast: false))
    }
}
