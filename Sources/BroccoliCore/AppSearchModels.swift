import Foundation

/// Provider identifiers and item identifiers are opaque. They never contain query text.
public struct AppSearchScope: Equatable, Hashable, Sendable {
    public let providerID: String
    public let bundleIdentifier: String
    public let applicationPath: String
    public let title: String

    public init(providerID: String, bundleIdentifier: String, applicationPath: String, title: String) {
        self.providerID = providerID
        self.bundleIdentifier = bundleIdentifier
        self.applicationPath = applicationPath
        self.title = title
    }
}

public struct AppSearchItem: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String

    public init(id: String, title: String, subtitle: String) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
    }

    public func entry(in scope: AppSearchScope) -> SearchEntry {
        SearchEntry(id: "app-content:\(scope.providerID):\(id)", kind: .appContent,
                    title: title, subtitle: subtitle, iconKey: scope.applicationPath,
                    target: .appContent(providerID: scope.providerID, itemID: id))
    }
}

public enum AppSearchAvailability: Equatable, Sendable {
    case ready, accessRequired, denied, disabled, missing, startRequired
    case unavailable(String)
}

public struct AppSearchBatch: Codable, Sendable {
    public let items: [AppSearchItem]
    public let isComplete: Bool
    public init(items: [AppSearchItem], isComplete: Bool = true) {
        self.items = items
        self.isComplete = isComplete
    }
}
