import Foundation

public enum ApplicationDiscoveryPolicy {
    private static let finderPath = "/System/Library/CoreServices/Finder.app"
    public static let systemUtilitiesPath = "/System/Library/CoreServices/Applications"
    private static let explicitlyAllowedSystemApplications: Set<String> = [finderPath]

    public static func isCandidatePath(_ path: String) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if explicitlyAllowedSystemApplications.contains(standardized)
            || isSystemUtility(standardized) {
            return true
        }
        if standardized.hasPrefix("/System/Library/")
            || standardized.hasPrefix("/Library/")
            || standardized.hasPrefix("/usr/")
            || standardized.hasPrefix("/private/")
            || standardized.contains("/.Trash/") {
            return false
        }
        let embeddedHelperLocations = [
            "/Contents/Frameworks/",
            "/Contents/Helpers/",
            "/Contents/Library/",
            "/Contents/PlugIns/",
            "/Contents/Resources/",
            "/Contents/XPCServices/",
            ".framework/",
        ]
        return !embeddedHelperLocations.contains { standardized.contains($0) }
    }

    private static func isSystemUtility(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        return url.pathExtension.lowercased() == "app"
            && url.deletingLastPathComponent().path == systemUtilitiesPath
    }

    public static func isSupportedApplicationBundle(
        path: String,
        packageType: String?,
        bundleIdentifier: String?
    ) -> Bool {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if standardized == finderPath {
            return packageType == "FNDR" && bundleIdentifier == "com.apple.finder"
        }
        // Passwords.app is a user-facing system app whose package type is XPC!,
        // not APPL. The system index still includes it as an application bundle.
        return packageType == "APPL" || packageType == "XPC!"
    }

    public static func isUserFacingLocation(
        _ path: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let homeApplications = homeDirectory
            .appendingPathComponent("Applications")
            .standardizedFileURL.path
        return isSystemUtility(path)
            || path.hasPrefix("/Applications/")
            || path.hasPrefix("/System/Applications/")
            || path == homeApplications
            || path.hasPrefix(homeApplications + "/")
    }
}
