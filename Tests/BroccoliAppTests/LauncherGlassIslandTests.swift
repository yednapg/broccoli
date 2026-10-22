import AppKit
import XCTest
import SwiftUI
import ObjectiveC
@testable import BroccoliApp

/// One persistent visible glass follows both compact and expanded geometry.
@MainActor
final class LauncherGlassIslandTests: XCTestCase {
    private let barHeight = LauncherLiquidGlassMetrics.searchHeight
    private let width = LauncherLiquidGlassMetrics.width
    private let expandedRadius = LauncherLiquidGlassMetrics.expandedCornerRadius

    private func surface(height: CGFloat) -> LauncherLiquidGlassSurfaceView {
        let surface = LauncherLiquidGlassSurfaceView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        surface.setContentView(NSView())
        surface.layoutSubtreeIfNeeded()
        return surface
    }

    func testRepeatedThresholdCrossingsRetainTheVisibleGlassAndContent() {
        let surface = surface(height: barHeight)
        let glass = surface.glass
        let content = surface.contentHost.subviews.first
        let contentHost = surface.contentHost
        for dark in [false, true, false, true] {
            surface.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for height: CGFloat in [barHeight, 52, 30, barHeight, barHeight + 0.5, 120, 472, 80, barHeight, 54] {
                surface.frame.size.height = height
                surface.layoutSubtreeIfNeeded()
                XCTAssertTrue(surface.glass === glass, "At \(height) pt the drawn glass keeps its identity")
                surface.assertSpotlightGlass(dark: dark, "At \(height) pt")
                XCTAssertNil(surface.glass.contentView)
                XCTAssertTrue(surface.contentHost === contentHost)
                XCTAssertTrue(contentHost.superview === surface)
                XCTAssertTrue(surface.contentHost.subviews.first === content)
            }
        }
    }

    func testNothingSitsUnderTheGlassAndTheIslandsAreNotMerged() {
        let surface = surface(height: 300)
        let descendants = [surface] + allDescendants(of: surface)
        XCTAssertTrue(descendants.filter { $0 is NSVisualEffectView }.isEmpty,
                      "A material under the glass flattens the lens")
        XCTAssertTrue(descendants.filter { $0 is NSGlassEffectContainerView }.isEmpty,
                      "A container merges the glasses and renders at the merged size")
        XCTAssertEqual(Set(descendants.filter { $0 is NSGlassEffectView }.map(ObjectIdentifier.init)),
                       Set([ObjectIdentifier(surface.glass)]))
        XCTAssertEqual(surface.layer?.shadowOpacity ?? 0, 0, "Only the native window draws a shadow")
        XCTAssertEqual(surface.glass.frame, surface.bounds)
        XCTAssertEqual(surface.subviews, [surface.glass, surface.contentHost])
        XCTAssertNil(surface.glass.contentView)
        XCTAssertTrue(surface.contentHost.superview === surface)
        XCTAssertEqual(surface.glass.style, .regular)
    }

    /// Semantic labels retain their normal capabilities, while the overlay keeps blended
    /// ink outside the native glass content group so it can reach the actual backdrop.
    func testOverlayKeepsSemanticLabelsAndReceivesClicksOutsideTheGlassGroup() throws {
        let surface = LauncherLiquidGlassSurfaceView(frame: NSRect(x: 0, y: 0, width: width, height: 300))
        let content = NSView()
        let title = NSTextField(labelWithString: "Finder")
        title.textColor = .labelColor
        title.frame = NSRect(x: 71, y: 200, width: 120, height: 22)
        content.addSubview(title)
        surface.setContentView(content)
        surface.layoutSubtreeIfNeeded()
        content.layoutSubtreeIfNeeded()
        title.frame = NSRect(x: 71, y: 200, width: 120, height: 22)

        XCTAssertFalse(title.allowsVibrancy, "Overlay labels must not enter the glass's isolated vibrancy group")
        XCTAssertTrue(title.textColor?.isEqual(NSColor.labelColor) == true)
        XCTAssertNil(surface.glass.contentView)
        XCTAssertTrue(title.isDescendant(of: surface.contentHost))
        XCTAssertFalse(title.isDescendant(of: surface.glass), "Blended ink must share the visible backdrop")
        let point = title.convert(NSPoint(x: title.bounds.midX, y: title.bounds.midY), to: surface)
        let hit = try XCTUnwrap(surface.hitTest(surface.convert(point, to: surface.superview)))
        XCTAssertTrue(hit === title || hit.isDescendant(of: title), "The overlay's content receives clicks directly")
        let empty = surface.hitTest(NSPoint(x: 600, y: 20))
        XCTAssertTrue(empty === content || empty === surface.contentHost || empty == nil || empty === surface.glass
                      || empty?.isDescendant(of: surface) == true)
    }

    /// Direct editor input verifies the production responder chain and change delivery.
    /// Physical keyboard ownership across applications still requires a live check.
    func testProductionSearchReceivesClicksAndEditsAcrossExpansionAndCollapse() throws {
        _ = NSApplication.shared
        for mode in [LauncherAppearanceMode.light, .dark] {
            let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
            var appearance = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            appearance.mode = mode
            controller.applyAppearance(appearance)
            controller.showForAutomatedTests()
            defer { controller.dismiss(notify: false) }
            let window = controller.visibilityIsolationWindow
            let root = try XCTUnwrap(window.contentView)
            let surface = try XCTUnwrap(root.subviews.first as? LauncherLiquidGlassSurfaceView)
            let field = try XCTUnwrap(allDescendants(of: root).compactMap { $0 as? LauncherNativeSearchField }.first)
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            let glass = surface.glass
            let contentHost = surface.contentHost
            var queries: [String] = []
            controller.onQueryChanged = { queries.append($0) }

            func assertSearchReceivesClick(_ state: String) throws {
                root.layoutSubtreeIfNeeded()
                XCTAssertTrue(window.isKeyWindow, state)
                XCTAssertTrue(window.firstResponder === editor, state)
                XCTAssertTrue(field.currentEditor() === editor, state)
                XCTAssertTrue(surface.glass === glass, state)
                XCTAssertNil(glass.contentView, state)
                XCTAssertTrue(surface.contentHost === contentHost, state)
                XCTAssertTrue(contentHost.superview === surface, state)
                XCTAssertTrue(field.isDescendant(of: contentHost), state)
                XCTAssertFalse(field.isDescendant(of: glass), state)
                XCTAssertFalse(field.visibleRect.isEmpty, state)
                let point = field.convert(
                    NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: root.superview)
                let hit = try XCTUnwrap(root.hitTest(point), state)
                XCTAssertTrue(hit === field || hit.isDescendant(of: field)
                              || hit === editor || hit.isDescendant(of: editor), state)
            }

            try assertSearchReceivesClick("\(mode), compact")
            XCTAssertEqual(window.frame.height, barHeight, accuracy: 0.5)
            editor.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(controller.query, "a")
            XCTAssertEqual(queries, ["a"])

            controller.apply(LauncherPreviewFixture.standard.results)
            try assertSearchReceivesClick("\(mode), expanded")
            XCTAssertGreaterThan(window.frame.height, barHeight)
            editor.insertText("b", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(controller.query, "ab")
            XCTAssertEqual(queries, ["a", "ab"])

            editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
            editor.deleteBackward(nil)
            controller.apply([])
            try assertSearchReceivesClick("\(mode), collapsed")
            XCTAssertEqual(window.frame.height, barHeight, accuracy: 0.5)
            XCTAssertEqual(controller.query, "")
            editor.insertText("c", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(controller.query, "c")
            editor.deleteBackward(nil)
            XCTAssertEqual(controller.query, "")
            XCTAssertEqual(queries, ["a", "ab", "", "c", ""])
        }
    }

    func testAppearanceChangesKeepBlendedContentAboveGlassWithoutReparentingTheEditor() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        preferences.mode = .dark
        controller.applyAppearance(preferences)
        controller.showForAutomatedTests()
        defer { controller.dismiss(notify: false) }
        let window = controller.visibilityIsolationWindow
        let root = try XCTUnwrap(window.contentView)
        let surface = try XCTUnwrap(root.subviews.first as? LauncherLiquidGlassSurfaceView)
        let glass = surface.glass
        let host = surface.contentHost
        let content = try XCTUnwrap(host.subviews.first)
        let field = try XCTUnwrap(allDescendants(of: host).compactMap { $0 as? LauncherNativeSearchField }.first)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.insertText("find", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        controller.apply(LauncherPreviewFixture.standard.results)

        for mode in [LauncherAppearanceMode.light, .dark, .light, .dark] {
            preferences.mode = mode
            controller.applyAppearance(preferences, force: true)
            root.layoutSubtreeIfNeeded()
            surface.assertSpotlightGlass(dark: mode == .dark)
            XCTAssertTrue(surface.glass === glass)
            XCTAssertTrue(surface.contentHost === host)
            XCTAssertTrue(host.superview === surface)
            XCTAssertTrue(host.subviews.first === content)
            XCTAssertTrue(field.isDescendant(of: content))
            XCTAssertFalse(field.isDescendant(of: glass), "The field's blend must reach the glass backdrop")
            XCTAssertTrue(window.isKeyWindow)
            XCTAssertTrue(window.firstResponder === editor)
            XCTAssertTrue(field.currentEditor() === editor)
            XCTAssertEqual(controller.query, "find")
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 2))
            XCTAssertFalse(field.visibleRect.isEmpty)
        }
    }

    func testPreviewBuildsTheSameGlassAsTheLiveLauncher() throws {
        _ = NSApplication.shared
        let fixture = LauncherPreviewFixture.standard
        for mode in [LauncherAppearanceMode.light, .dark] {
            var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
            preferences.mode = mode
            let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
            controller.applyAppearance(preferences)
            controller.setMode(.main, initialQuery: fixture.query)
            controller.apply(fixture.results, categoryChips: LauncherCategoryChips(
                categories: LauncherResultCategory.categories(in: fixture.results), active: nil))
            let root = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
            root.layoutSubtreeIfNeeded()
            let live = try XCTUnwrap(root.subviews.first as? LauncherLiquidGlassSurfaceView)

            let theme = LauncherThemeController().descriptor(for: preferences)
            let preview = LauncherPreviewContentView(
                descriptor: theme,
                fixture: fixture,
                iconProvider: LauncherPreviewIconProvider(iconCache: IconCache(
                    systemSettingsIconStore: SystemSettingsNativeIconStore { _, _ in
                        .init(iconsByKey: [:], extensionIndexSucceeded: false)
                    }, startsNativeIconResolution: false, applicationIconOperation: { _, _ in nil })),
                interactive: false
            )
            preview.prepareForCapture()
            let previewSurface = try XCTUnwrap(preview.subviews.first as? LauncherLiquidGlassSurfaceView)

            XCTAssertEqual(previewSurface.bounds.size, live.bounds.size, "\(mode)")
            XCTAssertGreaterThan(live.bounds.height, barHeight)
            XCTAssertTrue(live.isExpanded)
            XCTAssertEqual(previewSurface.isExpanded, live.isExpanded)
            XCTAssertFalse(live.glass.isHidden)
            XCTAssertFalse(previewSurface.glass.isHidden)
            XCTAssertEqual(previewSurface.glass.frame, live.glass.frame)
            XCTAssertEqual(previewSurface.glass.cornerRadius, expandedRadius)
            XCTAssertEqual(live.glass.cornerRadius, expandedRadius)
            XCTAssertEqual(previewSurface.contentHost.layer?.cornerRadius, expandedRadius)
            XCTAssertEqual(previewSurface.contentHost.layer?.cornerCurve, live.contentHost.layer?.cornerCurve)
            XCTAssertEqual(controller.windowCornerMaskRadius, expandedRadius, "\(mode)")
            assertTint(previewSurface, dark: mode == .dark)
            assertTint(live, dark: mode == .dark)
        }
    }

    func testWindowMaskAndContentUseRoundCompactAndContinuousExpandedCorners() throws {
        _ = NSApplication.shared
        let controller = LauncherPanelController(expansionAnimationDuration: { 0 })
        controller.applyAppearance(.defaults(design: .liquidGlass))
        for expanded in [false, true, false, true] {
            controller.setMode(.main, initialQuery: expanded ? "fixture" : "")
            controller.apply(expanded ? LauncherPreviewFixture.standard.results : [])
            let window = controller.visibilityIsolationWindow
            let root = try XCTUnwrap(window.contentView)
            let surface = try XCTUnwrap(root.subviews.first as? LauncherLiquidGlassSurfaceView)
            let radius = expanded ? expandedRadius : LauncherLiquidGlassMetrics.cornerRadius
            XCTAssertEqual(controller.windowCornerMaskRadius, radius)
            XCTAssertEqual(surface.glass.cornerRadius, radius)
            XCTAssertEqual(surface.contentHost.layer?.cornerCurve, expanded ? .continuous : .circular)
            let mask = try XCTUnwrap(window.value(forKey: "_cornerMask") as? NSImage)
            let expected = LauncherWindowCornerMask.image(
                radius: radius, continuous: expanded, height: window.frame.height,
                scale: window.backingScaleFactor)
            XCTAssertEqual(mask.size, expected.size)
            XCTAssertEqual(mask.capInsets.top, expected.capInsets.top)
            XCTAssertEqual(mask.capInsets.left, expected.capInsets.left)
            XCTAssertEqual(mask.capInsets.bottom, expected.capInsets.bottom)
            XCTAssertEqual(mask.capInsets.right, expected.capInsets.right)
            if expanded {
                let actualBitmap = try XCTUnwrap(mask.representations.first as? NSBitmapImageRep)
                let expectedBitmap = try XCTUnwrap(expected.representations.first as? NSBitmapImageRep)
                XCTAssertEqual(actualBitmap.representation(using: .png, properties: [:]),
                               expectedBitmap.representation(using: .png, properties: [:]))
            } else {
                XCTAssertFalse(mask.representations.contains { $0 is NSBitmapImageRep },
                               "Compact round ends retain a scale-independent circular mask")
            }
        }
    }

    func testNativeMaterialPathKeepsItsExtentAsTheVisibleContourResizes() throws {
        for height: CGFloat in [30, 52, barHeight, barHeight + 0.5, 120, 472, 640, 664, 800] {
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let path = try XCTUnwrap(LauncherLiquidGlassSurfaceView.nativeMaterialPath(in: rect))
            XCTAssertEqual(path.boundingBox.width, width, accuracy: 0.001)
            XCTAssertEqual(min(path.boundingBox.width, path.boundingBox.height),
                           LauncherLiquidGlassMetrics.fixedMaterialExtent, accuracy: 0.001,
                           "Material sizing stays fixed even above the ten-row viewport")
            XCTAssertEqual(path.boundingBox.maxY, rect.maxY, accuracy: 0.001,
                           "The real top edge stays fixed at \(height) pt")
            XCTAssertTrue(path.contains(CGPoint(x: rect.midX, y: rect.midY)))
            XCTAssertFalse(path.contains(CGPoint(x: rect.midX, y: rect.minY - 1)))
        }
        XCTAssertNil(LauncherLiquidGlassSurfaceView.nativeMaterialPath(in: .zero))
        XCTAssertNil(LauncherLiquidGlassSurfaceView.nativeMaterialPath(
            in: CGRect(x: 0, y: 0, width: width, height: CGFloat.infinity)))
    }

    func testNativeMaterialAnchorPaintsOnlyTheRealCircularOrContinuousContour() throws {
        for height: CGFloat in [30, barHeight, barHeight + 0.5, 120, 472] {
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let path = try XCTUnwrap(LauncherLiquidGlassSurfaceView.nativeMaterialPath(in: rect))
            let radius = LauncherLiquidGlassMetrics.surfaceCornerRadius(forHeight: height)
            let style: RoundedCornerStyle = height > barHeight ? .continuous : .circular
            let contour = RoundedRectangle(cornerRadius: radius, style: style).path(in: rect).cgPath
            for scale: CGFloat in [1, 2] {
                let rasterBounds = path.boundingBox.insetBy(dx: -1, dy: -1)
                let anchored = try rasterized(path, in: rasterBounds, scale: scale)
                let visible = try rasterized(contour, in: rasterBounds, scale: scale)
                XCTAssertEqual(anchored, visible,
                               "The zero-area anchor must add no painted pixels at \(height) pt, \(scale)×")
                XCTAssertTrue(anchored.contains { $0 != 0 }, "The visible contour must still fill")
            }
        }
    }

    func testDarkNativeMaterialPathPreservesTheRealFrameAndClearsForLight() throws {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return }
        let selector = NSSelectorFromString("_path")
        guard let getter = class_getInstanceMethod(NSGlassEffectView.self, selector),
              let getterTypes = method_getTypeEncoding(getter),
              String(cString: getterTypes) == "r^{CGPath=}16@0:8",
              let setter = class_getInstanceMethod(NSGlassEffectView.self, NSSelectorFromString("_setPath:")),
              let setterTypes = method_getTypeEncoding(setter),
              String(cString: setterTypes) == "v24@0:8r^{CGPath=}16" else {
            throw XCTSkip("This AppKit does not expose the measured native path signature")
        }
        typealias GetNativePath = @convention(c) (AnyObject, Selector) -> CGPath?
        let getNativePath = unsafeBitCast(method_getImplementation(getter), to: GetNativePath.self)
        let surface = surface(height: barHeight)
        let glass = surface.glass
        let content = surface.contentHost
        for dark in [true, false, true, false] {
            surface.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for height: CGFloat in [barHeight, 120, 472, barHeight] {
                surface.frame.size.height = height
                surface.layoutSubtreeIfNeeded()
                XCTAssertTrue(surface.glass === glass)
                XCTAssertNil(surface.glass.contentView)
                XCTAssertTrue(surface.contentHost === content)
                XCTAssertTrue(content.superview === surface)
                surface.assertSpotlightGlass(dark: dark)
                let path = getNativePath(surface.glass, selector)
                if dark {
                    XCTAssertEqual(try XCTUnwrap(path).boundingBox.height,
                                   LauncherLiquidGlassMetrics.fixedMaterialExtent, accuracy: 0.001)
                } else {
                    XCTAssertNil(path, "Light must restore AppKit's native contour")
                }
            }
        }
    }

    private func rasterized(_ path: CGPath, in bounds: CGRect, scale: CGFloat) throws -> [UInt8] {
        let pixelsWide = Int(ceil(bounds.width * scale))
        let pixelsHigh = Int(ceil(bounds.height * scale))
        var pixels = [UInt8](repeating: 0, count: pixelsWide * pixelsHigh * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(
                data: bytes.baseAddress, width: pixelsWide, height: pixelsHigh,
                bitsPerComponent: 8, bytesPerRow: pixelsWide * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: -bounds.minX * scale, y: -bounds.minY * scale)
            context.scaleBy(x: scale, y: scale)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.addPath(path)
            context.fillPath()
        }
        return pixels
    }

    private func assertTint(_ surface: LauncherLiquidGlassSurfaceView, dark: Bool, file: StaticString = #filePath, line: UInt = #line) {
        if dark {
            XCTAssertNil(surface.glass.tintColor, "Dark retains the native regular material", file: file, line: line)
        } else {
            let tint = surface.glass.tintColor?.usingColorSpace(.genericGray)
            XCTAssertEqual(tint?.whiteComponent ?? -1, 1, accuracy: 0.001, file: file, line: line)
            XCTAssertEqual(tint?.alphaComponent ?? -1, 0.12, accuracy: 0.001, file: file, line: line)
        }
    }

    private func allDescendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allDescendants(of: $0) }
    }
}
