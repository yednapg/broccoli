import AppKit
import XCTest
@testable import BroccoliApp

/// Deterministic foreground measurements. Native material sampling is separately
/// checked in a real window; these backgrounds cover light, dark, bright and busy
/// surface samples without changing the user's system appearance or wallpaper.
@MainActor
final class LauncherContrastTests: XCTestCase {
    func testSecondaryTextAndAccentTextMeetContrastTargets() throws {
        for dark in [false, true] {
            let appearance = try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua))
            appearance.performAsCurrentDrawingAppearance {
                do {
                let ink = try XCTUnwrap(LauncherSemanticInk.secondary.usingColorSpace(.sRGB))
                let backgrounds: [NSColor] = dark
                    ? [.init(white: 0.02, alpha: 1), .init(white: 0.15, alpha: 1), .init(white: 0.30, alpha: 1),
                       .init(srgbRed: 0.26, green: 0.29, blue: 0.30, alpha: 1)]
                    : [.init(white: 1, alpha: 1), .init(white: 0.93, alpha: 1), .init(white: 0.60, alpha: 1),
                       .init(srgbRed: 0.65, green: 0.70, blue: 0.60, alpha: 1)]
                for background in backgrounds {
                    let ratio = try contrast(composite(ink, over: background), background)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "Secondary text, dark=\(dark), background=\(background)")
                    XCTAssertGreaterThanOrEqual(ratio, 3, "Essential control-state ink")
                }
                XCTAssertGreaterThanOrEqual(try contrast(LauncherSemanticInk.accentText, .controlAccentColor), 4.5)
                } catch { XCTFail("Color measurement failed: \(error)") }
            }
        }
    }

    func testGlassAccessoryTextMeetsContrastWithItsProductionBlend() throws {
        for dark in [false, true] {
            let backgrounds: [CGFloat] = dark ? [0, 0.15, 0.30, 0.40] : [0.60, 0.80, 0.93, 1]
            for background in backgrounds {
                let rendered = dark
                    ? min(LauncherLiquidGlassMetrics.darkInkCeiling, background + LauncherLiquidGlassMetrics.darkInkLift)
                    : max(0, background - LauncherLiquidGlassMetrics.lightInkOpacity)
                XCTAssertGreaterThanOrEqual(try contrast(.init(white: rendered, alpha: 1), .init(white: background, alpha: 1)), 4.5)
            }
        }
    }

    private func composite(_ foreground: NSColor, over background: NSColor) throws -> NSColor {
        let bg = try XCTUnwrap(background.usingColorSpace(.sRGB))
        let alpha = foreground.alphaComponent
        return NSColor(srgbRed: foreground.redComponent * alpha + bg.redComponent * (1 - alpha),
            green: foreground.greenComponent * alpha + bg.greenComponent * (1 - alpha),
            blue: foreground.blueComponent * alpha + bg.blueComponent * (1 - alpha), alpha: 1)
    }

    private func contrast(_ a: NSColor, _ b: NSColor) throws -> CGFloat {
        func luminance(_ color: NSColor) throws -> CGFloat {
            let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
            func linear(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        }
        let first = try luminance(a), second = try luminance(b)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}
