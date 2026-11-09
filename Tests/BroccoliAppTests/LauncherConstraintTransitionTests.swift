import AppKit
import BroccoliCore
import XCTest
@testable import BroccoliApp

/// These checks keep the panel ordered out and observe its native frame notifications.
/// They never acquire an editor, activate an application, or deliver input events.
@MainActor
final class LauncherConstraintTransitionTests: XCTestCase {
    func testHiddenGrowthRetiresBottomPinUntilSurfaceSizeCommits() throws {
        _ = NSApplication.shared
        for reducesMotion in [false, true] {
            for mode in [LauncherAppearanceMode.light, .dark] {
                let environment = LauncherAppearanceEnvironment(
                    reducesTransparency: false, increasesContrast: false,
                    resolvedAppearance: mode == .dark ? .dark : .light,
                    reducesMotion: reducesMotion
                )
                var preferences = LauncherAppearancePreferences.defaults(design: .liquidGlass)
                preferences.mode = mode
                let controller = LauncherPanelController(
                    environmentProvider: { environment },
                    iconCache: IconCache(startsNativeIconResolution: false)
                )
                controller.applyAppearance(preferences)
                controller.setMode(.fileSearch(query: "fixture"), initialQuery: "fixture")
                let root = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
                root.layoutSubtreeIfNeeded()
                let surface = try XCTUnwrap(descendants(root).compactMap {
                    $0 as? LauncherLiquidGlassSurfaceView
                }.first)
                let scroll = try XCTUnwrap(descendants(root).compactMap { $0 as? NSScrollView }.first)
                let content = try XCTUnwrap(scroll.superview)
                let bottomPin = try XCTUnwrap(content.constraints.first {
                    ($0.firstItem as? NSView) === scroll && $0.firstAttribute == .bottom
                        && ($0.secondItem as? NSView) === content && $0.secondAttribute == .bottom
                })
                let observation = GrowthObservation(bottomPin: bottomPin)
                surface.contentHost.postsFrameChangedNotifications = true
                let observer = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: surface.contentHost, queue: nil
                ) { _ in
                    MainActor.assumeIsolated {
                        observation.bottomPinStates.append(observation.bottomPin.isActive)
                    }
                }
                defer { NotificationCenter.default.removeObserver(observer) }

                let results = (0..<3).map { index in
                    RankedResult(entry: SearchEntry(
                        id: "constraint-fixture:\(index)", kind: .file,
                        title: "Fixture \(index)", target: .none
                    ), score: 3 - index)
                }
                controller.apply(results)
                root.layoutSubtreeIfNeeded()

                XCTAssertFalse(observation.bottomPinStates.isEmpty,
                               "Observe the real surface resize, not only the final layout")
                XCTAssertTrue(observation.bottomPinStates.allSatisfy { !$0 },
                              "A growing surface must not retain its compact-frame bottom pin")
                XCTAssertTrue(bottomPin.isActive, "Restore the bottom inset after the frame commits")
                let theme = LauncherThemeController().descriptor(for: preferences, environment: environment)
                XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: results.count))
                XCTAssertEqual(scroll.frame.height, theme.resultsViewportHeight(resultCount: results.count), accuracy: 0.5)
                XCTAssertFalse(controller.isExpansionAnimationInFlight)
                XCTAssertFalse(controller.isVisible)
                XCTAssertFalse(controller.isKeyWindow)
                XCTAssertNil(controller.searchFieldView.currentEditor())

                controller.apply([])
                root.layoutSubtreeIfNeeded()
                XCTAssertEqual(controller.currentPanelHeight, theme.searchHeight)
                XCTAssertEqual(scroll.frame.height, 0, accuracy: 0.5)
                XCTAssertTrue(bottomPin.isActive)
                XCTAssertFalse(controller.isResultViewportVisible)
            }
        }
    }

    func testPreviewKeepsOneSizeOwnerThroughQueryChanges() throws {
        for design in LauncherDesign.allCases {
            let environment = LauncherAppearanceEnvironment(
                reducesTransparency: true, increasesContrast: false)
            let descriptor = LauncherThemeController().descriptor(
                for: .defaults(design: design), environment: environment)
            let preview = LauncherPreviewContentView(
                descriptor: descriptor, fixture: .standard,
                // Geometry checks do not need asynchronous native artwork resolution.
                iconProvider: LauncherPreviewIconProvider(
                    iconCache: IconCache(startsNativeIconResolution: false)), interactive: true)
            let surface = try XCTUnwrap(preview.subviews.first)
            let scroll = try XCTUnwrap(descendants(surface).compactMap { $0 as? NSScrollView }.first)
            let content = try XCTUnwrap(scroll.superview)
            let document = try XCTUnwrap(scroll.documentView as? NSTableView)
            let bottomPin = try XCTUnwrap(content.constraints.first {
                ($0.firstItem as? NSView) === scroll && $0.firstAttribute == .bottom
                    && ($0.secondItem as? NSView) === content && $0.secondAttribute == .bottom
            })
            for query in ["no fixture matches", "sharing", "screen", ""] {
                preview.setInteractiveQuery(query)
                preview.layoutSubtreeIfNeeded()
                let hasExplicitSize = content.constraints.contains {
                    $0.isActive && $0.priority == .required
                        && ($0.firstItem as? NSView) === content && $0.secondItem == nil
                        && ($0.firstAttribute == .height || $0.firstAttribute == .width)
                }
                XCTAssertEqual(content.translatesAutoresizingMaskIntoConstraints, descriptor.surface != .glass)
                XCTAssertEqual(hasExplicitSize, descriptor.surface == .glass,
                               "Each native surface must have exactly one owner of its size")
                XCTAssertEqual(content.frame.size, surface.bounds.size)
                let hasResults = !preview.displayedResultIDs.isEmpty
                XCTAssertEqual(bottomPin.isActive, hasResults)
                XCTAssertEqual(scroll.isHidden, !hasResults)
                if hasResults {
                    XCTAssertEqual(scroll.frame.height,
                                   descriptor.resultsViewportHeight(resultCount: preview.displayedResultIDs.count),
                                   accuracy: 0.5)
                    XCTAssertEqual(document.frame.width, scroll.contentSize.width, accuracy: 0.5)
                    XCTAssertEqual(document.frame.height,
                                   descriptor.resultsDocumentHeight(resultCount: preview.displayedResultIDs.count),
                                   accuracy: 0.5)
                }
                XCTAssertNil(preview.window)
            }
            let emptyPreview = LauncherPreviewContentView(
                descriptor: descriptor, fixture: .init(query: "no matches", results: []),
                iconProvider: LauncherPreviewIconProvider(
                    iconCache: IconCache(startsNativeIconResolution: false)), interactive: true)
            let emptyScroll = try XCTUnwrap(descendants(emptyPreview).compactMap { $0 as? NSScrollView }.first)
            let emptyContent = try XCTUnwrap(emptyScroll.superview)
            XCTAssertTrue(emptyScroll.isHidden)
            XCTAssertFalse(emptyContent.constraints.contains {
                $0.isActive && ($0.firstItem as? NSView) === emptyScroll && $0.firstAttribute == .bottom
            }, "An initially empty preview must not pin the hidden viewport to zero height")
        }
    }

    func testHiddenMinimalGrowthKeepsMaterialAndContentAtPanelSize() throws {
        for mode in [LauncherAppearanceMode.light, .dark] {
            let environment = LauncherAppearanceEnvironment(
                reducesTransparency: false, increasesContrast: false,
                resolvedAppearance: mode == .dark ? .dark : .light, reducesMotion: true)
            var preferences = LauncherAppearancePreferences.defaults(design: .minimal)
            preferences.mode = mode
            let controller = LauncherPanelController(
                environmentProvider: { environment },
                iconCache: IconCache(startsNativeIconResolution: false))
            controller.applyAppearance(preferences)
            controller.setMode(.fileSearch(query: "fixture"), initialQuery: "fixture")
            let root = try XCTUnwrap(controller.visibilityIsolationWindow.contentView)
            let material = try XCTUnwrap(descendants(root).compactMap {
                $0 as? LauncherMinimalMaterialSurfaceView
            }.first)
            let scroll = try XCTUnwrap(descendants(material).compactMap { $0 as? NSScrollView }.first)
            let content = try XCTUnwrap(scroll.superview)
            let results = (0..<3).map { index in
                RankedResult(entry: SearchEntry(
                    id: "minimal-constraint-fixture:\(index)", kind: .file,
                    title: "Fixture \(index)", target: .none), score: 3 - index)
            }
            let theme = LauncherThemeController().descriptor(for: preferences, environment: environment)
            for rows in [results, [], Array(results.prefix(2))] {
                controller.apply(rows)
                root.layoutSubtreeIfNeeded()
                XCTAssertEqual(content.frame.size, material.bounds.size)
                XCTAssertEqual(material.bounds.size, root.bounds.size)
                XCTAssertEqual(controller.currentPanelHeight, theme.panelHeight(resultCount: rows.count))
                XCTAssertFalse(controller.isVisible)
                XCTAssertFalse(controller.isKeyWindow)
                XCTAssertNil(controller.searchFieldView.currentEditor())
            }
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}

@MainActor
private final class GrowthObservation {
    let bottomPin: NSLayoutConstraint
    var bottomPinStates: [Bool] = []

    init(bottomPin: NSLayoutConstraint) { self.bottomPin = bottomPin }
}
