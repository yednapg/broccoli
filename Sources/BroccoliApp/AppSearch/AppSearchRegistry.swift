import Foundation
import BroccoliCore

struct AppSearchDescriptor: Identifiable, Sendable {
    let id: String
    let bundleIdentifier: String
    let title: String
    let requiresAutomation: Bool
}

enum AppSearchRegistry {
    static let descriptors: [AppSearchDescriptor] = [
        .init(id: "files", bundleIdentifier: "com.apple.finder", title: "Finder", requiresAutomation: false),
        .init(id: "settings", bundleIdentifier: "com.apple.systempreferences", title: "System Settings", requiresAutomation: false),
        .init(id: "mail", bundleIdentifier: "com.apple.mail", title: "Mail", requiresAutomation: true),
        .init(id: "notes", bundleIdentifier: "com.apple.Notes", title: "Notes", requiresAutomation: true),
        .init(id: "contacts", bundleIdentifier: "com.apple.AddressBook", title: "Contacts", requiresAutomation: true),
        .init(id: "calendar", bundleIdentifier: "com.apple.iCal", title: "Calendar", requiresAutomation: true),
        .init(id: "reminders", bundleIdentifier: "com.apple.reminders", title: "Reminders", requiresAutomation: true),
    ]

    static func scope(for entry: SearchEntry) -> AppSearchScope? {
        guard case .application(let path, let identifier) = entry.target,
              let descriptor = descriptors.first(where: { $0.bundleIdentifier == identifier }) else { return nil }
        return AppSearchScope(providerID: descriptor.id, bundleIdentifier: descriptor.bundleIdentifier,
                              applicationPath: path, title: entry.title)
    }
}

protocol AppSearchProvider: Sendable {
    func availability() async -> AppSearchAvailability
    func authorize() async -> AppSearchAvailability
    func search(_ query: String, limit: Int) async throws -> AppSearchBatch
    func searchUpdates(_ query: String, limit: Int) async -> AsyncThrowingStream<AppSearchBatch, Error>
    func open(_ itemID: String) async throws
    func invalidate() async
}

enum AppSearchError: Error, Equatable {
    case unavailable, timeout, permissionDenied, invalidResponse, missingItem
}


extension AppSearchProvider {
    func searchUpdates(_ query: String, limit: Int) async -> AsyncThrowingStream<AppSearchBatch, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(try await search(query, limit: limit))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
