import AppKit
import XCTest
@testable import BroccoliApp

/// Detached views and synthetic images only. These tests never attach a window, acquire
/// focus, read the desktop image, capture the display, or change wallpaper preferences.
@MainActor
final class LauncherPreviewSceneTests: XCTestCase {
    func testSceneUsesSeventySixPercentWidthWithACompactLauncherCap() {
        let native = NSSize(width: 640, height: 240)
        for width: CGFloat in [320, 400, 604, 800, 1_000] {
            let scene = LauncherInlinePreviewGeometry.sceneSize(availableWidth: width)
            let frame = LauncherInlinePreviewGeometry.launcherFrame(
                native, in: NSRect(origin: .zero, size: scene))
            let expectedWidth = min(width * 0.76, 460)
            let expectedHeight = native.height * expectedWidth / native.width
            XCTAssertEqual(frame.width, expectedWidth, accuracy: 0.001)
            XCTAssertEqual(frame.height, expectedHeight, accuracy: 0.001)
            XCTAssertEqual(frame.midX, width / 2, accuracy: 0.001)
            XCTAssertEqual(frame.midY, scene.height / 2, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(frame.minY, LauncherInlinePreviewGeometry.wallpaperMargin)
            XCTAssertEqual(scene.width, width)
            XCTAssertEqual(scene.height, 250)
        }
    }

    func testPreparedStillIsAvailableImmediatelyWithoutAttachingAWindow() async throws {
        let cgImage = try XCTUnwrap(stripedImage().cgImage(forProposedRect: nil, context: nil, hints: nil))
        let thumbnail = LauncherPreviewWallpaperLoader.Thumbnail(
            image: cgImage, sourceSize: CGSize(width: 200, height: 100))
        let provider = LauncherPreviewWallpaperProvider(load: { thumbnail })
        _ = await provider.thumbnail()
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: true, increasesContrast: false, resolvedAppearance: .light)
        })
        let scene = LauncherPreviewSceneView(
            configuration: renderer.interactiveConfiguration(for: .defaults(design: .liquidGlass)),
            interactive: true, wallpaperProvider: provider)
        XCTAssertNil(scene.window)
        XCTAssertEqual(scene.wallpaper.image?.size, thumbnail.sourceSize)
        XCTAssertNotNil(scene.wallpaper.image)
    }

    func testWallpaperStaysBelowTheRealLauncherAndDoesNotTakeInput() {
        let scene = makeScene(design: .liquidGlass)
        layout(scene, width: 604)
        XCTAssertEqual(scene.subviews.count, 2)
        XCTAssertTrue(scene.subviews[0] === scene.wallpaper)
        XCTAssertTrue(scene.subviews[1] === scene.launcher)
        XCTAssertTrue(scene.launcher.content is LauncherPreviewContentView)
        XCTAssertEqual(scene.wallpaper.frame, scene.bounds)
        XCTAssertTrue(scene.layer?.masksToBounds == true)
        XCTAssertEqual(scene.layer?.cornerRadius, LauncherInlinePreviewGeometry.backdropCornerRadius)
        XCTAssertNil(scene.window)
        XCTAssertNil(scene.wallpaper.hitTest(NSPoint(x: 20, y: 20)))
        XCTAssertFalse(scene.wallpaper.acceptsFirstResponder)
        XCTAssertFalse(scene.wallpaper.isAccessibilityElement())
    }

    func testSwitchingDesignsAndFilteringKeepTheWallpaperCanvasFixed() async throws {
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: false, increasesContrast: false)
        })
        var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
        let scene = LauncherPreviewSceneView(
            configuration: renderer.interactiveConfiguration(for: preferences), interactive: true)
        let image = stripedImage()
        scene.wallpaper.image = image
        layout(scene, width: 604)
        let canvas = scene.frame
        let wallpaperFrame = scene.wallpaper.frame
        var launcherHeights: Set<CGFloat> = []

        for design in [LauncherDesign.minimal, .liquidGlass, .minimal, .liquidGlass] {
            preferences.design = design
            scene.launcher.update(configuration: renderer.interactiveConfiguration(for: preferences),
                                  interactive: true, fillsWidth: true)
            let content = try XCTUnwrap(scene.launcher.content)
            for query in ["screen", "sharing", "no fixture match", "", "screen"] {
                let previousNativeSize = scene.launcher.hostedNativeSize
                content.setInteractiveQuery(query)
                scene.layoutSubtreeIfNeeded()
                await withCheckedContinuation { continuation in
                    DispatchQueue.main.async { continuation.resume() }
                }
                // The native-size callback must request layout even though SwiftUI's
                // fixed canvas no longer receives a height-state change.
                if previousNativeSize != scene.launcher.hostedNativeSize {
                    XCTAssertTrue(scene.needsLayout)
                }
                scene.layoutSubtreeIfNeeded()
                scene.launcher.layoutSubtreeIfNeeded()
                XCTAssertEqual(scene.frame, canvas)
                XCTAssertEqual(scene.wallpaper.frame, wallpaperFrame)
                XCTAssertTrue(scene.wallpaper.image === image)
                XCTAssertEqual(scene.launcher.frame.maxY, scene.bounds.maxY - 24, accuracy: 0.01)
                XCTAssertGreaterThanOrEqual(scene.launcher.frame.minY, 24)
                launcherHeights.insert(scene.launcher.frame.height)
            }
        }
        XCTAssertGreaterThan(launcherHeights.count, 2, "Only the launcher should resize inside the canvas")
    }

    func testMinimalPreviewSamplesTheWallpaperInsideItsWindow() throws {
        var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
        preferences.mode = .light
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            .init(reducesTransparency: false, increasesContrast: false)
        })
        let scene = LauncherPreviewSceneView(
            configuration: renderer.interactiveConfiguration(for: preferences), interactive: true)
        let preview = try XCTUnwrap(scene.launcher.content?.subviews.first as? LauncherMinimalMaterialSurfaceView)
        let previewMaterial = try XCTUnwrap(preview.materialClip.subviews.first as? NSVisualEffectView)
        XCTAssertEqual(previewMaterial.blendingMode, .withinWindow)
        let live = LauncherMinimalMaterialSurfaceView(isDark: false)
        let liveMaterial = try XCTUnwrap(live.materialClip.subviews.first as? NSVisualEffectView)
        XCTAssertEqual(liveMaterial.blendingMode, .behindWindow)
        XCTAssertEqual(previewMaterial.material, liveMaterial.material)
    }

    func testCompactFilteredAndExpandedLaunchersFitTheSceneInBothDesigns() throws {
        for design in LauncherDesign.allCases {
            let scene = makeScene(design: design)
            let content = try XCTUnwrap(scene.launcher.content)
            let field = content.previewSearchField
            let initialStageSize = content.frame.size
            for width: CGFloat in [320, 604, 800] {
                var expandedFieldRect: NSRect?
                for query in ["screen", "sharing", "no fixture match", "", "screen"] {
                    content.setInteractiveQuery(query)
                    content.prepareForCapture()
                    layout(scene, width: width)
                    let native = scene.launcher.hostedNativeSize
                    let occupied = try XCTUnwrap(scene.launcher.hostedSurfaceFrame)
                    let occupiedInScene = scene.launcher.convert(occupied, to: scene)
                    let launcherFrame = scene.launcher.frame
                    let expected = LauncherInlinePreviewGeometry.launcherFrame(
                        native, in: scene.bounds, referenceHeight: scene.launcher.referencePanelHeight)
                    XCTAssertEqual(launcherFrame.width, expected.width, accuracy: 0.001, design.title)
                    XCTAssertEqual(occupiedInScene.minX, launcherFrame.minX, accuracy: 0.01, query)
                    XCTAssertEqual(occupiedInScene.maxX, launcherFrame.maxX, accuracy: 0.01, query)
                    XCTAssertEqual(occupiedInScene.maxY, scene.bounds.maxY - 24, accuracy: 0.01, query)
                    XCTAssertGreaterThanOrEqual(occupiedInScene.minY, LauncherInlinePreviewGeometry.wallpaperMargin)
                    XCTAssertEqual(occupiedInScene.height, native.height * launcherFrame.width / native.width,
                                   accuracy: 0.01, query)
                    XCTAssertEqual(scene.wallpaper.frame, scene.bounds)
                    XCTAssertTrue(scene.launcher.content === content, "Layout must retain the real content")
                    XCTAssertTrue(content.previewSearchField === field, "Layout must retain the search control")
                    XCTAssertEqual(content.frame.size, initialStageSize, "The renderer keeps its native stage")
                    XCTAssertEqual(content.interactiveQuery, query)
                    let fieldRect = field.convert(field.bounds, to: scene)
                    if query == "screen" {
                        // Native control alignment may snap differently at each height.
                        // Returning to the same geometry must restore the exact query rect.
                        if let expandedFieldRect {
                            XCTAssertEqual(fieldRect.minX, expandedFieldRect.minX, accuracy: 0.01)
                            XCTAssertEqual(fieldRect.minY, expandedFieldRect.minY, accuracy: 0.01)
                            XCTAssertEqual(fieldRect.size, expandedFieldRect.size)
                        } else {
                            expandedFieldRect = fieldRect
                        }
                    }
                    if query == "no fixture match" || (query.isEmpty && design == .liquidGlass) {
                        XCTAssertTrue(content.displayedResultIDs.isEmpty)
                        XCTAssertLessThan(native.height, initialStageSize.height,
                                          "A compact preview must not reserve all fixture rows")
                    } else if query == "sharing" {
                        XCTAssertEqual(content.displayedResultIDs.count, 1)
                        XCTAssertLessThan(native.height, initialStageSize.height)
                    } else {
                        XCTAssertEqual(content.displayedResultIDs.count, 3)
                    }
                }
            }
        }
    }

    func testWallpaperOptionsAndSceneResizingPreserveTheEditedNativeContent() throws {
        for design in LauncherDesign.allCases {
            let scene = makeScene(design: design)
            let content = try XCTUnwrap(scene.launcher.content)
            let field = content.previewSearchField
            content.setInteractiveQuery("sharing")
            let selected = content.selectedResultID
            let image = stripedImage()
            for width: CGFloat in [604, 320, 800] {
                for clipping in [false, true] {
                    scene.wallpaper.image = image
                    scene.wallpaper.apply(options: [
                        .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
                        .allowClipping: clipping,
                        .fillColor: NSColor.yellow,
                    ])
                    layout(scene, width: width)
                    XCTAssertTrue(scene.launcher.content === content)
                    XCTAssertTrue(content.previewSearchField === field)
                    XCTAssertEqual(content.interactiveQuery, "sharing")
                    XCTAssertEqual(content.selectedResultID, selected)
                    XCTAssertTrue(scene.wallpaper.image === image)
                    XCTAssertNil(scene.window)
                }
            }
        }
    }

    func testWallpaperFillsTheRectangleEvenWhenDesktopOptionsRequestFit() throws {
        let wallpaper = LauncherPreviewWallpaperView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        wallpaper.image = stripedImage()
        wallpaper.apply(options: [
            .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            .allowClipping: false,
            .fillColor: NSColor.yellow,
        ])
        let bitmap = try render(wallpaper)
        for x in [1, 50, 98] {
            for y in [1, 50, 98] {
                try assertColor(bitmap, x: x, y: y, equals: .green)
            }
        }
    }

    func testWallpaperClippingUsesTheCenteredCropInsteadOfStretching() throws {
        let wallpaper = LauncherPreviewWallpaperView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        wallpaper.image = stripedImage()
        wallpaper.apply(options: [
            .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            .allowClipping: true,
            .fillColor: NSColor.yellow,
        ])
        let cropped = try render(wallpaper)
        for x in [10, 50, 90] {
            try assertColor(cropped, x: x, y: 50, equals: .green)
        }
        wallpaper.apply(options: [
            .imageScaling: NSNumber(value: NSImageScaling.scaleAxesIndependently.rawValue),
            .allowClipping: true,
            .fillColor: NSColor.yellow,
        ])
        let stillCropped = try render(wallpaper)
        for x in [10, 50, 90] {
            try assertColor(stillCropped, x: x, y: 10, equals: .green)
        }
    }

    func testSmallWallpapersFillTheRectangleAndMissingImagesUseTheDesktopFill() throws {
        let wallpaper = LauncherPreviewWallpaperView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        wallpaper.image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { bounds in
            NSColor.magenta.setFill()
            bounds.fill()
            return true
        }
        for scaling in [NSImageScaling.scaleNone, .scaleProportionallyDown] {
            wallpaper.apply(options: [
                .imageScaling: NSNumber(value: scaling.rawValue),
                .allowClipping: false,
                .fillColor: NSColor.yellow,
            ])
            let bitmap = try render(wallpaper)
            try assertColor(bitmap, x: 50, y: 50, equals: .magenta)
            try assertColor(bitmap, x: 1, y: 1, equals: .magenta)
            try assertColor(bitmap, x: 98, y: 98, equals: .magenta)
        }
        wallpaper.image = nil
        let empty = try render(wallpaper)
        try assertColor(empty, x: 50, y: 50, equals: .yellow)
    }

    private func makeScene(design: LauncherDesign) -> LauncherPreviewSceneView {
        let renderer = LauncherPreviewRenderer(environmentProvider: {
            LauncherPreviewEnvironment(reducesTransparency: true, increasesContrast: false,
                                       resolvedAppearance: .light)
        })
        return LauncherPreviewSceneView(
            configuration: renderer.interactiveConfiguration(for: .defaults(design: design)),
            interactive: true)
    }

    private func layout(_ scene: LauncherPreviewSceneView, width: CGFloat) {
        // Frame notifications update occupied native height synchronously. A second detached
        // pass settles both the scene and the host without entering a window run loop.
        for _ in 0..<2 {
            scene.frame = NSRect(origin: .zero, size: LauncherInlinePreviewGeometry.sceneSize(availableWidth: width))
            scene.needsLayout = true
            scene.layoutSubtreeIfNeeded()
            scene.launcher.needsLayout = true
            scene.launcher.layoutSubtreeIfNeeded()
            scene.launcher.content?.prepareForCapture()
        }
    }

    private func stripedImage() -> NSImage {
        NSImage(size: NSSize(width: 200, height: 100), flipped: false) { _ in
            NSColor.red.setFill()
            NSRect(x: 0, y: 0, width: 50, height: 100).fill()
            NSColor.green.setFill()
            NSRect(x: 50, y: 0, width: 100, height: 100).fill()
            NSColor.blue.setFill()
            NSRect(x: 150, y: 0, width: 50, height: 100).fill()
            return true
        }
    }

    private func render(_ wallpaper: LauncherPreviewWallpaperView) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 100, pixelsHigh: 100,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(wallpaper.bounds)
        wallpaper.draw(wallpaper.bounds)
        return bitmap
    }

    private func assertColor(
        _ bitmap: NSBitmapImageRep, x: Int, y: Int, equals expected: NSColor,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let actual = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), file: file, line: line)
        let expected = try XCTUnwrap(expected.usingColorSpace(.deviceRGB), file: file, line: line)
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(actual.alphaComponent, 1, accuracy: 0.02, file: file, line: line)
    }
}
