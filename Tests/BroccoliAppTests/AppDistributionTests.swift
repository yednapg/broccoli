import BroccoliCore
import Foundation
import XCTest
@testable import BroccoliApp

/// Temporary app-owned files and preference suites only; no windows or global shortcuts.
@MainActor
final class AppDistributionTests: XCTestCase {
    func testPublicIdentityKeepsItsExistingNamespaceAndBetaHasItsOwn() {
        XCTAssertEqual(AppDistribution.publicRelease.bundleIdentifier, PersistencePaths.bundleIdentifier)
        XCTAssertEqual(AppDistribution.publicRelease.displayName, "Broccoli")
        XCTAssertEqual(AppDistribution.beta.bundleIdentifier, "dev.gauravpandey.broccoli.beta")
        XCTAssertEqual(AppDistribution.beta.displayName, "Broccoli Beta")
        XCTAssertEqual(AppDistribution(bundleIdentifier: AppDistribution.beta.bundleIdentifier), .beta)
        XCTAssertEqual(AppDistribution(bundleIdentifier: nil), .publicRelease)
    }

    func testBetaStorageAndCacheDoNotTouchPublicFiles() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let publicDirectory = try PersistencePaths.applicationSupportDirectory(
            bundleIdentifier: AppDistribution.publicRelease.bundleIdentifier, baseDirectory: base)
        let sentinel = publicDirectory.appendingPathComponent("clipboard.sqlite3")
        try Data("public history".utf8).write(to: sentinel)
        let betaDirectory = try PersistencePaths.applicationSupportDirectory(
            bundleIdentifier: AppDistribution.beta.bundleIdentifier, baseDirectory: base)
        let publicCache = try XCTUnwrap(NativeIconDiskCache.defaultDirectory(
            bundleIdentifier: AppDistribution.publicRelease.bundleIdentifier,
            baseDirectory: base.appendingPathComponent("Caches")))
        let betaCache = try XCTUnwrap(NativeIconDiskCache.defaultDirectory(
            bundleIdentifier: AppDistribution.beta.bundleIdentifier,
            baseDirectory: base.appendingPathComponent("Caches")))
        XCTAssertNotEqual(publicDirectory, betaDirectory)
        XCTAssertNotEqual(publicCache, betaCache)
        _ = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 9, count: 32), mode: .sessionOnly, supportDirectory: betaDirectory)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("public history".utf8))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: betaDirectory.path).isEmpty)
    }

    func testFreshAppsUseDistinctShortcutsAndPreserveSavedChoices() throws {
        let publicSuite = "BroccoliPublicTests.\(UUID().uuidString)"
        let betaSuite = "BroccoliBetaTests.\(UUID().uuidString)"
        let publicDefaults = try XCTUnwrap(UserDefaults(suiteName: publicSuite))
        let betaDefaults = try XCTUnwrap(UserDefaults(suiteName: betaSuite))
        defer {
            publicDefaults.removePersistentDomain(forName: publicSuite)
            betaDefaults.removePersistentDomain(forName: betaSuite)
        }
        let publicPreferences = AppPreferences(defaults: publicDefaults, distribution: .publicRelease)
        let betaPreferences = AppPreferences(defaults: betaDefaults, distribution: .beta)
        XCTAssertEqual(publicPreferences.hotKey, .commandSpace)
        XCTAssertEqual(betaPreferences.hotKey, .commandShiftSpace)
        betaPreferences.hotKey = .commandSpace
        XCTAssertEqual(AppPreferences(defaults: betaDefaults, distribution: .beta).hotKey, .commandSpace)
        XCTAssertEqual(publicPreferences.hotKey, .commandSpace)
        betaPreferences.applicationsEnabled = false
        XCTAssertTrue(publicPreferences.applicationsEnabled)
        XCTAssertFalse(AppPreferences(defaults: betaDefaults, distribution: .beta).applicationsEnabled)
    }
}
