@preconcurrency import AppKit
@preconcurrency import Contacts
@preconcurrency import EventKit
import Foundation
import BroccoliCore

/// Stores remain actor-confined. Only value models cross into the launcher.
actor NativeAppSearchProvider: AppSearchProvider {
    let scope: AppSearchScope
    private let contacts = CNContactStore()
    private let events = EKEventStore()
    private let opener: ScriptAppSearchProvider
    private let calendarYears: Int
    private var reminderRequest: Any?
    private var reminderContinuation: CheckedContinuation<[AppSearchItem], Never>?
    private var reminderRequestID: UUID?

    init(scope: AppSearchScope, calendarYears: Int) {
        self.scope = scope
        self.calendarYears = max(1, min(10, calendarYears))
        opener = ScriptAppSearchProvider(scope: scope)
    }

    func availability() async -> AppSearchAvailability {
        guard FileManager.default.fileExists(atPath: scope.applicationPath),
              Bundle(path: scope.applicationPath)?.bundleIdentifier == scope.bundleIdentifier else { return .missing }
        switch scope.providerID {
        case "contacts":
            switch CNContactStore.authorizationStatus(for: .contacts) {
            case .authorized, .limited: return .ready
            case .notDetermined: return .accessRequired
            default: return .denied
            }
        case "calendar", "reminders":
            switch EKEventStore.authorizationStatus(for: scope.providerID == "calendar" ? .event : .reminder) {
            case .fullAccess: return .ready
            case .notDetermined: return .accessRequired
            default: return .denied
            }
        default: return .unavailable("Unsupported provider")
        }
    }

    func authorize() async -> AppSearchAvailability {
        do {
            switch scope.providerID {
            case "contacts": _ = try await contacts.requestAccess(for: .contacts)
            case "calendar": _ = try await events.requestFullAccessToEvents()
            case "reminders": _ = try await events.requestFullAccessToReminders()
            default: break
            }
        } catch { return .denied }
        return await availability()
    }

    func search(_ query: String, limit: Int) async throws -> AppSearchBatch {
        guard await availability() == .ready else { throw AppSearchError.permissionDenied }
        let limit = max(1, min(50, limit))
        let query = SearchNormalizer.normalize(query)
        func matches(_ text: String) -> Bool { SearchNormalizer.normalize(text).contains(query) }
        var items: [AppSearchItem] = []
        switch scope.providerID {
        case "contacts":
            let request = CNContactFetchRequest(keysToFetch: [
                CNContactIdentifierKey, CNContactGivenNameKey, CNContactFamilyNameKey,
                CNContactOrganizationNameKey, CNContactEmailAddressesKey, CNContactPhoneNumbersKey,
            ] as [CNKeyDescriptor])
            request.sortOrder = .userDefault
            try contacts.enumerateContacts(with: request) { contact, stop in
                if Task.isCancelled { stop.pointee = true; return }
                let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                let detail = contact.emailAddresses.map { String($0.value) }
                    + contact.phoneNumbers.map { $0.value.stringValue }
                if matches(([name, contact.organizationName] + detail).joined(separator: " ")) {
                    items.append(.init(id: contact.identifier,
                                       title: name.isEmpty ? contact.organizationName : name,
                                       subtitle: detail.first ?? "Contact"))
                }
                if items.count == limit { stop.pointee = true }
            }
        case "calendar":
            let now = Date(), calendar = Calendar.current
            let start = calendar.date(byAdding: .year, value: -calendarYears, to: now)!
            let end = calendar.date(byAdding: .year, value: calendarYears, to: now)!
            // EventKit predicates must use bounded ranges. Query in yearly slices.
            var cursor = start
            var seen = Set<String>()
            while cursor < end, items.count < limit {
                try Task.checkCancellation()
                let next = min(calendar.date(byAdding: .year, value: 1, to: cursor)!, end)
                let found = events.events(matching: events.predicateForEvents(withStart: cursor, end: next, calendars: nil))
                for event in found.sorted(by: { $0.startDate < $1.startDate }) {
                    if !matches([event.title ?? "", event.location ?? "", event.notes ?? ""].joined(separator: " ")) { continue }
                    guard let externalID = event.calendarItemExternalIdentifier else { continue }
                    let identity = [event.calendar.calendarIdentifier, externalID,
                                    String(event.startDate.timeIntervalSince1970)]
                    let id = String(decoding: try JSONEncoder().encode(identity), as: UTF8.self)
                    guard seen.insert(id).inserted else { continue }
                    items.append(.init(id: id, title: event.title ?? "Untitled event",
                                       subtitle: event.startDate.formatted(date: .abbreviated, time: .shortened) + " · " + event.calendar.title))
                    if items.count == limit { break }
                }
                cursor = next
            }
        case "reminders":
            items = await fetchReminderItems(query: query, limit: limit)
        default: throw AppSearchError.unavailable
        }
        try Task.checkCancellation()
        guard await availability() == .ready else { throw AppSearchError.permissionDenied }
        return AppSearchBatch(items: items)
    }

    private func fetchReminderItems(query: String, limit: Int) async -> [AppSearchItem] {
        if let previous = reminderRequestID { cancelReminderRequest(previous) }
        let requestID = UUID()
        reminderRequestID = requestID
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: []); return }
                reminderContinuation = continuation
                reminderRequest = events.fetchReminders(matching: events.predicateForReminders(in: nil)) { [weak self] reminders in
                    var values: [AppSearchItem] = []
                    for reminder in reminders ?? [] {
                        let text = (reminder.title ?? "") + " " + (reminder.notes ?? "")
                        guard SearchNormalizer.normalize(text).contains(query) else { continue }
                        values.append(.init(id: "x-apple-reminder://" + reminder.calendarItemIdentifier,
                                            title: reminder.title ?? "Untitled reminder",
                                            subtitle: (reminder.isCompleted ? "Completed · " : "") + reminder.calendar.title))
                        if values.count == limit { break }
                    }
                    let result = values
                    Task { await self?.completeReminderRequest(requestID, items: result) }
                }
            }
        } onCancel: {
            Task { await self.cancelReminderRequest(requestID) }
        }
    }

    private func completeReminderRequest(_ id: UUID, items: [AppSearchItem]) {
        guard reminderRequestID == id else { return }
        let continuation = reminderContinuation
        reminderContinuation = nil
        reminderRequest = nil
        reminderRequestID = nil
        continuation?.resume(returning: items)
    }

    private func cancelReminderRequest(_ id: UUID) {
        guard reminderRequestID == id else { return }
        if let reminderRequest { events.cancelFetchRequest(reminderRequest) }
        completeReminderRequest(id, items: [])
    }

    func open(_ itemID: String) async throws {
        // Exact item opening also requires Automation. It is requested only on Return.
        guard await availability() == .ready else { throw AppSearchError.permissionDenied }
        var state = await opener.availability()
        if state == .startRequired {
            guard await Self.startForOpening(scope) else { throw AppSearchError.unavailable }
            state = await opener.availability()
        }
        guard state == .ready || state == .accessRequired else { throw AppSearchError.permissionDenied }
        if state == .accessRequired, await opener.authorize() != .ready { throw AppSearchError.permissionDenied }
        try await opener.open(itemID)
    }

    @MainActor private static func startForOpening(_ scope: AppSearchScope) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: scope.applicationPath), configuration: configuration) { app, error in
                continuation.resume(returning: app != nil && error == nil)
            }
        }
    }

    func invalidate() async {
        if let reminderRequestID { cancelReminderRequest(reminderRequestID) }
        events.reset()
    }
}
