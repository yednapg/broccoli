import AppKit
import CoreText

/// Align visible glyphs, rather than the transparent padding in symbol and text boxes.
@MainActor
enum SettingsSearchInkAlignment {
    private static var symbolCenters: [String: CGFloat] = [:]
    private static let textBounds: NSCache<NSString, NSValue> = {
        let cache = NSCache<NSString, NSValue>()
        cache.countLimit = 256
        return cache
    }()

    static func textBaselineOffsets(title: String, subtitle: String) -> (first: CGFloat, last: CGFloat) {
        let first = bounds(title, size: SettingsShellLayout.searchResultTitleFontSize)
        let last = subtitle.isEmpty ? first : bounds(subtitle, size: SettingsShellLayout.searchResultContextFontSize)
        return (first.maxY, last.minY)
    }

    private static func bounds(_ text: String, size: CGFloat) -> CGRect {
        let key = "\(size)|\(text)" as NSString
        if let cached = textBounds.object(forKey: key) { return cached.rectValue }
        let attributed = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size)])
        let bounds = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(attributed), .useGlyphPathBounds)
        textBounds.setObject(NSValue(rect: bounds), forKey: key)
        return bounds
    }

    static func symbolCenter(_ symbol: String, scale: CGFloat) -> CGFloat {
        let scale = max(1, scale)
        let size = SettingsShellLayout.sidebarIconCanvasSize
        let key = "\(symbol)|\(size)|\(scale)"
        if let center = symbolCenters[key] { return center }
        let pixels = Int((size * scale).rounded(.up))
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return size / 2 }
        let image = SettingsSidebarSymbolImage.image(symbol: symbol, isSelected: false, windowIsKey: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.cgContext.scaleBy(x: scale, y: scale)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        var first = pixels, last = -1
        for y in 0..<pixels {
            for x in 0..<pixels where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                first = min(first, y)
                last = max(last, y)
            }
        }
        guard last >= first else { return size / 2 }
        let center = CGFloat(first + last + 1) / (2 * scale)
        symbolCenters[key] = center
        return center
    }
}
