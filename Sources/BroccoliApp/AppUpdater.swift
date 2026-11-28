import Combine
import Foundation
import Sparkle

/// One updater per packaged identity. Local/unconfigured builds stay offline.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var isConfigured = false
    @Published private(set) var automaticallyChecksForUpdates = false
    private var controller: SPUStandardUpdaterController?
    private var versionDisplay: AppUpdateVersionDisplay?
    private var observations = Set<AnyCancellable>()

    func start() {
        guard controller == nil,
              Self.configuration(in: Bundle.main.infoDictionary ?? [:]) != nil else { return }
        // Configuration is embedded at packaging time; never use a branch name at runtime.
        let versionDisplay = AppUpdateVersionDisplay(displayVersion: AppIdentity.displayVersion(in: Bundle.main.infoDictionary ?? [:]))
        self.versionDisplay = versionDisplay
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: versionDisplay)
        self.controller = controller
        isConfigured = true
        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
            .store(in: &observations)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.automaticallyChecksForUpdates = $0 }
            .store(in: &observations)
        controller.startUpdater()
    }

    func setAutomaticChecks(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    func checkForUpdates() { controller?.checkForUpdates(nil) }

    /// Releases and feeds live in the app's own repository. Stable follows GitHub's
    /// latest (non-prerelease) release; Develop follows a rolling prerelease.
    static func feed(for distribution: AppDistribution) -> String? {
        switch distribution {
        case .publicRelease: "https://github.com/yednapg/broccoli/releases/latest/download/appcast.xml"
        case .develop: "https://github.com/yednapg/broccoli/releases/download/updates-develop/appcast.xml"
        case .ai: nil
        }
    }

    static func configuration(in info: [String: Any]) -> (channel: String, feed: URL)? {
        guard let channel = info["BroccoliReleaseChannel"] as? String,
              let distribution = AppDistribution(rawValue: channel),
              let expectedFeed = feed(for: distribution),
              info["CFBundleIdentifier"] as? String == distribution.bundleIdentifier,
              let key = info["SUPublicEDKey"] as? String,
              Data(base64Encoded: key)?.count == 32,
              let feed = info["SUFeedURL"] as? String,
              feed == expectedFeed,
              let url = URL(string: feed) else { return nil }
        return (channel, url)
    }
}
