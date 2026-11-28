import XCTest
import Sparkle
@testable import BroccoliApp

@MainActor
final class AppUpdaterTests: XCTestCase {
    private func info(_ channel: String) -> [String: Any] {
        let distribution = AppDistribution(rawValue: channel) ?? .ai
        return ["BroccoliReleaseChannel": channel,
                "CFBundleIdentifier": distribution.bundleIdentifier,
                "SUPublicEDKey": Data(repeating: 7, count: 32).base64EncodedString(),
                "SUFeedURL": AppUpdater.feed(for: distribution)
                    ?? "https://github.com/yednapg/broccoli/releases/download/updates-ai/appcast.xml"]
    }

    func testUpdateLabelsKeepBuildNumbersInternal() {
        let formatter = AppUpdateVersionDisplay(displayVersion: "0.1.0-develop.1")
        let versions = formatter.labels(update: "0.1.0-develop.1", updateBuild: "14", installedBuild: "13")
        XCTAssertEqual(versions.update, "0.1.0-develop.1")
        XCTAssertEqual(versions.installed, "0.1.0-develop.1")
        let next = formatter.labels(update: "0.1.0-develop.2", updateBuild: "15", installedBuild: "13")
        XCTAssertEqual(next.update, "0.1.0-develop.2")
        XCTAssertEqual(next.installed, "0.1.0-develop.1")
    }

    func testSparkleUsesTheChannelLabelWhenAlreadyUpToDate() {
        for label in ["0.1.0-develop.2", "0.1.0"] {
            let formatter: any SUVersionDisplay = AppUpdateVersionDisplay(displayVersion: label)
            XCTAssertEqual(formatter.formatBundleDisplayVersion?("0.1.0", withBundleVersion: "13", matchingUpdate: nil), label)
        }
    }

    func testEachPackagedChannelHasItsOwnFeed() {
        for channel in ["public", "develop"] {
            XCTAssertEqual(AppUpdater.configuration(in: info(channel))?.channel, channel)
        }
        XCTAssertEqual(AppUpdater.configuration(in: info("public"))?.feed.absoluteString,
                       "https://github.com/yednapg/broccoli/releases/latest/download/appcast.xml")
        XCTAssertEqual(AppUpdater.configuration(in: info("develop"))?.feed.absoluteString,
                       "https://github.com/yednapg/broccoli/releases/download/updates-develop/appcast.xml")
        XCTAssertNil(AppUpdater.configuration(in: info("beta")))
        XCTAssertNil(AppUpdater.configuration(in: info("dev")))
        XCTAssertNil(AppUpdater.configuration(in: info("ai")))
        XCTAssertNil(AppUpdater.configuration(in: [:]))
    }

    func testMismatchedIdentityKeyAndFeedFailClosed() {
        for (key, value) in [
            ("CFBundleIdentifier", "dev.gauravpandey.broccoli"),
            ("SUPublicEDKey", "invalid"),
            ("SUFeedURL", "https://github.com/yednapg/broccoli/releases/latest/download/appcast.xml"),
            ("SUFeedURL", "https://github.com/yednapg/broccoli-releases/releases/download/updates-dev/appcast.xml"),
            ("SUFeedURL", "http://example.com/appcast.xml"),
        ] {
            var data = info("develop")
            data[key] = value
            XCTAssertNil(AppUpdater.configuration(in: data), key)
        }
    }
}
