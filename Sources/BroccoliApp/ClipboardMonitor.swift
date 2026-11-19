@preconcurrency import AppKit
import BroccoliCore
import Foundation

@MainActor
final class ClipboardMonitor {
    private let store: ClipboardStore
    private let pasteboard: NSPasteboard
    private var preferences: ClipboardPreferences
    private var timer: DispatchSourceTimer?
    private var activationObserver: NSObjectProtocol?
    private var windowObservers: [NSObjectProtocol] = []
    private let notificationCenter: NotificationCenter
    private let workspaceNotificationCenter: NotificationCenter
    private let frontmostBundleIdentifier: @MainActor () -> String?
    private let ownsKeyboardFocus: @MainActor () -> Bool
    private let broccoliBundleIdentifier: String?
    private var ownedKeyboardFocus = false
    private var lastChangeCount: Int
    private var suppressedChangeCount: Int?
    private var activeBundleIdentifier: String?
    private var captureGeneration = 0
    private var summaryGeneration = 0
    private(set) var summaries: [ClipboardItemSummary] = []
    private var normalizedSummaries: [(summary: ClipboardItemSummary, preview: String)] = []

    var onChange: (([ClipboardItemSummary]) -> Void)?

    init(
        store: ClipboardStore,
        preferences: ClipboardPreferences,
        pasteboard: NSPasteboard = .general,
        notificationCenter: NotificationCenter = .default,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        frontmostBundleIdentifier: @escaping @MainActor () -> String? = {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        },
        ownsKeyboardFocus: @escaping @MainActor () -> Bool = {
            guard let window = NSApp?.keyWindow else { return false }
            return window.isVisible && window.isKeyWindow
        },
        broccoliBundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) {
        self.store = store
        self.pasteboard = pasteboard
        self.preferences = preferences
        self.notificationCenter = notificationCenter
        self.workspaceNotificationCenter = workspaceNotificationCenter
        self.frontmostBundleIdentifier = frontmostBundleIdentifier
        self.ownsKeyboardFocus = ownsKeyboardFocus
        self.broccoliBundleIdentifier = broccoliBundleIdentifier
        lastChangeCount = pasteboard.changeCount
        activeBundleIdentifier = frontmostBundleIdentifier()
    }

    isolated deinit {
        timer?.setEventHandler(handler: Self.inactiveTimerHandler)
        timer?.cancel()
        if let activationObserver { workspaceNotificationCenter.removeObserver(activationObserver) }
        for observer in windowObservers { notificationCenter.removeObserver(observer) }
    }

    func start() {
        guard preferences.enabled else { return }
        reloadSummaries()
        guard timer == nil else { return }
        // Enabling history begins at the current pasteboard generation. Content copied while
        // monitoring was disabled must never be captured retroactively.
        lastChangeCount = pasteboard.changeCount
        activeBundleIdentifier = frontmostBundleIdentifier()
        ownedKeyboardFocus = ownsKeyboardFocus()
        installActivationObserver()
        installWindowObservers()
        let source = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        source.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(350))
        // The timer runs off the main actor. A closure written directly in this method is
        // isolated to the main actor and traps when the timer fires.
        source.setEventHandler(handler: pollHandler())
        timer = source
        source.resume()
    }

    func pollHandler() -> @Sendable () -> Void {
        { [weak self] in
            Task { @MainActor [weak self] in
                self?.poll()
            }
        }
    }

    func update(preferences: ClipboardPreferences) {
        // A queued capture must not save using an earlier, more permissive policy.
        if self.preferences != preferences { captureGeneration &+= 1 }
        self.preferences = preferences
        if preferences.enabled {
            start()
        } else {
            stop()
            publishSummaries([])
        }
    }

    func stop() {
        captureGeneration &+= 1
        summaryGeneration &+= 1
        timer?.setEventHandler(handler: ClipboardMonitor.inactiveTimerHandler)
        timer?.cancel()
        timer = nil
        if let activationObserver {
            workspaceNotificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        for observer in windowObservers { notificationCenter.removeObserver(observer) }
        windowObservers.removeAll()
        ownedKeyboardFocus = false
    }

    func filteredSummaries(query: String, limit: Int = .max) -> [ClipboardItemSummary] {
        let normalized = SearchNormalizer.normalize(query)
        guard !normalized.isEmpty else { return Array(summaries.prefix(limit)) }
        return Array(normalizedSummaries.lazy
            .filter { $0.preview.contains(normalized) }
            .map(\.summary)
            .prefix(limit))
    }

    func imageRepresentation(id: String) async -> ClipboardRepresentation? {
        guard preferences.enabled, preferences.capturesImages else { return nil }
        let generation = captureGeneration
        guard let payload = try? await store.payload(id: id),
              !Task.isCancelled,
              captureGeneration == generation,
              preferences.enabled, preferences.capturesImages else { return nil }
        let representations = payload.items.lazy.flatMap(\.representations)
        // Prefer original animated data over a still-image alternative supplied by the app.
        let representation = representations.first { $0.type == ClipboardCaptureBuilder.gifType.rawValue }
            ?? representations.first {
                ClipboardCaptureBuilder.imageTypes.contains(.init($0.type))
            }
        guard let representation,
              representation.data.count <= preferences.maximumItemBytes else { return nil }
        return representation
    }

    func restore(id: String, completion: @escaping (Bool) -> Void) {
        Task {
            do {
                guard let payload = try await store.payload(id: id) else {
                    completion(false)
                    return
                }
                let pasteboard = self.pasteboard
                let succeeded = ClipboardPasteboardWriter.write(payload, to: pasteboard)
                if succeeded {
                    suppressedChangeCount = pasteboard.changeCount
                    lastChangeCount = pasteboard.changeCount
                }
                completion(succeeded)
            } catch {
                try? await store.delete(id: id)
                reloadSummaries()
                completion(false)
            }
        }
    }

    func clear() {
        captureGeneration &+= 1
        summaryGeneration &+= 1
        let generation = captureGeneration
        lastChangeCount = pasteboard.changeCount
        publishSummaries([])
        Task {
            do {
                try await store.clear()
                guard captureGeneration == generation else { return }
                reloadSummaries()
            } catch {
                // A failed clear must not re-publish content the user just removed.
            }
        }
    }

    private static let inactiveTimerHandler: @Sendable () -> Void = {}

    private func installActivationObserver() {
        guard activationObserver == nil else { return }
        activationObserver = workspaceNotificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let bundleIdentifier = (notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                // Flush the former input owner before changing sources. A nonactivating
                // panel can own input while the workspace still names an external app.
                self.poll(sourceBundleIdentifier: self.ownedKeyboardFocus
                    ? self.broccoliBundleIdentifier : self.activeBundleIdentifier)
                self.activeBundleIdentifier = bundleIdentifier
            }
        }
    }

    private func installWindowObservers() {
        guard windowObservers.isEmpty else { return }
        // These are passive notifications from this process's windows, never input hooks.
        // AppKit posts key-window changes on the main thread; flush synchronously so Copy
        // followed immediately by Escape cannot be attributed to the external caller.
        windowObservers.append(notificationCenter.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.ownsKeyboardFocus() else { return }
                // The nonactivating panel leaves the external app in front. Read it
                // now: its workspace activation notification may still be queued, and
                // a stale cached app must never bypass a password-manager exclusion.
                self.poll(sourceBundleIdentifier: self.ownedKeyboardFocus
                    ? self.broccoliBundleIdentifier : self.frontmostBundleIdentifier())
                self.ownedKeyboardFocus = true
            }
        })
        windowObservers.append(notificationCenter.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.ownedKeyboardFocus else { return }
                self.poll(sourceBundleIdentifier: self.broccoliBundleIdentifier)
                self.ownedKeyboardFocus = false
            }
        })
    }

    func poll() {
        guard preferences.enabled, timer != nil else { return }
        // Query current ownership rather than retaining an exclusion after the panel hides.
        poll(sourceBundleIdentifier: ownsKeyboardFocus()
            ? broccoliBundleIdentifier : frontmostBundleIdentifier())
    }

    private func poll(sourceBundleIdentifier: String?) {
        guard preferences.enabled, timer != nil else { return }
        let pasteboard = self.pasteboard
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount
        if suppressedChangeCount == changeCount {
            suppressedChangeCount = nil
            return
        }

        if ClipboardCaptureBuilder.shouldIgnoreSource(
            sourceBundleIdentifier,
            preferences: preferences,
            broccoliBundleIdentifier: broccoliBundleIdentifier
        ) {
            return
        }
        guard let captured = ClipboardCaptureBuilder.capture(
                pasteboard,
                preferences: preferences
              ) else { return }

        let generation = captureGeneration
        let capturePreferences = preferences
        Task {
            guard preferences.enabled, captureGeneration == generation else { return }
            do {
                _ = try await store.save(
                    payload: captured.payload,
                    kind: captured.kind,
                    preview: captured.preview,
                    sourceBundleIdentifier: sourceBundleIdentifier,
                    retentionDays: capturePreferences.retentionDays,
                    maximumItems: capturePreferences.maximumItems
                )
                guard preferences.enabled, captureGeneration == generation else { return }
                reloadSummaries()
            } catch {
                // Clipboard contents never enter diagnostics. A failed item is simply skipped.
            }
        }
    }

    private func reloadSummaries() {
        guard preferences.enabled else { return }
        summaryGeneration &+= 1
        let generation = summaryGeneration
        let limit = preferences.maximumItems
        Task {
            guard preferences.enabled, summaryGeneration == generation else { return }
            let loaded = (try? await store.loadSummaries(maximumItems: limit)) ?? []
            guard preferences.enabled, summaryGeneration == generation else { return }
            publishSummaries(loaded)
        }
    }

    private func publishSummaries(_ items: [ClipboardItemSummary]) {
        summaries = items
        normalizedSummaries = items.map { ($0, SearchNormalizer.normalize($0.preview)) }
        onChange?(items)
    }

}

enum ClipboardPasteboardWriter {
    static func write(_ payload: ClipboardPayload, to pasteboard: NSPasteboard) -> Bool {
        let items: [NSPasteboardItem] = payload.items.compactMap { payloadItem in
            let item = NSPasteboardItem()
            var wroteRepresentation = false
            for representation in payloadItem.representations {
                let type = NSPasteboard.PasteboardType(representation.type)
                wroteRepresentation = item.setData(representation.data, forType: type)
                    || wroteRepresentation
            }
            return wroteRepresentation ? item : nil
        }
        guard !items.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(items)
    }
}

struct CapturedClipboardItem: Equatable, Sendable {
    let payload: ClipboardPayload
    let kind: ClipboardContentKind
    let preview: String
}

enum ClipboardCaptureBuilder {
    static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")
    static let imageTypes: Set<NSPasteboard.PasteboardType> = [
        gifType,
        .png,
        .tiff,
        .init("public.jpeg"),
        .init("public.heic"),
    ]

    static func capture(
        _ pasteboard: NSPasteboard,
        preferences: ClipboardPreferences
    ) -> CapturedClipboardItem? {
        guard !containsSensitiveMarker(pasteboard, preferences: preferences),
              let pasteboardItems = pasteboard.pasteboardItems, !pasteboardItems.isEmpty else { return nil }
        let maximumBytes = preferences.maximumItemBytes
        var totalBytes = 0
        var items: [ClipboardPayloadItem] = []
        var detectedKind: ClipboardContentKind = .text
        var preview = ""

        for pasteboardItem in pasteboardItems {
            var representations: [ClipboardRepresentation] = []
            for type in pasteboardItem.types where isAllowed(type, preferences: preferences) {
                guard let data = pasteboardItem.data(forType: type) else { continue }
                totalBytes += data.count
                guard totalBytes <= maximumBytes else { return nil }
                representations.append(.init(type: type.rawValue, data: data))
                if imageTypes.contains(type) { detectedKind = .image }
                if type == .fileURL, detectedKind != .image { detectedKind = .files }
                if type == .URL, detectedKind == .text { detectedKind = .url }
            }
            if !representations.isEmpty { items.append(.init(representations: representations)) }
        }
        guard !items.isEmpty else { return nil }

        // Only retained representations may contribute to metadata. Reading directly from
        // the pasteboard here could expose text or URLs whose capture preference is off.
        let representations = items.lazy.flatMap(\.representations)
        func retainedString(for type: NSPasteboard.PasteboardType) -> String? {
            representations.lazy
                .filter { $0.type == type.rawValue }
                .compactMap { String(data: $0.data, encoding: .utf8) }
                .first
        }
        if let string = retainedString(for: .string), !string.isEmpty {
            preview = singleLine(string)
        } else if let value = retainedString(for: .URL) {
            preview = singleLine(value)
        } else if let value = retainedString(for: .fileURL),
                  let url = URL(string: value) {
            preview = url.lastPathComponent
        } else if detectedKind == .image {
            preview = "Image"
        } else {
            preview = "Clipboard item"
        }
        return CapturedClipboardItem(
            payload: ClipboardPayload(items: items),
            kind: detectedKind,
            preview: String(preview.prefix(500))
        )
    }

    static func isAllowed(
        _ type: NSPasteboard.PasteboardType,
        preferences: ClipboardPreferences
    ) -> Bool {
        if type == .string || type == .rtf || type == .rtfd || type == .html {
            return preferences.capturesText
        }
        if type == .URL { return preferences.capturesURLs }
        if type == .fileURL { return preferences.capturesFiles }
        return imageTypes.contains(type) && preferences.capturesImages
    }

    static func containsSensitiveMarker(
        _ pasteboard: NSPasteboard,
        preferences: ClipboardPreferences = .init()
    ) -> Bool {
        // Inspect every item, including a marker carried separately from its text.
        let types = (pasteboard.types ?? []) + (pasteboard.pasteboardItems ?? []).flatMap(\.types)
        return types.contains { type in
            let lowered = type.rawValue.lowercased()
            // A compound marker remains sensitive even if it also says transient.
            if ["concealed", "sensitive", "password"].contains(where: lowered.contains),
               !preferences.capturesSensitiveContent { return true }
            if lowered.contains("transient"), !preferences.capturesTemporaryContent { return true }
            if lowered.contains("autogenerated"), !preferences.capturesAutomaticallyGeneratedContent { return true }
            return false
        }
    }

    static func shouldIgnoreSource(
        _ bundleIdentifier: String?,
        preferences: ClipboardPreferences,
        broccoliBundleIdentifier: String? = "dev.gauravpandey.broccoli"
    ) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier == broccoliBundleIdentifier
            || AppIdentity.supportedBundleIdentifiers.contains(bundleIdentifier)
            || preferences.ignoredBundleIdentifiers.contains(bundleIdentifier)
            || ClipboardPreferences.defaultIgnoredBundleIdentifiers.contains(bundleIdentifier)
    }

    private static func singleLine(_ value: String) -> String {
        value.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
