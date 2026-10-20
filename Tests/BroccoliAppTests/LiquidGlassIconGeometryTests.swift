import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LiquidGlassIconGeometryTests: XCTestCase {
    func testVisiblePlatesAndAsymmetricGlyphsShareTheColumnCenter() throws {
        _ = NSApplication.shared
        let cache = IconCache(startsNativeIconResolution: false)
        let actions = ["window.leftHalf", "window.topLeftQuarter", "window.restore", "window.makeLarger", "window.maximizeWidth"]
            .compactMap { ActionRegistry.definition(id: $0)?.searchEntry }
        XCTAssertEqual(actions.count, 5)
        let entries = actions + [
            entry(.clipboard), entry(.calculator),
        ]
        for dark in [false, true] {
            let theme = descriptor(.liquidGlass, dark: dark)
            for entry in entries {
                let image = ResultRowView.displayedIcon(cache.image(for: entry), for: entry, theme: theme)
                let bitmap = try render(image)
                let plate = try bounds(bitmap) { $0.alphaComponent > 0.1 }
                let glyph = try bounds(bitmap) {
                    guard $0.alphaComponent > 0.8 else { return false }
                    return dark ? $0.redComponent > 0.8 : $0.redComponent < 0.2
                }
                let label = "\(entry.id), dark \(dark)"
                XCTAssertEqual(image.size, NSSize(width: 45, height: 45), label)
                XCTAssertEqual(plate.width, 36.5, accuracy: 0.5, label)
                XCTAssertEqual(plate.height, 36.5, accuracy: 0.5, label)
                XCTAssertEqual(plate.midX, 22.5, accuracy: 0.25, label)
                XCTAssertEqual(plate.midY, 22.5, accuracy: 0.25, label)
                XCTAssertEqual(glyph.midX, plate.midX, accuracy: 0.5, label)
                XCTAssertEqual(glyph.midY, plate.midY, accuracy: 0.5, label)
                XCTAssertLessThanOrEqual(glyph.width, plate.width + 0.5, label)
                XCTAssertLessThanOrEqual(glyph.height, LauncherLiquidGlassMetrics.resultSymbolGlyphSize + 0.5, label)
            }
        }
    }

    func testOffCenterSourceInkIsMeasuredInsteadOfUsingItsCanvasCenter() throws {
        _ = NSApplication.shared
        let source = artwork(size: NSSize(width: 40, height: 40), ink: NSRect(x: 3, y: 8, width: 12, height: 6))
        source.isTemplate = true
        let result = entry(.action)
        let image = ResultRowView.displayedIcon(source, for: result, theme: descriptor(.liquidGlass, dark: true))
        let glyph = try bounds(render(image)) { $0.alphaComponent > 0.8 && $0.redComponent > 0.8 }
        XCTAssertEqual(glyph.midX, 22.5, accuracy: 0.5)
        XCTAssertEqual(glyph.midY, 22.5, accuracy: 0.5)
        XCTAssertEqual(glyph.width / glyph.height, 2, accuracy: 0.1)
    }

    func testNativeSettingsAndFileArtworkFitVisibleBodyWithoutStretchingAndReuseMeasurement() throws {
        _ = NSApplication.shared
        let source = artwork(size: NSSize(width: 60, height: 40),
                             ink: NSRect(x: 9, y: 5, width: 30, height: 15), color: .black)
        let theme = descriptor(.liquidGlass, dark: false)
        for kind in [SearchKind.systemSetting, .file] {
            let result = entry(kind)
            let image = ResultRowView.displayedIcon(source, for: result, theme: theme)
            let ink = try bounds(render(image)) { $0.alphaComponent > 0.1 }
            XCTAssertEqual(image.size, NSSize(width: 45, height: 45))
            XCTAssertEqual(ink.width, 36.5, accuracy: 0.5)
            XCTAssertEqual(ink.height, 18.25, accuracy: 0.5)
            XCTAssertEqual(ink.midX, 22.5, accuracy: 0.25)
            XCTAssertEqual(ink.midY, 22.5, accuracy: 0.25)
            XCTAssertTrue(image === ResultRowView.displayedIcon(source, for: result, theme: theme))
        }
        XCTAssertTrue(source === ResultRowView.displayedIcon(source, for: entry(.application), theme: theme))
        XCTAssertTrue(source === ResultRowView.displayedIcon(source, for: entry(.clipboard), theme: theme))
    }

    func testWideStatusSymbolFitsItsCompactCanvas() throws {
        _ = NSApplication.shared
        let source = artwork(size: NSSize(width: 40, height: 40),
                             ink: NSRect(x: 3, y: 8, width: 30, height: 6))
        source.isTemplate = true
        let image = ResultRowView.displayedIcon(source, for: entry(.status),
            theme: descriptor(.liquidGlass, dark: true))
        let glyph = try bounds(render(image)) { $0.alphaComponent > 0.1 }
        XCTAssertEqual(image.size, NSSize(width: 22, height: 22))
        XCTAssertEqual(glyph.width, 22, accuracy: 0.5)
        XCTAssertLessThan(glyph.height, 22)
        XCTAssertEqual(glyph.midX, 11, accuracy: 0.5)
        XCTAssertEqual(glyph.midY, 11, accuracy: 0.5)
    }

    func testMinimalKeepsItsExistingPlateGlyphAndRowGeometryAfterLiquidRendering() throws {
        _ = NSApplication.shared
        let result = try XCTUnwrap(ActionRegistry.definition(id: "window.leftHalf")?.searchEntry)
        let source = IconCache(startsNativeIconResolution: false).image(for: result)
        for dark in [false, true] {
            let theme = descriptor(.minimal, dark: dark)
            let before = try render(ResultRowView.displayedIcon(source, for: result, theme: theme))
            _ = ResultRowView.displayedIcon(source, for: result, theme: descriptor(.liquidGlass, dark: dark))
            let row = ResultRowView()
            row.frame = NSRect(x: 0, y: 0, width: 538, height: theme.rowHeight)
            row.configure(result: RankedResult(entry: result, score: 1), icon: source,
                          confirmation: false, row: 0, selected: false, theme: theme)
            row.layoutSubtreeIfNeeded()
            let view = try XCTUnwrap(row.subviews.compactMap { $0 as? NSImageView }.first)
            let after = try render(XCTUnwrap(view.image))
            XCTAssertEqual(before.tiffRepresentation, after.tiffRepresentation)
            XCTAssertEqual(view.frame.size, NSSize(width: 44, height: 44))
            XCTAssertEqual(view.frame.midY, 25, accuracy: 0.5)
            let plate = try bounds(after) { $0.alphaComponent > 0.1 }
            XCTAssertEqual(plate.width, 34, accuracy: 0.5)
            XCTAssertEqual(plate.height, 34, accuracy: 0.5)
            XCTAssertEqual(LauncherMinimalMetrics.resultSymbolGlyphSize, 18)
            XCTAssertEqual(theme.rowHeight, 50)
        }
    }

    private func descriptor(_ design: LauncherDesign, dark: Bool) -> LauncherThemeDescriptor {
        var preferences = LauncherAppearancePreferences.defaults(design: design)
        preferences.mode = dark ? .dark : .light
        return LauncherThemeController().descriptor(for: preferences,
            reducedTransparency: false, increasedContrast: false)
    }

    private func entry(_ kind: SearchKind) -> SearchEntry {
        SearchEntry(id: "geometry:\(kind.rawValue)", kind: kind, title: kind.rawValue, target: .none)
    }

    private func artwork(size: NSSize, ink: NSRect, color: NSColor = .white) -> NSImage {
        NSImage(size: size, flipped: false) { _ in
            color.setFill()
            ink.fill()
            return true
        }
    }

    private func render(_ image: NSImage) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
            pixelsWide: Int(image.size.width * 4), pixelsHigh: Int(image.size.height * 4),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        image.draw(in: NSRect(origin: .zero, size: image.size), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    private func bounds(_ bitmap: NSBitmapImageRep, matching: (NSColor) -> Bool) throws -> NSRect {
        var minX = bitmap.pixelsWide, minY = bitmap.pixelsHigh, maxX = -1, maxY = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), matching(color) else { continue }
                minX = min(minX, x); minY = min(minY, y)
                maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        XCTAssertGreaterThanOrEqual(maxX, minX, "Expected visible ink")
        guard maxX >= minX, maxY >= minY else { throw CocoaError(.coderReadCorrupt) }
        let scale = bitmap.size.width / CGFloat(bitmap.pixelsWide)
        return NSRect(x: CGFloat(minX) * scale, y: CGFloat(minY) * scale,
                      width: CGFloat(maxX - minX + 1) * scale, height: CGFloat(maxY - minY + 1) * scale)
    }
}
