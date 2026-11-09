import Foundation
import Combine
import BroccoliCore

/// Downloads dated rate tables independently of calculator queries and publishes their status.
@MainActor
final class CurrencyRateService: ObservableObject {
    private static let refreshAgeLimit: TimeInterval = 12 * 60 * 60
    private static let frankfurterURL = URL(string: "https://api.frankfurter.dev/v2/rates?base=usd")!
    private static let fawazahmedURL = URL(
        string: "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json"
    )!

    @Published private(set) var snapshot: CurrencyRateSnapshot?
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastError: String?
    @Published private(set) var downloadsEnabled = false

    private let store: CurrencyRateStore
    private let isEnabled: @MainActor () -> Bool
    private let onUpdate: @MainActor (CurrencyRateSnapshot?) -> Void
    private let session: URLSession
    private let fetchOverride: (@MainActor (Date) async -> CurrencyRateSnapshot?)?
    private let now: @MainActor () -> Date
    private let automaticRefreshInterval: TimeInterval
    private let retryInterval: TimeInterval
    private var loadTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var scheduledRefreshTask: Task<Void, Never>?
    private var hasLoadedCache = false
    private var lastAttempt: Date?
    private var generation = 0

    init(
        store: CurrencyRateStore,
        isEnabled: @escaping @MainActor () -> Bool,
        onUpdate: @escaping @MainActor (CurrencyRateSnapshot?) -> Void,
        fetchSnapshot: (@MainActor (Date) async -> CurrencyRateSnapshot?)? = nil,
        now: @escaping @MainActor () -> Date = { Date() },
        automaticRefreshInterval: TimeInterval = 60 * 60,
        retryInterval: TimeInterval = 15 * 60
    ) {
        self.store = store
        self.isEnabled = isEnabled
        self.onUpdate = onUpdate
        self.fetchOverride = fetchSnapshot
        self.now = now
        self.automaticRefreshInterval = max(0.01, automaticRefreshInterval)
        self.retryInterval = max(0.01, retryInterval)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 8
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    deinit {
        loadTask?.cancel()
        refreshTask?.cancel()
        scheduledRefreshTask?.cancel()
    }

    var statusTitle: String {
        if !downloadsEnabled { return "Downloads Off" }
        if isRefreshing { return "Updating Rates…" }
        if lastError != nil { return "Update Failed" }
        guard let snapshot else { return "Not Downloaded" }
        return snapshot.freshness(now: now()) == .current ? "Up to Date" : "Out of Date"
    }

    var statusDetail: String {
        let datedSource = snapshot.map { "Rates dated \($0.providerDate) from \($0.sourceName)." }
        if !downloadsEnabled { return "Turn on Currency Rates to download a rate table." }
        if let lastError { return [datedSource, lastError].compactMap { $0 }.joined(separator: " ") }
        if let datedSource { return datedSource }
        return isRefreshing ? "Downloading a rate table. Amounts stay on this Mac."
            : "No rate table is available yet."
    }

    func start() {
        downloadsEnabled = isEnabled()
        guard !hasLoadedCache else {
            refreshIfNeeded()
            return
        }
        guard loadTask == nil else { return }
        loadTask = Task { [weak self, store] in
            let cached = await store.load()
            guard !Task.isCancelled, let self else { return }
            self.snapshot = cached
            self.hasLoadedCache = true
            self.loadTask = nil
            self.downloadsEnabled = self.isEnabled()
            self.onUpdate(self.downloadsEnabled ? cached : nil)
            self.refreshIfNeeded()
        }
    }

    /// Preference changes take effect immediately, including cancelling an in-flight download.
    func preferencesDidChange() {
        let enabled = isEnabled()
        guard enabled != downloadsEnabled else { return }
        downloadsEnabled = enabled
        if enabled {
            lastAttempt = nil
            lastError = nil
            onUpdate(snapshot)
            refreshIfNeeded()
        } else {
            cancelRefresh()
            lastError = nil
            onUpdate(nil)
        }
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        cancelRefresh()
    }

    /// Also called on activation and wake; failed requests remain bounded by the retry delay.
    func refreshIfNeeded(force: Bool = false) {
        if downloadsEnabled != isEnabled() {
            preferencesDidChange()
            if !force { return }
        }
        guard downloadsEnabled else {
            cancelRefresh()
            return
        }
        guard hasLoadedCache else {
            start()
            return
        }
        guard refreshTask == nil else { return }
        let date = now()
        guard force || lastError != nil || needsRefresh(at: date) else {
            scheduleAutomaticRefresh()
            return
        }
        if !force, let lastAttempt, date.timeIntervalSince(lastAttempt) < retryInterval {
            scheduleAutomaticRefresh(after: retryInterval - date.timeIntervalSince(lastAttempt))
            return
        }

        scheduledRefreshTask?.cancel()
        scheduledRefreshTask = nil
        lastAttempt = date
        isRefreshing = true
        lastError = nil
        generation += 1
        let requestGeneration = generation
        refreshTask = Task { [weak self] in
            await self?.refresh(at: date, generation: requestGeneration)
        }
    }

    private func needsRefresh(at date: Date) -> Bool {
        guard let snapshot else { return true }
        return date.timeIntervalSince(snapshot.fetchedAt) > Self.refreshAgeLimit
            || snapshot.freshness(now: date) != .current
    }

    private func cancelRefresh() {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        scheduledRefreshTask?.cancel()
        scheduledRefreshTask = nil
        isRefreshing = false
    }

    private func scheduleAutomaticRefresh(after delay: TimeInterval? = nil) {
        scheduledRefreshTask?.cancel()
        guard downloadsEnabled else { return }
        let delay = delay ?? (lastError == nil ? automaticRefreshInterval : retryInterval)
        scheduledRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0.01, delay))) }
            catch { return }
            guard !Task.isCancelled, let self else { return }
            self.scheduledRefreshTask = nil
            self.refreshIfNeeded()
        }
    }

    private func refresh(at date: Date, generation requestGeneration: Int) async {
        defer {
            if generation == requestGeneration {
                isRefreshing = false
                refreshTask = nil
                scheduleAutomaticRefresh()
            }
        }
        let incoming: CurrencyRateSnapshot?
        if let fetchOverride { incoming = await fetchOverride(date) }
        else { incoming = await fetchSnapshot(at: date) }
        guard !Task.isCancelled, generation == requestGeneration, isEnabled() else { return }
        guard let incoming else {
            lastError = "Couldn’t download rates. Retrying automatically."
            return
        }
        guard let accepted = CurrencyRateDecoding.accepting(incoming, replacing: snapshot),
              snapshot.map({ incoming.providerDate >= $0.providerDate }) ?? true else {
            lastError = "The downloaded table could not replace the saved rates. Retrying automatically."
            return
        }
        await store.save(accepted)
        guard !Task.isCancelled, generation == requestGeneration, isEnabled() else { return }
        snapshot = accepted
        onUpdate(accepted)
    }

    private func fetchSnapshot(at date: Date) async -> CurrencyRateSnapshot? {
        if let data = await fetchData(from: Self.frankfurterURL),
           let snapshot = CurrencyRateDecoding.frankfurter(data, fetchedAt: date) {
            return snapshot
        }
        guard !Task.isCancelled else { return nil }
        if let data = await fetchData(from: Self.fawazahmedURL),
           let snapshot = CurrencyRateDecoding.fawazahmed(data, fetchedAt: date) {
            return snapshot
        }
        return nil
    }

    private func fetchData(from url: URL) async -> Data? {
        do {
            let (data, response) = try await session.data(from: url)
            guard let response = response as? HTTPURLResponse,
                  (200..<300).contains(response.statusCode) else { return nil }
            return data
        } catch {
            return nil
        }
    }
}
