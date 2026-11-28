import XCTest
import BroccoliCore
@testable import BroccoliApp

final class AppIdentityTests: XCTestCase {
    func testDisplayNameUsesBundleBrandingBeforeInternalName() {
        XCTAssertEqual(
            AppIdentity.displayName(in: [
                "CFBundleDisplayName": "Broccoli Develop",
                "CFBundleName": "Broccoli",
                "CFBundleExecutable": "Broccoli",
            ]),
            "Broccoli Develop"
        )
    }

    func testMissingOrInvalidDisplayNameUsesBundleNameThenDistributionFallback() {
        XCTAssertEqual(
            AppIdentity.displayName(in: ["CFBundleDisplayName": " \n", "CFBundleName": "Broccoli Develop"]),
            "Broccoli Develop"
        )
        XCTAssertEqual(AppIdentity.displayName(in: ["CFBundleName": 42]), "Broccoli")
        XCTAssertEqual(AppIdentity.displayName(in: [:]), "Broccoli")
        XCTAssertEqual(
            AppIdentity.displayName(in: ["CFBundleIdentifier": AppDistribution.develop.bundleIdentifier]),
            "Broccoli Develop"
        )
    }

    func testDisplayVersionUsesThePackagedChannelLabel() {
        for version in ["0.1.0", "0.1.1-develop.3"] {
            XCTAssertEqual(AppIdentity.displayVersion(in: [
                "CFBundleShortVersionString": "0.1.0", "BroccoliDisplayVersion": version
            ]), version)
        }
        XCTAssertEqual(AppIdentity.displayVersion(in: ["CFBundleShortVersionString": "0.0.1"]), "0.0.1")
        XCTAssertEqual(AppIdentity.displayVersion(in: [:]), "Development")
    }

    func testRecoveryActionsUseTheVisibleNameAndKeepTheirIdentifiers() throws {
        let settings = try XCTUnwrap(ActionRegistry.definition(id: "broccoli.preferences"))
        let quit = try XCTUnwrap(ActionRegistry.definition(id: "broccoli.quit"))

        XCTAssertEqual(settings.title, "Open \(AppIdentity.displayName) Settings")
        XCTAssertEqual(quit.title, "Quit \(AppIdentity.displayName)")

        let snapshot = SearchSnapshot(entries: [settings.searchEntry, quit.searchEntry])
        let engine = SearchEngine()
        XCTAssertEqual(
            engine.search(query: "open broccoli settings", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["action:broccoli.preferences"]
        )
        XCTAssertEqual(
            engine.search(query: "quit broccoli", snapshot: snapshot, usage: [:]).map(\.entry.id),
            ["action:broccoli.quit"]
        )
    }
}
