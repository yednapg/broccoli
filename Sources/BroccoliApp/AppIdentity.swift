import Foundation

enum AppDistribution: String, CaseIterable, Sendable {
    case publicRelease = "public"
    case develop
    case ai

    init(bundleIdentifier: String?) {
        self = Self.allCases.first { $0.bundleIdentifier == bundleIdentifier } ?? .publicRelease
    }

    var bundleIdentifier: String {
        switch self {
        case .publicRelease: "dev.gauravpandey.broccoli"
        // Develop keeps the former Dev bundle ID so its data and permissions carry over.
        case .develop: "dev.gauravpandey.broccoli.dev"
        case .ai: "dev.gauravpandey.broccoli.ai"
        }
    }

    var displayName: String {
        switch self {
        case .publicRelease: "Broccoli"
        case .develop: "Broccoli Develop"
        case .ai: "Broccoli AI"
        }
    }

    var defaultLauncherShortcut: HotKeyConfiguration {
        switch self {
        case .publicRelease: .commandSpace
        case .develop: .commandControlShiftSpace
        case .ai: .commandOptionShiftSpace
        }
    }
}

/// Keep presentation and app-owned storage on the same packaged identity.
enum AppIdentity {
    static let distribution = AppDistribution(bundleIdentifier: Bundle.main.bundleIdentifier)
    static let bundleIdentifier = distribution.bundleIdentifier
    static let supportedBundleIdentifiers = Set(AppDistribution.allCases.map(\.bundleIdentifier))
    static let displayName = displayName(in: [
        "CFBundleDisplayName": Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName"),
        "CFBundleName": Bundle.main.object(forInfoDictionaryKey: "CFBundleName"),
        "CFBundleIdentifier": bundleIdentifier,
    ].compactMapValues { $0 })

    static func displayVersion(in info: [String: Any]) -> String {
        if let version = info["BroccoliDisplayVersion"] as? String, !version.isEmpty {
            return version
        }
        return info["CFBundleShortVersionString"] as? String ?? "Development"
    }

    static func displayName(in info: [String: Any]) -> String {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = info[key] as? String,
               !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return name
            }
        }
        return AppDistribution(bundleIdentifier: info["CFBundleIdentifier"] as? String).displayName
    }
}
