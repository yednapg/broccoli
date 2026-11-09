import Foundation
import Sparkle

/// Display labels never participate in Sparkle's numeric build comparison.
final class AppUpdateVersionDisplay: NSObject, SUVersionDisplay, SPUStandardUserDriverDelegate {
    let displayVersion: String

    init(displayVersion: String) {
        self.displayVersion = displayVersion
    }

    func standardUserDriverRequestsVersionDisplayer() -> (any SUVersionDisplay)? { self }

    func formatUpdateVersion(
        fromUpdate update: SUAppcastItem,
        andBundleDisplayVersion bundleDisplayVersion: AutoreleasingUnsafeMutablePointer<NSString>,
        withBundleVersion bundleVersion: String
    ) -> String {
        let versions = labels(update: update.displayVersionString, updateBuild: update.versionString, installedBuild: bundleVersion)
        bundleDisplayVersion.pointee = versions.installed as NSString
        return versions.update
    }

    func labels(update: String, updateBuild: String, installedBuild: String) -> (update: String, installed: String) {
        // Distinguish consecutive automated builds of the same displayed version.
        if update == displayVersion {
            return ("\(update) (\(updateBuild))", "\(displayVersion) (\(installedBuild))")
        }
        return (update, displayVersion)
    }

    func formatBundleDisplayVersion(
        _ bundleDisplayVersion: String,
        withBundleVersion bundleVersion: String,
        matchingUpdate: SUAppcastItem?
    ) -> String { displayVersion }
}
