import AppKit
import QuartzCore

/// A window-shape image whose fixed caps contain the whole rounded corner. Continuous
/// corners reach beyond their nominal radius, so a `2r + 1` square cannot supply them.
@MainActor
enum LauncherWindowCornerMask {
    struct Key: Hashable {
        let radius: CGFloat
        let continuous: Bool
        let height: CGFloat
        let scale: CGFloat

        var size: NSSize {
            guard continuous else {
                let cap = ceil(radius * scale) / scale
                return NSSize(width: cap * 2 + 1, height: cap * 2 + 1)
            }
            let width = (ceil(radius * 2 * scale) * 2 + 1) / scale
            return NSSize(width: width, height: height)
        }

        var capInsets: NSEdgeInsets {
            guard continuous else {
                // Fractional device-pixel slices blend two rows at the cap joins.
                // Keep the circular path's radius, but slice beyond its tangent.
                let cap = ceil(radius * scale) / scale
                return NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
            }
            let horizontal = (size.width - 1 / scale) / 2
            // An even pixel height needs unequal caps by one pixel. Keep both slice
            // boundaries on physical pixels instead of interpolating a half-pixel join.
            let top = floor((size.height * scale - 1) / 2) / scale
            let bottom = size.height - 1 / scale - top
            return NSEdgeInsets(top: top, left: horizontal, bottom: bottom, right: horizontal)
        }
    }

    /// A tall panel reuses one unconstrained corner image. Short panels retain their
    /// height because Core Animation adapts continuous corners when their arcs approach.
    /// Heights follow the backing pixel grid, as the window's rasterized boundary does.
    static func key(radius: CGFloat, continuous: Bool, height: CGFloat, scale: CGFloat) -> Key {
        let scale = scale.isFinite && scale > 0 ? scale : 2
        let radius = radius.isFinite ? max(0, radius) : 0
        let side = (ceil(radius * 2 * scale) * 2 + 1) / scale
        let height = height.isFinite ? max(1 / scale, (height * scale).rounded() / scale) : side
        return Key(radius: radius, continuous: continuous,
                   height: continuous ? min(height, side) : radius * 2 + 1, scale: scale)
    }

    static func image(radius: CGFloat, continuous: Bool, height: CGFloat, scale: CGFloat) -> NSImage {
        let key = key(radius: radius, continuous: continuous, height: height, scale: scale)
        let image: NSImage
        if key.continuous, let representation = continuousRepresentation(for: key) {
            image = NSImage(size: key.size)
            image.addRepresentation(representation)
        } else {
            // Keep Minimal's circular, resolution-independent mask unchanged.
            image = NSImage(size: key.size, flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: key.radius, yRadius: key.radius).fill()
                return true
            }
        }
        image.capInsets = key.capInsets
        image.resizingMode = .stretch
        return image
    }

    private static func continuousRepresentation(for key: Key) -> NSBitmapImageRep? {
        let width = Int((key.size.width * key.scale).rounded())
        let height = Int((key.size.height * key.scale).rounded())
        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32
        ), let data = representation.bitmapData,
              let context = CGContext(
                data: data, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: representation.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        representation.size = key.size
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: key.scale, y: -key.scale)
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: key.size)
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.cornerRadius = key.radius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.render(in: context)
        return representation
    }
}
