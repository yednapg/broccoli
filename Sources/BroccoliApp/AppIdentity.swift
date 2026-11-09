import Foundation

enum AppDistribution: String, CaseIterable, Sendable {
    case publicRelease = "public"
    case beta

    init(bundleIdentifier: String?) {
        self = bundleIdentifier == "dev.gauravpandey.broccoli.beta" ? .beta : .publicRelease
    }

    var bundleIdentifier: String {
        switch self {
        case .publicRelease: "dev.gauravpandey.broccoli"
        case .beta: "dev.gauravpandey.broccoli.beta"
        }
    }

    var displayName: String {
        switch self {
        case .publicRelease: "Broccoli"
        case .beta: "Broccoli Beta"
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
