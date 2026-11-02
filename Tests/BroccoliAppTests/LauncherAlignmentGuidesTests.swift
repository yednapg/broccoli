import AppKit
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherAlignmentGuidesTests: XCTestCase {
    private let visible = NSRect(x: -16_000, y: -16_000, width: 1_440, height: 870)

    func testGuideGeometryUsesAFixedCenteredTargetOnOffsetDisplays() {
        let referenceSize = NSSize(width: 550, height: 55)
        let geometry = LauncherAlignmentGuideGeometry(referenceSize: referenceSize, visibleFrame: visible)
        XCTAssertEqual(geometry.leadingX, 443)
        XCTAssertEqual(geometry.trailingX, 997)
        XCTAssertEqual(geometry.topY, 715.4, accuracy: 0.001)
        let translated = LauncherAlignmentGuideGeometry(
            referenceSize: referenceSize, visibleFrame: visible.offsetBy(dx: 20_000, dy: 800))
        XCTAssertEqual(translated, geometry, "Each display uses the same local target, independent of its origin.")
        let external = LauncherAlignmentGuideGeometry(referenceSize: referenceSize,
            visibleFrame: NSRect(x: 1_440, y: -900, width: 1_680, height: 1_020))
        XCTAssertEqual((external.leadingX + external.trailingX) / 2, 840)
        XCTAssertEqual(external.topY, 838.4, accuracy: 0.001)
    }

    func testRepeatedDragUpdatesKeepTheSameFixedPathWithoutMotion() {
        let grid = LauncherAlignmentGridView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        let referenceSize = NSSize(width: 400, height: 55)
        XCTAssertTrue(grid.configure(referenceSize: referenceSize, visibleFrame: grid.bounds, increasesContrast: false))
        let initialPath = grid.guideLayer.path
        let initialGeometry = grid.guideGeometry
        for _ in 0..<120 {
            XCTAssertFalse(grid.configure(referenceSize: referenceSize, visibleFrame: grid.bounds, increasesContrast: false))
            XCTAssertTrue(grid.guideLayer.path === initialPath)
            XCTAssertEqual(grid.guideGeometry, initialGeometry)
        }
        XCTAssertNil(grid.guideLayer.animationKeys())
        XCTAssertNil(grid.hitTest(.zero))
    }

    func testOverlayCannotInterceptClicksOrKeyboardAndIsReleasedWhenHidden() throws {
        try requireWindowTestingWindow()
        _ = NSApplication.shared
        let guides = LauncherAlignmentGuides()
        XCTAssertNil(guides.panel, "No overlay or backing store exists outside a drag.")
        let keyWindow = NSApp.keyWindow
        guides.update(referenceSize: NSSize(width: 550, height: 55), visibleFrame: visible,
                      level: .statusBar, appearance: NSAppearance(named: .darkAqua))
        defer { guides.hide() }
        let panel = try XCTUnwrap(guides.panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.hasShadow)
        XCTAssertEqual(panel.level.rawValue, NSWindow.Level.statusBar.rawValue - 1)
        XCTAssertEqual(panel.contentView?.bounds.size, visible.size)
        XCTAssertFalse(try XCTUnwrap(panel.contentView).needsDisplay,
                       "Guide pixels must be drawn before native drag tracking begins.")
        XCTAssertNil(panel.contentView?.hitTest(.zero))
        XCTAssertTrue(NSApp.keyWindow === keyWindow)
        guides.hide()
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(guides.panel)
    }

    func testScreenChangesReuseTheOverlayAndInvalidScreenClearsIt() throws {
        try requireWindowTestingWindow()
        _ = NSApplication.shared
        let guides = LauncherAlignmentGuides()
        defer { guides.hide() }
        guides.update(referenceSize: NSSize(width: 550, height: 55), visibleFrame: visible,
                      level: .statusBar, appearance: NSAppearance(named: .aqua))
        let original = try XCTUnwrap(guides.panel)
        let next = visible.offsetBy(dx: -1_680, dy: 200)
        guides.update(referenceSize: NSSize(width: 550, height: 55), visibleFrame: next,
                      level: .statusBar, appearance: NSAppearance(named: .darkAqua))
        XCTAssertTrue(guides.panel === original)
        XCTAssertEqual(original.frame, next)
        XCTAssertEqual(original.appearance?.name, .darkAqua)
        guides.update(referenceSize: NSSize(width: 550, height: 55), visibleFrame: .zero,
                      level: .statusBar, appearance: nil)
        XCTAssertNil(guides.panel)
        XCTAssertFalse(original.isVisible)
    }

    func testFixedReferenceGuidesRenderOffscreenInLightDarkAndHighContrast() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            for contrast in [false, true] {
                let grid = LauncherAlignmentGridView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
                grid.appearance = NSAppearance(named: name)
                grid.configure(referenceSize: NSSize(width: 400, height: 55),
                               visibleFrame: grid.bounds, increasesContrast: contrast)
                let bitmap = try renderOffscreen(grid)
                XCTAssertEqual(bitmap.colorAt(x: 30, y: 30)?.alphaComponent, 0)
                XCTAssertEqual(bitmap.colorAt(x: 400, y: 250)?.alphaComponent, 0,
                               "The reference has no fixed center or quarter-screen crosshair.")
                for x in [198, 602] {
                    let colors = try (20..<100).map { y in
                        try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                    }
                    XCTAssertGreaterThan(colors.map(\.alphaComponent).max() ?? 0, 0)
                    XCTAssertEqual(colors.map(\.alphaComponent).min(), 0,
                                   "The reference uses spaced gray dashes.")
                    for color in colors where color.alphaComponent > 0 {
                        XCTAssertEqual(color.redComponent, color.greenComponent, accuracy: 0.01)
                        XCTAssertEqual(color.greenComponent, color.blueComponent, accuracy: 0.01,
                                       "The guides stay neutral in every appearance.")
                    }
                }
                if let directory = ProcessInfo.processInfo.environment["BROCCOLI_ALIGNMENT_CAPTURES"] {
                    let url = URL(fileURLWithPath: directory, isDirectory: true)
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        .write(to: url.appendingPathComponent("\(name.rawValue)-contrast-\(contrast).png"))
                    let preview = try renderOffscreen(grid,
                        background: NSColor(white: name == .aqua ? 0.94 : 0.1, alpha: 1))
                    try XCTUnwrap(preview.representation(using: .png, properties: [:]))
                        .write(to: url.appendingPathComponent("\(name.rawValue)-contrast-\(contrast)-preview.png"))
                }
            }
        }
    }

    func testGuideUpdateMeasurements() {
        let grid = LauncherAlignmentGridView(frame: NSRect(origin: .zero, size: visible.size))
        let referenceSize = NSSize(width: 550, height: 55)
        grid.configure(referenceSize: referenceSize, visibleFrame: visible, increasesContrast: false)
        var samples: [Double] = []
        for _ in 0..<80 {
            let start = CFAbsoluteTimeGetCurrent()
            for _ in 0..<120 {
                grid.configure(referenceSize: referenceSize, visibleFrame: visible, increasesContrast: false)
            }
            samples.append((CFAbsoluteTimeGetCurrent() - start) * 1_000 / 120)
        }
        samples.sort()
        print(String(format: "ALIGNMENT fixed offscreen shape update: median %.4f ms, p95 %.4f ms",
                     samples[40], samples[75]))
    }

    private func requireWindowTestingWindow() throws {
        guard ProcessInfo.processInfo.environment["BROCCOLI_ALIGNMENT_WINDOW_TESTS"] == "1" else {
            throw XCTSkip("Window-ordering tests require an agreed desktop testing window.")
        }
    }

    private func renderOffscreen(_ grid: LauncherAlignmentGridView,
                                 background: NSColor? = nil) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
            pixelsWide: 800, pixelsHigh: 500, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.current = context
        context.cgContext.clear(grid.bounds)
        if let background {
            background.setFill()
            grid.bounds.fill()
        }
        grid.guideLayer.render(in: context.cgContext)
        return bitmap
    }
}
