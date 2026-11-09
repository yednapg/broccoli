import XCTest
import Sparkle
@testable import BroccoliApp

@MainActor
final class AppUpdaterTests: XCTestCase {
    private func info(_ channel: String) -> [String: Any] {
        ["BroccoliReleaseChannel": channel,
         "CFBundleIdentifier": channel == "public" ? "dev.gauravpandey.broccoli" : "dev.gauravpandey.broccoli.\(channel)",
         "SUPublicEDKey": Data(repeating: 7, count: 32).base64EncodedString(),
         "SUFeedURL": "https://github.com/yednapg/broccoli-releases/releases/download/updates-\(channel)/appcast.xml"]
    }

    func testConsecutiveDevBuildsHaveDistinctUpdateLabels() {
        let formatter = AppUpdateVersionDisplay(displayVersion: "0.1.0-dev")
        let versions = formatter.labels(update: "0.1.0-dev", updateBuild: "14", installedBuild: "13")
        XCTAssertEqual(versions.update, "0.1.0-dev (14)")
        XCTAssertEqual(versions.installed, "0.1.0-dev (13)")
        let next = formatter.labels(update: "0.2.0-dev", updateBuild: "15", installedBuild: "13")
        XCTAssertEqual(next.update, "0.2.0-dev")
        XCTAssertEqual(next.installed, "0.1.0-dev")
    }

    func testSparkleUsesTheChannelLabelWhenAlreadyUpToDate() {
        for label in ["0.1.0-dev", "0.1.0-beta", "0.1.0"] {
            let formatter: any SUVersionDisplay = AppUpdateVersionDisplay(displayVersion: label)
            XCTAssertEqual(formatter.formatBundleDisplayVersion?("0.1.0", withBundleVersion: "13", matchingUpdate: nil), label)
        }
    }

    func testEachPackagedChannelHasItsOwnFeed() {
        for channel in ["public", "beta", "dev"] {
            XCTAssertEqual(AppUpdater.configuration(in: info(channel))?.channel, channel)
        }
        XCTAssertNil(AppUpdater.configuration(in: info("ai")))
        XCTAssertNil(AppUpdater.configuration(in: [:]))
    }

    func testMismatchedIdentityKeyAndFeedFailClosed() {
        for (key, value) in [
            ("CFBundleIdentifier", "dev.gauravpandey.broccoli"),
            ("SUPublicEDKey", "invalid"),
            ("SUFeedURL", "https://github.com/yednapg/broccoli-releases/releases/download/updates-public/appcast.xml"),
            ("SUFeedURL", "http://example.com/appcast.xml"),
        ] {
            var data = info("dev")
            data[key] = value
            XCTAssertNil(AppUpdater.configuration(in: data), key)
        }
    }
}
