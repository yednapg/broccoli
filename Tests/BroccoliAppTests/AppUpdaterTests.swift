import XCTest
@testable import BroccoliApp

@MainActor
final class AppUpdaterTests: XCTestCase {
    private func info(_ channel: String) -> [String: Any] {
        ["BroccoliReleaseChannel": channel,
         "CFBundleIdentifier": channel == "public" ? "dev.gauravpandey.broccoli" : "dev.gauravpandey.broccoli.\(channel)",
         "SUPublicEDKey": Data(repeating: 7, count: 32).base64EncodedString(),
         "SUFeedURL": "https://github.com/yednapg/broccoli-releases/releases/download/updates-\(channel)/appcast.xml"]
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
