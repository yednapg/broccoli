import AppKit
import XCTest
@testable import BroccoliApp

@MainActor
final class LauncherGlassRimTests: XCTestCase {
    /// Hierarchy coverage cannot capture native glass lighting or the WindowServer
    /// shadow. Those pixels still require inspection of the installed key window.
    func testOnlyNativeGlassDrawsTheRimAcrossAppearanceAndResize() throws {
        let surface = LauncherLiquidGlassSurfaceView(
            frame: NSRect(x: 0, y: 0, width: 640, height: 57))
        let glass = surface.glass
        let content = NSView()
        surface.setContentView(content)
        for (height, appearance): (CGFloat, NSAppearance.Name) in [
            (57, .darkAqua), (472, .darkAqua), (472, .aqua), (57, .aqua), (57, .darkAqua),
        ] {
            surface.appearance = NSAppearance(named: appearance)
            surface.frame.size.height = height
            surface.needsLayout = true
            surface.layoutSubtreeIfNeeded()
            XCTAssertTrue(surface.glass === glass)
            XCTAssertEqual(surface.subviews, [glass, surface.contentHost], "The ink overlay draws no second rim")
            XCTAssertNil(glass.contentView)
            XCTAssertTrue(surface.contentHost.superview === surface)
            XCTAssertTrue(content.superview === surface.contentHost)
            for view in [surface, surface.contentHost] {
                XCTAssertEqual(view.layer?.borderWidth ?? 0, 0)
                XCTAssertEqual(view.layer?.shadowOpacity ?? 0, 0)
            }
            XCTAssertEqual(surface.contentHost.layer?.cornerCurve, height > 57 ? .continuous : .circular)
            surface.assertSpotlightGlass(dark: appearance == .darkAqua)
        }
    }
}
