import AppKit
import QuartzCore
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherWindowCornerMaskTests: XCTestCase {
    func testStretchedContinuousMaskMatchesFullSizeLayerAtEveryCornerAndJoin() throws {
        // The short heights matter: their corners must keep the same compression as a
        // full-width native glass, rather than the compression of a small square sample.
        for scale: CGFloat in [1, 2] {
            for (height, radius): (CGFloat, CGFloat) in [
                (57.2, 27.5), (57.7, 27.5), (58, 27.5), (80, 27.5),
                (120, 27.5), (472, 27.5),
            ] {
                let mask = LauncherWindowCornerMask.image(
                    radius: radius, continuous: true, height: height, scale: scale)
                let source = try XCTUnwrap(mask.representations.compactMap { $0 as? NSBitmapImageRep }.first)
                // The shape raster follows the backing pixel boundary. Fractional
                // spring frames compare at that normalized height, not a subpixel edge.
                let normalizedHeight = (height * scale).rounded() / scale
                let reference = try referenceLayer(size: NSSize(width: 640, height: normalizedHeight),
                                                   radius: radius, scale: scale)
                let label = "height \(height), radius \(radius), scale \(scale)"
                try assertEveryCornerAndJoin(mask: mask, source: source, reference: reference,
                                             scale: scale, label: label)
            }
        }
    }

    func testCompactMaskRoundEndsMatchAnalyticCirclesAtBothBackingScales() throws {
        // An independent circle equation rejects the pointed endpoint that a reference
        // CALayer using the same continuous curve would incorrectly accept.
        for scale: CGFloat in [1, 2] {
            for height: CGFloat in [30, 51, 52, 53, 55, 57] {
                let radius = min(27.5, height / 2)
                let size = NSSize(width: 640, height: height)
                let image = LauncherWindowCornerMask.image(
                    radius: radius, continuous: false, height: height, scale: scale)
                let bitmap = try drawMask(image, size: size, scale: scale)
                let pixels = try XCTUnwrap(bitmap.bitmapData)
                let extent = Int(ceil(radius * scale)) + 2
                var expectedRows = [Double](repeating: 0, count: extent)
                var expectedColumns = [Double](repeating: 0, count: extent)
                var actualRows = [[Double]](repeating: [Double](repeating: 0, count: extent), count: 4)
                var actualColumns = actualRows
                for y in 0..<extent {
                    for x in 0..<extent {
                        // Supersample pixel coverage rather than assuming an edge's
                        // first antialiased pixel has a fixed opacity.
                        var inside = 0
                        let subdivisions = 16
                        for sy in 0..<subdivisions {
                            for sx in 0..<subdivisions {
                                let px = (CGFloat(x) + (CGFloat(sx) + 0.5) / CGFloat(subdivisions)) / scale
                                let py = (CGFloat(y) + (CGFloat(sy) + 0.5) / CGFloat(subdivisions)) / scale
                                let dx = max(0, radius - px)
                                let dy = max(0, radius - py)
                                if dx * dx + dy * dy <= radius * radius { inside += 1 }
                            }
                        }
                        let expected = Double(inside) / Double(subdivisions * subdivisions)
                        expectedRows[y] += expected
                        expectedColumns[x] += expected
                        for right in [false, true] {
                            for bottom in [false, true] {
                                let bx = right ? bitmap.pixelsWide - 1 - x : x
                                let by = bottom ? bitmap.pixelsHigh - 1 - y : y
                                let actual = Double(pixels[by * bitmap.bytesPerRow + bx * 4 + 3]) / 255
                                let corner = (bottom ? 2 : 0) + (right ? 1 : 0)
                                actualRows[corner][y] += actual
                                actualColumns[corner][x] += actual
                            }
                        }
                    }
                }
                for corner in 0..<4 {
                    let rowError = zip(actualRows[corner], expectedRows).map { abs($0 - $1) }.max() ?? 0
                    let columnError = zip(actualColumns[corner], expectedColumns).map { abs($0 - $1) }.max() ?? 0
                    // Integrating ink measures displacement in device pixels without
                    // requiring a fixed opacity on individual antialiased edge pixels.
                    // The contour must stay within one pixel of a true circle.
                    XCTAssertLessThanOrEqual(max(rowError, columnError), 0.85,
                        "Circular end \(corner) and both straight joins; height \(height), scale \(scale)")
                }
            }
        }
    }

    func testCompactCircleRejectsThePreviousPointedContinuousEndpoint() throws {
        let scale: CGFloat = 2
        let size = NSSize(width: 640, height: 57)
        func endpointCoverage(radius: CGFloat, continuous: Bool) throws -> Double {
            let image = LauncherWindowCornerMask.image(
                radius: radius, continuous: continuous, height: size.height, scale: scale)
            let bitmap = try drawMask(image, size: size, scale: scale)
            let pixels = try XCTUnwrap(bitmap.bitmapData)
            return (0..<bitmap.pixelsHigh).reduce(0.0) { sum, y in
                sum + Double(pixels[y * bitmap.bytesPerRow + 3]) / 255
            }
        }
        let circular = try endpointCoverage(radius: 27.5, continuous: false)
        let previous = try endpointCoverage(radius: 28.5, continuous: true)
        // The previous half-height continuous corner made the left endpoint a cusp.
        // A round end carries substantially more ink down the outermost pixel column.
        XCTAssertGreaterThan(circular, 12, "A rounded endpoint spans more than a few center pixels")
        XCTAssertLessThan(previous, circular * 0.6, "Negative control rejects the previous pointed endpoint")
    }

    func testTallMasksReuseGeometryButShortHeightsAndBackingScalesDoNot() {
        func key(_ height: CGFloat, _ scale: CGFloat = 2) -> LauncherWindowCornerMask.Key {
            LauncherWindowCornerMask.key(radius: 27.5, continuous: true, height: height, scale: scale)
        }
        XCTAssertEqual(key(200), key(472))
        XCTAssertNotEqual(key(57), key(80))
        XCTAssertNotEqual(key(472, 1), key(472, 2))
        XCTAssertEqual(key(57.01), key(57))
        XCTAssertNotEqual(key(57.5), key(57))
    }

    func testCircularMaskRetainsTheMinimalGeometryAndVectorDrawing() {
        for scale: CGFloat in [1, 2] {
            let mask = LauncherWindowCornerMask.image(radius: 3, continuous: false, height: 55, scale: scale)
            XCTAssertEqual(mask.size, NSSize(width: 7, height: 7))
            XCTAssertEqual(mask.capInsets.top, 3)
            XCTAssertEqual(mask.capInsets.left, 3)
            XCTAssertEqual(mask.capInsets.bottom, 3)
            XCTAssertEqual(mask.capInsets.right, 3)
            XCTAssertEqual(mask.resizingMode, .stretch)
            XCTAssertFalse(mask.representations.contains { $0 is NSBitmapImageRep })
        }
    }

    private func drawMask(_ image: NSImage, size: NSSize, scale: CGFloat) throws -> NSBitmapImageRep {
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32))
        let context = try XCTUnwrap(CGContext(
            data: bitmap.bitmapData, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: bitmap.bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero,
                   operation: .copy, fraction: 1, respectFlipped: false, hints: nil)
        return bitmap
    }

    private func referenceLayer(size: NSSize, radius: CGFloat, scale: CGFloat) throws -> NSBitmapImageRep {
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32))
        let context = try XCTUnwrap(CGContext(
            data: bitmap.bitmapData, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: bitmap.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        // Render the entire production-sized outline independently of the factory's
        // source dimensions and caps. This is the native geometry we must preserve.
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.render(in: context)
        return bitmap
    }

    private func assertEveryCornerAndJoin(
        mask: NSImage, source: NSBitmapImageRep, reference: NSBitmapImageRep,
        scale: CGFloat, label: String
    ) throws {
        let sourceData = try XCTUnwrap(source.bitmapData)
        let referenceData = try XCTUnwrap(reference.bitmapData)
        let left = Int((mask.capInsets.left * scale).rounded())
        let right = Int((mask.capInsets.right * scale).rounded())
        let top = Int((mask.capInsets.top * scale).rounded())
        let bottom = Int((mask.capInsets.bottom * scale).rounded())
        for cap in [mask.capInsets.top, mask.capInsets.left, mask.capInsets.bottom, mask.capInsets.right] {
            XCTAssertEqual(cap * scale, (cap * scale).rounded(), "Pixel-aligned slice; \(label)")
        }
        // Interpret the stretch caps in physical pixels. A short source keeps the full
        // destination height; a tall source stretches only its opaque center pixel.
        func sourceCoordinate(_ point: Int, source: Int, destination: Int, first: Int, last: Int) -> Int {
            if source == destination { return point }
            if point < first { return point }
            if point >= destination - last { return source - (destination - point) }
            return first
        }
        var cornerErrors = [Int](repeating: 0, count: 4)
        var centerError = 0
        for y in 0..<reference.pixelsHigh {
            let sy = sourceCoordinate(y, source: source.pixelsHigh, destination: reference.pixelsHigh,
                                      first: top, last: bottom)
            for x in 0..<reference.pixelsWide {
                let sx = sourceCoordinate(x, source: source.pixelsWide, destination: reference.pixelsWide,
                                          first: left, last: right)
                let actual = Int(sourceData[sy * source.bytesPerRow + sx * 4 + 3])
                let expected = Int(referenceData[y * reference.bytesPerRow + x * 4 + 3])
                let error = abs(actual - expected)
                if x < left || x >= reference.pixelsWide - right {
                    let corner = (y < reference.pixelsHigh / 2 ? 0 : 2)
                        + (x < reference.pixelsWide / 2 ? 0 : 1)
                    cornerErrors[corner] = max(cornerErrors[corner], error)
                } else {
                    centerError = max(centerError, error)
                }
            }
        }
        for (corner, error) in zip(["top-left", "top-right", "bottom-left", "bottom-right"], cornerErrors) {
            XCTAssertLessThanOrEqual(error, 2, "\(corner) including curve-to-straight joins; \(label)")
        }
        XCTAssertLessThanOrEqual(centerError, 2, "Straight center; \(label)")
    }
}
