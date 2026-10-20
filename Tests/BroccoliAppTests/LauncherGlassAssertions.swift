import AppKit
import XCTest
@testable import BroccoliApp

extension LauncherLiquidGlassSurfaceView {
    /// Checks the surface hierarchy and configuration, not WindowServer material pixels.
    @MainActor
    func assertSpotlightGlass(
        dark: Bool,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(subviews, [glass, contentHost],
                       "Ink overlays the real glass backdrop outside its isolated content group. \(message)",
                       file: file, line: line)
        XCTAssertEqual(glass.frame, bounds, message, file: file, line: line)
        XCTAssertFalse(glass.isHidden, "The same glass stays visible. \(message)", file: file, line: line)
        XCTAssertEqual(glass.alphaValue, 1, message, file: file, line: line)
        XCTAssertEqual(contentHost.frame, bounds, message, file: file, line: line)
        XCTAssertNil(glass.contentView,
                     "The native content group must not isolate blended ink from its backdrop. \(message)",
                     file: file, line: line)
        XCTAssertTrue(contentHost.superview === self, message, file: file, line: line)
        XCTAssertFalse(contentHost.isDescendant(of: glass), message, file: file, line: line)
        XCTAssertEqual(contentHost.convert(contentHost.bounds, to: self), bounds, message, file: file, line: line)
        XCTAssertEqual(glass.style, .regular, message, file: file, line: line)
        if dark {
            XCTAssertNil(glass.tintColor, "Dark retains the native regular material. \(message)", file: file, line: line)
        } else {
            let tint = glass.tintColor?.usingColorSpace(.genericGray)
            XCTAssertEqual(tint?.whiteComponent ?? -1, 1, accuracy: 0.001, message, file: file, line: line)
            XCTAssertEqual(tint?.alphaComponent ?? -1, 0.12, accuracy: 0.001, message, file: file, line: line)
        }
        let expanded = bounds.height > LauncherLiquidGlassMetrics.searchHeight
        XCTAssertEqual(isExpanded, expanded, message, file: file, line: line)
        let radius = expanded
            ? min(LauncherLiquidGlassMetrics.expandedCornerRadius, bounds.height / 2)
            : min(LauncherLiquidGlassMetrics.cornerRadius, bounds.height / 2)
        XCTAssertEqual(glass.cornerRadius, radius, message, file: file, line: line)
        XCTAssertTrue(contentHost.layer?.masksToBounds == true, message, file: file, line: line)
        XCTAssertEqual(contentHost.layer?.cornerRadius, radius, message, file: file, line: line)
        XCTAssertEqual(contentHost.layer?.cornerCurve,
                       expanded ? LauncherLiquidGlassMetrics.expandedCornerCurve : LauncherLiquidGlassMetrics.cornerCurve,
                       message, file: file, line: line)
        let descendants = [self] + allDescendants
        XCTAssertTrue(descendants.filter { $0 is NSVisualEffectView }.isEmpty,
                      "A material beneath the glass flattens it. \(message)", file: file, line: line)
        XCTAssertTrue(descendants.filter { $0 is NSGlassEffectContainerView }.isEmpty,
                      "The surface must not merge glasses. \(message)", file: file, line: line)
        XCTAssertEqual(Set(descendants.filter { $0 is NSGlassEffectView }.map(ObjectIdentifier.init)),
                       Set([ObjectIdentifier(glass)]), message, file: file, line: line)
        XCTAssertEqual(layer?.shadowOpacity ?? 0, 0, "Only the native window draws a shadow. \(message)", file: file, line: line)
    }

    @MainActor
    private var allDescendants: [NSView] {
        func walk(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(walk) }
        return walk(self)
    }
}
