import Foundation
import Darwin
import BroccoliCore

/// Private, process-lifetime headers. One refresh is shared by all keystrokes;
/// cancelling a query removes its subscriber without restarting the Mail fetch.
actor MailHeaderCache {
    typealias Loader = @Sendable () -> AsyncThrowingStream<AppSearchBatch, Error>
    private struct Header {
        let item: AppSearchItem
        let subject: Data
        let sender: Data
    }
    private struct Subscriber {
        let query: Data
        let limit: Int
        let continuation: AsyncThrowingStream<AppSearchBatch, Error>.Continuation
    }
    private var closed = false
    private var headers: [Header] = []
    private var subscribers: [UUID: Subscriber] = [:]
    private var refresh: Task<Void, Never>?
    private var backgroundRefresh: Task<Void, Never>?
    private var replacement: [Header] = []
    private var preservesSnapshot = false
    private var replacementComplete = false
    private var generation = UUID()
    private var snapshotComplete = false
    private var lastPublished: ContinuousClock.Instant?
    private var refreshedAt: ContinuousClock.Instant?
    private let lifetime: Duration
    private let loader: Loader

    init(lifetime: Duration = .seconds(60), loader: @escaping Loader) {
        self.lifetime = lifetime
        self.loader = loader
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    func search(_ query: String, limit: Int) -> AsyncThrowingStream<AppSearchBatch, Error> {
        let id = UUID()
        let (stream, continuation) = AsyncThrowingStream<AppSearchBatch, Error>.makeStream()
        guard !closed else { continuation.finish(throwing: CancellationError()); return stream }
        let subscriber = Subscriber(query: Data(Self.normalize(query).utf8), limit: max(1, min(50, limit)), continuation: continuation)
        continuation.onTermination = { [weak self] _ in Task { await self?.remove(id) } }
        let fresh = refreshedAt.map { $0.duration(to: .now) < lifetime } ?? false
        if fresh {
            continuation.yield(matches(subscriber, complete: snapshotComplete))
            continuation.finish()
        } else {
            subscribers[id] = subscriber
            if !headers.isEmpty { continuation.yield(matches(subscriber, complete: false)) }
            if refresh == nil { startRefresh() }
        }
        return stream
    }

    private func remove(_ id: UUID) { subscribers.removeValue(forKey: id) }

    // Search canonical UTF-8 bytes after Unicode normalization at ingestion.
    // Avoid repeating Foundation string matching/bridging for every header.
    private static func contains(_ haystack: Data, _ needle: Data) -> Bool {
        if needle.isEmpty { return true }
        guard haystack.count >= needle.count else { return false }
        return haystack.withUnsafeBytes { bytes in
            needle.withUnsafeBytes { query in
                memmem(bytes.baseAddress!, bytes.count, query.baseAddress!, query.count) != nil
            }
        }
    }

    private func matches(_ subscriber: Subscriber, complete: Bool) -> AppSearchBatch {
        var items: [AppSearchItem] = []
        for header in headers {
            if Self.contains(header.subject, subscriber.query) || Self.contains(header.sender, subscriber.query) {
                items.append(header.item)
                if items.count == subscriber.limit { break }
            }
        }
        return AppSearchBatch(items: items, isComplete: complete)
    }

    private func startRefresh() {
        let token = UUID()
        preservesSnapshot = refreshedAt != nil
        replacement = []
        replacementComplete = false
        generation = token
        let loader = loader
        refresh = Task { [weak self] in
            // A refresh cancelled before it starts (shutdown, invalidate) must not launch a Mail fetch.
            guard !Task.isCancelled else { return }
            var started = false
            do {
                for try await batch in loader() {
                    try Task.checkCancellation()
                    guard let self else { return }
                    await self.receive(batch, replacing: !started, token: token)
                    started = true
                }
                await self?.finish(token: token, error: nil)
            } catch { await self?.finish(token: token, error: error) }
        }
    }

    private func receive(_ batch: AppSearchBatch, replacing: Bool, token: UUID) {
        guard token == generation else { return }
        if preservesSnapshot {
            for item in batch.items.prefix(max(0, 100_000 - replacement.count)) {
                replacement.append(Header(item: item, subject: Data(Self.normalize(item.title).utf8), sender: Data(Self.normalize(item.subtitle).utf8)))
            }
            replacementComplete = batch.isComplete
            return
        }
        if replacing { headers.removeAll(keepingCapacity: true); refreshedAt = nil; snapshotComplete = false; lastPublished = nil }
        for item in batch.items.prefix(max(0, 100_000 - headers.count)) {
            headers.append(Header(item: item, subject: Data(Self.normalize(item.title).utf8), sender: Data(Self.normalize(item.subtitle).utf8)))
        }
        snapshotComplete = batch.isComplete
        guard replacing || batch.isComplete || lastPublished.map({ $0.duration(to: .now) >= .milliseconds(50) }) != false else { return }
        lastPublished = .now
        for subscriber in subscribers.values { subscriber.continuation.yield(matches(subscriber, complete: batch.isComplete)) }
    }

    private func finish(token: UUID, error: Error?) {
        guard token == generation else { return }
        refresh = nil
        if error == nil {
            if preservesSnapshot { headers = replacement; snapshotComplete = replacementComplete }
            refreshedAt = .now
        }
        replacement = []
        for subscriber in subscribers.values {
            if let error { subscriber.continuation.finish(throwing: error) }
            else {
                subscriber.continuation.yield(matches(subscriber, complete: snapshotComplete))
                subscriber.continuation.finish()
            }
        }
        subscribers.removeAll()
    }

    /// Starts only after the first authorized search. No timers or Mail launches
    /// are created merely because the app is installed.
    func enableBackgroundRefresh(interval: Duration = .seconds(60),
                                 isAvailable: @escaping @Sendable () async -> Bool) {
        guard !closed, backgroundRefresh == nil else { return }
        backgroundRefresh = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { return }
                let allowed = await isAvailable()
                guard !Task.isCancelled else { return }
                await self?.backgroundTick(allowed: allowed)
            }
        }
    }

    private func backgroundTick(allowed: Bool) {
        guard !closed else { return }
        guard allowed else { invalidate(); return }
        if refresh == nil { startRefresh() }
    }

    func stopBackgroundRefresh() {
        backgroundRefresh?.cancel(); backgroundRefresh = nil
    }

    func shutdown() {
        stopBackgroundRefresh()
        closed = true
        invalidate()
    }

    func invalidate() {
        generation = UUID()
        refresh?.cancel(); refresh = nil
        replacement = []; preservesSnapshot = false
        headers.removeAll(); refreshedAt = nil; snapshotComplete = false; lastPublished = nil
        for subscriber in subscribers.values { subscriber.continuation.finish(throwing: CancellationError()) }
        subscribers.removeAll()
    }
}
