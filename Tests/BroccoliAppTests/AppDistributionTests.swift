import BroccoliCore
import Foundation
import XCTest
@testable import BroccoliApp

/// Temporary app-owned files and preference suites only; no windows or global shortcuts.
@MainActor
final class AppDistributionTests: XCTestCase {
    func testPublicIdentityKeepsItsNamespaceAndEveryChannelRoundTrips() {
        XCTAssertEqual(AppDistribution.publicRelease.bundleIdentifier, PersistencePaths.bundleIdentifier)
        XCTAssertEqual(AppDistribution.publicRelease.displayName, "Broccoli")
        // Develop keeps the former Dev bundle ID so existing data and permissions carry over.
        XCTAssertEqual(AppDistribution.develop.bundleIdentifier, "dev.gauravpandey.broccoli.dev")
        XCTAssertEqual(AppDistribution.develop.displayName, "Broccoli Develop")
        XCTAssertEqual(AppDistribution(bundleIdentifier: "dev.gauravpandey.broccoli.dev"), .develop)
        XCTAssertEqual(AppDistribution.ai.displayName, "Broccoli AI")
        XCTAssertEqual(Set(AppDistribution.allCases.map(\.bundleIdentifier)).count, 3)
        for channel in AppDistribution.allCases {
            XCTAssertEqual(AppDistribution(bundleIdentifier: channel.bundleIdentifier), channel)
        }
        XCTAssertEqual(AppDistribution(bundleIdentifier: nil), .publicRelease)
    }

    func testEveryChannelHasIndependentStorageAndCache() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        var directories = Set<URL>()
        var caches = Set<URL>()
        for channel in AppDistribution.allCases {
            let directory = try PersistencePaths.applicationSupportDirectory(
                bundleIdentifier: channel.bundleIdentifier, baseDirectory: base)
            let cache = try XCTUnwrap(NativeIconDiskCache.defaultDirectory(
                bundleIdentifier: channel.bundleIdentifier, baseDirectory: base.appendingPathComponent("Caches")))
            XCTAssertTrue(directories.insert(directory).inserted)
            XCTAssertTrue(caches.insert(cache).inserted)
            try Data(channel.rawValue.utf8).write(to: directory.appendingPathComponent("sentinel"))
        }
        for channel in AppDistribution.allCases {
            let directory = try PersistencePaths.applicationSupportDirectory(
                bundleIdentifier: channel.bundleIdentifier, baseDirectory: base)
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("sentinel")), Data(channel.rawValue.utf8))
        }
    }

    func testFreshAppsUseDistinctShortcutsAndPreserveSavedChoices() throws {
        var shortcuts = Set<String>()
        for channel in AppDistribution.allCases {
            let suite = "BroccoliChannelTests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = AppPreferences(defaults: defaults, distribution: channel)
            XCTAssertEqual(preferences.hotKey, channel.defaultLauncherShortcut)
            XCTAssertTrue(shortcuts.insert("\(preferences.hotKey.keyCode):\(preferences.hotKey.modifiers)").inserted)
            XCTAssertFalse(preferences.hotKey.usesVoiceOverKeys)
            preferences.hotKey = .commandSpace
            XCTAssertEqual(AppPreferences(defaults: defaults, distribution: channel).hotKey, .commandSpace)
        }
        XCTAssertEqual(shortcuts.count, 3)
    }

    func testChangingOneChannelsPreferencesDoesNotChangeAnother() throws {
        let suites = AppDistribution.allCases.map { _ in "BroccoliChannelTests.\(UUID().uuidString)" }
        let defaults = try suites.map { try XCTUnwrap(UserDefaults(suiteName: $0)) }
        defer {
            for (suite, store) in zip(suites, defaults) { store.removePersistentDomain(forName: suite) }
        }
        let preferences = zip(AppDistribution.allCases, defaults).map {
            AppPreferences(defaults: $0.1, distribution: $0.0)
        }
        for index in preferences.indices {
            preferences[index].applicationsEnabled = false
            for other in preferences.indices where other != index {
                XCTAssertTrue(preferences[other].applicationsEnabled)
            }
            preferences[index].applicationsEnabled = true
        }
    }
}
