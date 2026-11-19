@preconcurrency import AppKit
import BroccoliCore
import Foundation
import OSLog

final class SearchCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

struct DisruptiveActionConfirmation: Equatable, Sendable {
    private(set) var id: String?
    private(set) var expiresAt: Date?

    mutating func needsConfirmation(
        for actionID: String,
        now: Date = Date(),
        timeout: TimeInterval = 5
    ) -> Bool {
        if id == actionID, let expiresAt, expiresAt > now {
            cancel()
            return false
        }
        id = actionID
        expiresAt = now.addingTimeInterval(timeout)
        return true
    }

    mutating func cancel() {
        id = nil
        expiresAt = nil
    }
}

enum AutomationPreflightDecision: Equatable, Sendable {
    case proceed
    case recoverDenied
    case unavailable

    /// Not-requested proceeds without a Broccoli dialog. macOS reports that state whenever
    /// System Events is not running, even after consent, and macOS asks on genuine first use.
    static func resolve(_ state: AutomationPermissionState) -> Self {
        switch state {
        case .allowed, .notRequested, .checking, .unknown:
            .proceed
        case .denied:
            .recoverDenied
        case .targetUnavailable:
            .unavailable
        }
    }
}

enum LauncherToggleDecision: Equatable, Sendable {
    case present
    case dismiss

    static func resolve(
        panelIsVisible: Bool,
        panelIsKey: Bool
    ) -> Self {
        panelIsVisible && panelIsKey ? .dismiss : .present
    }
}

/// What the main launcher presents when a visible query matches nothing.
enum LauncherNoMatchPresentation: Equatable, Sendable {
    /// “No results” beside the query, presented like an inline calculator answer.
    case inlineStatus
    /// A selectable web search for the query.
    case webSearch(query: String, engine: WebSearchEngine)
    /// A number is still being typed, so neither “No results” nor a web search is offered.
    case stillTyping
}

/// Holds the source results for one ordinary query while file metadata arrives.
struct LauncherMainSearchMatches {
    static let fileLimit = 20
    static let clipboardLimit = 10

    let catalog: [RankedResult]
    let noMatch: LauncherNoMatchPresentation
    var awaitingFiles: Bool
    var allowsFallback = false
    var files: [RankedResult] = []
    var clipboard: [RankedResult] = []
    var hasLocalMatches: Bool { !catalog.isEmpty || !clipboard.isEmpty }

    mutating func finishFiles(_ outcome: FileSearchOutcome, finished: Bool = true) {
        guard awaitingFiles else { return }
        files = outcome.items.prefix(Self.fileLimit).enumerated().map { index, item in
            RankedResult(entry: item.searchEntry, score: 1_000 - index)
        }
        awaitingFiles = !finished
    }

    var results: [RankedResult] {
        let clipboard = clipboard.prefix(Self.clipboardLimit)
        let fileSlots = files.count
        let catalogLimit = LauncherSearchLimits.resultSetCap - fileSlots - clipboard.count
        if !catalog.isEmpty, files.isEmpty, clipboard.isEmpty {
            return catalog.count <= catalogLimit ? catalog : Array(catalog.prefix(catalogLimit))
        }
        if !files.isEmpty || !clipboard.isEmpty {
            return Array(catalog.prefix(catalogLimit)) + files + clipboard
        }
        return LauncherMainSearchResultComposer.compose(
            catalogResults: [], calculatorEvaluation: .notExpression,
            hasVisibleQuery: !awaitingFiles || allowsFallback, noMatch: noMatch,
            limit: LauncherSearchLimits.resultSetCap
        )
    }
}

/// Resolves the main launcher's mutually exclusive search states. A calculator expression is
/// not also a catalog query: presenting both at once produces irrelevant matches such as the
/// System Settings term “802.1X” for `1+1` and leaves selection semantics ambiguous.
enum LauncherMainSearchResultComposer {
    static func compose(
        catalogResults: [RankedResult],
        calculatorEvaluation: CalculatorEvaluation,
        hasVisibleQuery: Bool,
        noMatch: LauncherNoMatchPresentation,
        limit: Int
    ) -> [RankedResult] {
        let resolved: [RankedResult]
        switch calculatorEvaluation {
        case .value(let calculation):
            resolved = calculatorRows(calculation)
        case .choices(let options):
            resolved = options.enumerated().map { index, option in
                RankedResult(
                    entry: SearchEntry(
                        id: "calculator:choice:\(index)",
                        kind: .calculator,
                        title: option.displayText,
                        subtitle: index == 0 ? "Which did you mean?" : (option.context ?? ""),
                        iconKey: "calculator",
                        target: .calculator(result: option.copyText, patternKey: option.patternKey)
                    ),
                    score: Int.max - index
                )
            }
        case .hint(let message):
            resolved = hasVisibleQuery ? [statusResult(
                id: "status:calculator-hint",
                title: message,
                subtitle: "Calculator",
                iconKey: "calculator"
            )] : []
        case .unavailable(let message):
            resolved = hasVisibleQuery ? [statusResult(
                id: "status:calculator-unavailable",
                title: message,
                subtitle: "Calculator",
                iconKey: "calculator"
            )] : []
        case .incomplete:
            resolved = hasVisibleQuery ? [statusResult(
                id: "status:calculator-incomplete",
                title: "Continue typing",
                subtitle: "Complete the expression to calculate",
                iconKey: "calculator"
            )] : []
        case .invalid:
            // Once the calculator has claimed a query, an invalid expression must not fall
            // through to fuzzy catalog matching. Show a deterministic status row instead.
            resolved = hasVisibleQuery ? noMatchResults(noMatch) : []
        case .notExpression:
            resolved = catalogResults.isEmpty && hasVisibleQuery
                ? noMatchResults(noMatch)
                : catalogResults
        }
        return Array(resolved.prefix(max(0, limit)))
    }

    /// The panel places this canonical answer inline when it fits, or in a selectable
    /// result row when the query and answer need more room.
    private static func calculatorRows(_ calculation: CalculatorResult) -> [RankedResult] {
        [RankedResult(
            entry: SearchEntry(
                id: "calculator:answer",
                kind: .calculator,
                title: calculation.displayText,
                subtitle: "Calculator · Return to copy",
                iconKey: "calculator",
                target: .calculator(result: calculation.copyText, patternKey: calculation.patternKey)
            ),
            score: Int.max
        )]
    }

    private static func noMatchResults(_ noMatch: LauncherNoMatchPresentation) -> [RankedResult] {
        switch noMatch {
        case .stillTyping:
            return []
        case .inlineStatus:
            return [noResultsResult]
        case .webSearch(let query, let engine):
            guard let entry = WebSearch.entry(for: query, engine: engine) else { return [noResultsResult] }
            return [RankedResult(entry: entry, score: 0)]
        }
    }

    private static var noResultsResult: RankedResult {
        statusResult(
            id: "status:no-results",
            title: "No results",
            subtitle: "Try a different search",
            iconKey: "status:no-results"
        )
    }

    private static func statusResult(
        id: String,
        title: String,
        subtitle: String,
        iconKey: String
    ) -> RankedResult {
        RankedResult(
            entry: SearchEntry(
                id: id,
                kind: .status,
                title: title,
                subtitle: subtitle,
                iconKey: iconKey,
                target: .none
            ),
            score: 0
        )
    }
}

/// Temporarily removes ordinary Broccoli windows from the active window stack while the
/// launcher panel is presented. Activating the process otherwise raises Settings alongside the
/// launcher, which is unlike the reference interface and also obscures the user's previous application.
@MainActor
final class LauncherWindowVisibilitySession {
    enum RestorationOrdering {
        /// Reconstruct the Broccoli window stack after an ordinary launcher dismissal.
        case original
        /// Make the windows visible again without putting them above the application that the
        /// launcher just opened. This is expected external-launch behavior.
        case behindForegroundApplication
    }

    private var suppressedWindows: [NSWindow] = []

    var suppressedWindowCount: Int { suppressedWindows.count }

    func suppress(
        windows: [NSWindow],
        excluding launcherWindow: NSWindow,
        preserving foregroundWindow: NSWindow? = nil
    ) {
        // A presentation should always finish before another begins. Recover defensively if an
        // AppKit ordering race left a prior snapshot behind.
        restore()
        suppressedWindows = windows.filter { window in
            window !== launcherWindow
                && window !== foregroundWindow
                && window.isVisible
                && !window.isMiniaturized
                && window.sheetParent == nil
        }
        for window in suppressedWindows {
            window.orderOut(nil)
        }
    }

    func restore(ordering: RestorationOrdering = .original) {
        let windows = suppressedWindows
        suppressedWindows.removeAll(keepingCapacity: true)
        switch ordering {
        case .original:
            // NSApplication.orderedWindows is front-to-back. Replaying it in reverse preserves
            // the original top-level ordering without activating Broccoli by itself.
            for window in windows.reversed() where !window.isVisible {
                window.orderFront(nil)
            }
        case .behindForegroundApplication:
            // `orderFront` can place Settings above a target whose activation is still settling
            // (notably Screenshot, which behaves like a utility rather than a normal app).
            // `orderBack` restores Mission Control presence while keeping the user's target—or
            // their previous app for background utilities—visually in front.
            for window in windows where !window.isVisible {
                window.orderBack(nil)
            }
        }
    }
}

@MainActor
final class LauncherCoordinator {
    private var systemIsDarkMode: Bool {
        environmentProvider().resolvedAppearance == .dark
    }

    private let environmentProvider: @MainActor () -> LauncherAppearanceEnvironment
    private let panel: LauncherPanelController
    private let preferences: AppPreferences
    private let usageStore: UsageStore
    private let diagnosticsStore: DiagnosticsStore
    private let actionExecutor: ActionExecutor
    private let windowManager: WindowManager
    private let searchEngine = SearchEngine()
    private let calculatorEngine = CalculatorEngine()
    private let searchQueue = DispatchQueue(
        label: "dev.gauravpandey.broccoli.search",
        qos: .userInteractive
    )
    private let fileSearchService = FileSearchService()
    private let modeController = LauncherModeController()
    private let windowVisibilitySession = LauncherWindowVisibilitySession()
    private var clipboardMonitor: ClipboardMonitor?
    private var clipboardArtworkProvider: ClipboardArtworkProvider?
    private let signposter = OSSignposter(
        subsystem: "dev.gauravpandey.broccoli",
        category: "Performance"
    )
    var onSearchSnapshotChanged: ((SearchSnapshot) -> Void)? {
        didSet { onSearchSnapshotChanged?(snapshot) }
    }
    private var snapshot = SearchSnapshot.empty
    private var snapshotIsDarkMode = false
    private var applications: [CachedApplication] = []
    private var systemSettings: [SearchEntry] = []
    private var usage: [String: UsageRecord] = [:]
    private var currencyRates: CurrencyRateSnapshot?
    private var lastCalculatorAnswer: Double?
    private var interpretationTask: Task<Void, Never>?
    private var mainSearchMatches: LauncherMainSearchMatches?
    private var mainSearchFallbackTask: Task<Void, Never>?
    private var mainSearchShrinkTask: Task<Void, Never>?
    private var deferredSearchStartedAt: ContinuousClock.Instant?
    /// The main search's complete result set, before the category filter narrows it.
    private var displayedResults: [RankedResult] = []
    private var categoryFilter = LauncherCategoryFilter()
    private var queryGeneration = 0
    /// Liquid Glass paints the accent band only after an arrow or a row click.
    /// A new query or category list clears it, so the automatic first row stays neutral.
    private var userDirectedSelection = false
    private var selectionColorQuery: String?
    /// An arrow during an in-flight query must not leave that query's first row accented.
    private var resetAccentWhenResultsArrive = false
    private var appSearchTask: Task<Void, Never>?
    private var appSearchTimeoutTask: Task<Void, Never>?
    private var mailResultsPending = false
    private var appSearchDisplayedItems: [AppSearchItem] = []
    private var retainedMailProvider: (scope: AppSearchScope, provider: ScriptAppSearchProvider)?
    private var appSearchProvider: (any AppSearchProvider)?
    private var appSearchParentQuery = ""
    private var appSearchParentSelection: String?
    private var restoredAppSelection: String?
    private var searchCancellationToken: SearchCancellationToken?
    private var snapshotBuildGeneration = 0
    private var snapshotBuildTask: Task<Void, Never>?
    private var nativeIconAppearance: UUID
    private var nativeIconWarmupTask: Task<Void, Never>?
    private var previousApplication: NSRunningApplication?
    private weak var previousKeyWindow: NSWindow?
    private weak var previousFirstResponder: NSResponder?
    private var windowActionTask: Task<Void, Never>?
    /// External launches activate asynchronously. Keep Settings suppressed until the target
    /// application is frontmost so restoring its visibility cannot steal focus from the app
    /// the user just opened through Broccoli.
    private var defersSuppressedWindowRestoration = false
    private var confirmation = DisruptiveActionConfirmation()
    private var appliedAppearance: LauncherAppearancePreferences
    private var appliedSearchConfiguration: SearchConfiguration
    private var appliedClipboardPreferences: ClipboardPreferences

    var onRefreshCatalog: (() -> Void)?
    var onOpenPreferences: ((PreferencesSection) -> Void)?
    var onResolveWindowTarget: ((NSRunningApplication?) -> pid_t?)?
    var onPlaceOwnWindow: ((WindowAction) -> Bool)?

    init(
        panel: LauncherPanelController,
        preferences: AppPreferences,
        usageStore: UsageStore,
        diagnosticsStore: DiagnosticsStore,
        windowManager: WindowManager,
        clipboardMonitor: ClipboardMonitor? = nil,
        environmentProvider: @escaping @MainActor () -> LauncherAppearanceEnvironment = { .current }
    ) {
        self.environmentProvider = environmentProvider
        nativeIconAppearance = environmentProvider().nativeIconAppearance
        self.panel = panel
        self.preferences = preferences
        self.usageStore = usageStore
        self.diagnosticsStore = diagnosticsStore
        actionExecutor = ActionExecutor(windowManager: windowManager)
        self.windowManager = windowManager
        self.clipboardMonitor = clipboardMonitor
        appliedAppearance = preferences.appearance
        appliedSearchConfiguration = SearchConfiguration(preferences: preferences)
        appliedClipboardPreferences = preferences.clipboard
        panel.onQueryChanged = { [weak self] query in self?.search(query) }
        panel.onEnterAppSearch = { [weak self] scope in self?.enterAppSearch(scope) }
        panel.onExecute = { [weak self] result in self?.execute(result) }
        panel.onPrepareResultInteraction = { [weak self] in self?.flushDeferredMainSearch() }
        panel.onChangeFileTypes = { [weak self] usesAllTypes in self?.changeFileTypes(usesAllTypes) }
        panel.onDidHide = { [weak self] in
            guard let self else { return }
            self.cancelSearchWork()
            if case .appSearch = self.modeController.mode {
                self.panel.discardAppSearchContent()
                self.modeController.reset()
                self.releaseAppSearchProvider()
                self.appSearchProvider = nil
                self.appSearchDisplayedItems = []
                self.appSearchParentQuery = ""
                self.appSearchParentSelection = nil
            }
            self.cancelConfirmation()
            guard !self.defersSuppressedWindowRestoration else { return }
            let returnsToExternalApp = self.previousApplication.map {
                $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
            } ?? false
            self.windowVisibilitySession.restore(ordering: returnsToExternalApp
                ? .behindForegroundApplication : .original)
        }
        panel.onDismiss = { [weak self] in self?.restorePreviousApplication(activateAllWindows: false) }
        panel.onCancel = { [weak self] in self?.cancelOrDismiss() }
        panel.onEscape = { [weak self] in self?.escape() }
        panel.onCategorySelected = { [weak self] category in self?.toggleCategory(category) }
        panel.onCycleCategory = { [weak self] forward in self?.cycleCategory(forward: forward) }
        panel.onReveal = { [weak self] result in self?.reveal(result) }
        panel.onPreferences = { [weak self] in
            self?.panel.dismiss(notify: false)
            self?.onOpenPreferences?(.general)
        }
        panel.onSelectionChanged = { [weak self] in self?.cancelConfirmation() }
        panel.selectionUsesAccentBand = { [weak self] in self?.userDirectedSelection ?? false }
        panel.onUserDirectedSelection = { [weak self] in self?.userDirectedSelection = true }
        panel.onOriginCommitted = { [weak self] originX, originY in
            guard let self else { return }
            var appearance = self.preferences.appearance
            appearance.originX = originX
            appearance.originY = originY
            appearance.sanitize()
            self.appliedAppearance = appearance
            self.preferences.appearance = appearance
        }
        panel.applyAppearance(preferences.appearance)
        snapshotIsDarkMode = systemIsDarkMode
        snapshot = SearchSnapshot(entries:
            ActionRegistry.searchEntries(
                    actionsEnabled: preferences.actionsEnabled,
                    enabledActionIDs: preferences.enabledActionIDs,
                    isDarkMode: snapshotIsDarkMode
                )
                + appliedSearchConfiguration.snapshotInputs.windowEntries
                + [Self.clipboardCommand]
        )
        attachClipboardMonitor(clipboardMonitor)
        Task {
            usage = await usageStore.load()
            await diagnosticsStore.load()
        }
    }

    func setApplications(_ applications: [CachedApplication]) {
        guard applications != self.applications else { return }
        self.applications = applications
        scheduleSnapshotRebuild(prewarmIcons: true)
    }

    func setSystemSettings(_ entries: [SearchEntry]) {
        guard entries != systemSettings else { return }
        systemSettings = entries
        // One icon exists per Settings pane, but the catalog also carries a searchable row
        // for every term inside each pane. Warming the panes alone keeps launch from mapping
        // hundreds of duplicate icon requests on the main thread.
        panel.prepareIcons(
            for: entries.filter { $0.id == $0.iconKey },
            resolveNativeSettings: true
        )
        scheduleSnapshotRebuild(prewarmIcons: false)
    }

    func togglePanel() {
        let toggleDecision = LauncherToggleDecision.resolve(
            panelIsVisible: panel.isVisible,
            panelIsKey: panel.isKeyWindow
        )
        if toggleDecision == .dismiss {
            panel.dismiss()
            return
        }
        NativeIconAppearance.shared.refresh()
        // A panel can remain nominally visible after losing key status during an AppKit
        // ordering transition. Treat that as stale presentation state: close it
        // without reactivating its old owner, then make this hotkey press a fresh presentation.
        if panel.isVisible {
            panel.dismiss(notify: false)
            clearPreviousFocusState()
        }
        let state = signposter.beginInterval("HotKeyToPanel")
        let start = ContinuousClock.now
        previousApplication = NSWorkspace.shared.frontmostApplication
        previousKeyWindow = NSApp.keyWindow
        previousFirstResponder = previousKeyWindow?.firstResponder
        let foregroundBroccoliWindow: NSWindow? = if previousApplication?.bundleIdentifier
            == Bundle.main.bundleIdentifier {
            previousKeyWindow
        } else {
            nil
        }
        windowVisibilitySession.suppress(
            windows: NSApp.orderedWindows,
            excluding: panel.visibilityIsolationWindow,
            preserving: foregroundBroccoliWindow
        )
        modeController.reset()
        categoryFilter.reset()
        panel.setMode(.main)
        panel.show(on: activeScreen())
        signposter.endInterval("HotKeyToPanel", state)
        recordDuration(from: start, metric: .hotKeyToPanel)
    }

    func updatePreferences() {
        var shouldRefreshVisibleSearch = false

        if appliedAppearance != preferences.appearance {
            updateAppearance(preferences.appearance)
        }

        let searchConfiguration = SearchConfiguration(preferences: preferences)
        if appliedSearchConfiguration != searchConfiguration {
            let snapshotChanged = appliedSearchConfiguration.snapshotInputs != searchConfiguration.snapshotInputs
            appliedSearchConfiguration = searchConfiguration
            if snapshotChanged { scheduleSnapshotRebuild(prewarmIcons: false) }
            shouldRefreshVisibleSearch = true
        }

        if appliedClipboardPreferences != preferences.clipboard {
            appliedClipboardPreferences = preferences.clipboard
            clipboardMonitor?.update(preferences: preferences.clipboard)
            shouldRefreshVisibleSearch = true
        }

        if preferences.disabledAppSearchProviders.contains("mail"), let retained = retainedMailProvider {
            retainedMailProvider = nil
            Task { await retained.provider.invalidate() }
        }
        if case .appSearch(let scope, _) = modeController.mode {
            releaseAppSearchProvider()
            if scope.providerID == "mail" { appSearchProvider = mailProvider(for: scope) }
            if scope.providerID == "notes" { appSearchProvider = ScriptAppSearchProvider(scope: scope) }
            if ["contacts", "calendar", "reminders"].contains(scope.providerID) {
                appSearchProvider = NativeAppSearchProvider(scope: scope, calendarYears: preferences.calendarSearchYears)
            }
            shouldRefreshVisibleSearch = true
        }
        if shouldRefreshVisibleSearch, panel.isVisible { search(panel.query) }
    }

    func updateAppearance(_ appearance: LauncherAppearancePreferences) {
        guard appliedAppearance != appearance else { return }
        appliedAppearance = appearance
        panel.applyAppearance(appearance)
    }

    func refreshAppearanceForSystemChange() {
        // System/contrast/transparency state can change while the persisted preference value
        // remains identical, so this is the one path that deliberately forces a restyle.
        panel.applyAppearance(preferences.appearance, force: true)
        let nextNativeIconAppearance = environmentProvider().nativeIconAppearance
        if nativeIconAppearance != nextNativeIconAppearance {
            nativeIconAppearance = nextNativeIconAppearance
            nativeIconWarmupTask?.cancel()
            // A new native style makes the catalog's warmed bitmaps cold even when Aqua
            // stays unchanged. Queue the existing bounded warmup before the next query;
            // keep the old artwork available while its replacement resolves off-thread.
            nativeIconWarmupTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard !Task.isCancelled, let self else { return }
                self.panel.prepareIcons(for: self.snapshot.entries.filter {
                    $0.kind == .application || ($0.kind == .systemSetting && $0.id == $0.iconKey)
                })
                self.nativeIconWarmupTask = nil
            }
        }
        // Styling and indexed action wording have separate lifecycles. Accessibility-only
        // updates need no catalog rebuild; a Light/Dark change must refresh both paths.
        guard snapshotIsDarkMode != systemIsDarkMode else { return }
        scheduleSnapshotRebuild(prewarmIcons: false)
        if panel.isVisible { search(panel.query) }
    }

    func setClipboardMonitor(_ monitor: ClipboardMonitor?) {
        clipboardMonitor?.onChange = nil
        clipboardMonitor?.stop()
        clipboardMonitor = monitor
        attachClipboardMonitor(monitor)
        monitor?.update(preferences: preferences.clipboard)
        if panel.isVisible { search(panel.query) }
    }

    func clearUsage() {
        usage = [:]
        Task { await usageStore.clear() }
        if panel.isVisible { search(panel.query) }
    }

    func refreshRunningApplications(bundleIdentifier: String? = nil) {
        if let bundleIdentifier,
           !applications.contains(where: { $0.bundleIdentifier == bundleIdentifier }) {
            return
        }
        scheduleSnapshotRebuild(prewarmIcons: false)
    }

    private func scheduleSnapshotRebuild(prewarmIcons: Bool) {
        snapshotBuildGeneration += 1
        let generation = snapshotBuildGeneration
        let applications = applications
        let systemSettings = systemSettings
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let enabledActionIDs = preferences.enabledActionIDs
        let applicationsEnabled = preferences.applicationsEnabled
        let settingsEnabled = preferences.settingsEnabled
        let actionsEnabled = preferences.actionsEnabled
        let windowEntries = SearchConfiguration(preferences: preferences).snapshotInputs.windowEntries
        let isDarkMode = systemIsDarkMode
        snapshotIsDarkMode = isDarkMode
        let clipboardCommand = Self.clipboardCommand
        snapshotBuildTask?.cancel()
        snapshotBuildTask = Task.detached(priority: .utility) { [weak self] in
            let appEntries: [SearchEntry] = applicationsEnabled ? applications.map { cached -> SearchEntry in
                var entry = cached.searchEntry
                entry.isRunning = cached.bundleIdentifier.map(runningIDs.contains) ?? false
                return entry
            } : []
            guard !Task.isCancelled else { return }
            let nextSnapshot = SearchSnapshot(
                entries: appEntries
                    + (settingsEnabled ? systemSettings : [])
                    + ActionRegistry.searchEntries(
                        actionsEnabled: actionsEnabled,
                        enabledActionIDs: enabledActionIDs,
                        isDarkMode: isDarkMode
                    )
                    + windowEntries
                    + [clipboardCommand]
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, generation == self.snapshotBuildGeneration else { return }
                self.snapshot = nextSnapshot
                self.onSearchSnapshotChanged?(nextSnapshot)
                if prewarmIcons { self.panel.prepareIcons(for: appEntries) }
                if self.panel.isVisible { self.search(self.panel.query) }
            }
        }
    }

    private func cancelSearchWork() {
        mailResultsPending = false
        appSearchTask?.cancel()
        appSearchTimeoutTask?.cancel()
        searchCancellationToken?.cancel()
        interpretationTask?.cancel()
        mainSearchFallbackTask?.cancel()
        clearDeferredMainSearch()
        mainSearchMatches = nil
        fileSearchService.cancel()
        queryGeneration += 1
    }

    private func search(_ query: String) {
        cancelConfirmation()
        if query != selectionColorQuery {
            selectionColorQuery = query
            resetAccentWhenResultsArrive = true
            clearUserDirectedSelection()
        }
        cancelSearchWork()
        let cancellationToken = SearchCancellationToken()
        searchCancellationToken = cancellationToken
        let generation = queryGeneration

        switch modeController.mode {
        case .appSearch(let scope, _):
            _ = modeController.update(query: query, fileSearchEnabled: preferences.fileSearch.enabled)
            searchApp(scope, query: query, generation: generation)
            return
        case .clipboard:
            _ = modeController.update(query: query, fileSearchEnabled: preferences.fileSearch.enabled)
            searchClipboard(query)
            return
        case .fileSearch:
            _ = modeController.update(query: query, fileSearchEnabled: preferences.fileSearch.enabled)
            searchFiles(query, generation: generation, showsLoadingState: false)
            return
        case .main:
            break
        }

        if preferences.fileSearch.enabled, let fileQuery = LauncherModeController.fileQuery(from: query) {
            categoryFilter.reset()
            let nextMode = modeController.update(query: query, fileSearchEnabled: true)
            panel.setMode(nextMode, initialQuery: fileQuery)
            searchFiles(fileQuery, generation: generation, showsLoadingState: true)
            return
        }

        let snapshot = snapshot
        let usage = usage
        let searchPreferences = preferences.searchPreferences
        let calculatorPreferences = preferences.calculator
        let calculatorContext = makeCalculatorContext()
        let resultLimit = LauncherSearchLimits.resultSetCap
        let hasVisibleQuery = !SearchNormalizer.normalize(query).isEmpty
        let noMatch: LauncherNoMatchPresentation = if WebSearch.isCalculationInProgress(query) {
            .stillTyping
        } else if preferences.webSearchEngine == .off {
            .inlineStatus
        } else {
            .webSearch(query: query, engine: preferences.webSearchEngine)
        }
        let state = signposter.beginInterval("QueryToResults")
        let start = ContinuousClock.now
        searchQueue.async { [weak self, searchEngine, calculatorEngine] in
            guard !cancellationToken.isCancelled else {
                Task { @MainActor [weak self] in
                    self?.signposter.endInterval("QueryToResults", state)
                }
                return
            }
            let calculatorEvaluation: CalculatorEvaluation = calculatorPreferences.enabled
                ? calculatorEngine.classify(query, context: calculatorContext)
                : .notExpression
            // Calculator classification is substantially cheaper than a 10,000-entry search
            // and decides whether catalog matching is semantically applicable at all.
            let catalogResults: [RankedResult] = if calculatorEvaluation == .notExpression {
                searchEngine.search(
                    query: query,
                    snapshot: snapshot,
                    usage: usage,
                    preferences: searchPreferences,
                    limit: resultLimit,
                    isCancelled: { cancellationToken.isCancelled }
                )
            } else {
                []
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.signposter.endInterval("QueryToResults", state)
                guard !cancellationToken.isCancelled,
                      generation == self.queryGeneration else { return }
                let catalog = ActionRegistry.resolvingSystemAppearance(
                    in: catalogResults, isDarkMode: self.systemIsDarkMode
                )
                if hasVisibleQuery, calculatorEvaluation == .notExpression {
                    self.startMainSearchMatches(catalog: catalog, noMatch: noMatch, query: query,
                                                generation: generation, startedAt: start)
                } else {
                    let results = LauncherMainSearchResultComposer.compose(
                        catalogResults: catalog, calculatorEvaluation: calculatorEvaluation,
                        hasVisibleQuery: hasVisibleQuery, noMatch: noMatch, limit: resultLimit
                    )
                    self.publishMainResults(results, query: query)
                    self.recordDuration(from: start, metric: .queryToResults)
                }
                self.scheduleInterpretation(query: query, generation: generation, evaluation: calculatorEvaluation)
            }
        }
    }

    private func startMainSearchMatches(
        catalog: [RankedResult],
        noMatch: LauncherNoMatchPresentation,
        query: String,
        generation: Int,
        startedAt: ContinuousClock.Instant
    ) {
        let filePreferences = preferences.fileSearch
        let searchesFiles = preferences.appearance.includesFilesInMainSearch && filePreferences.enabled
        let matches = LauncherMainSearchMatches(
            catalog: catalog, noMatch: noMatch, awaitingFiles: searchesFiles, clipboard: mainClipboardResults(query)
        )
        mainSearchMatches = matches
        if searchesFiles, categoryFilter.active == nil, panel.mainResultsWouldShrink(matches.results) {
            deferredSearchStartedAt = startedAt
            mainSearchShrinkTask = Task { [weak self] in
                do {
                    try await Task.sleep(
                        until: startedAt.advanced(by: LauncherMotionMetrics.mainSearchShrinkWait),
                        clock: .continuous
                    )
                } catch {
                    return
                }
                guard let self, generation == self.queryGeneration else { return }
                self.flushDeferredMainSearch()
            }
        } else {
            publishMainResults(matches.results, query: query, resizePolicy: .ordinarySearch)
            recordDuration(from: startedAt, metric: .queryToResults)
        }
        guard searchesFiles else { return }

        mainSearchFallbackTask = Task { [weak self] in
            do {
                try await Task.sleep(
                    until: startedAt.advanced(by: .seconds(LauncherMotionMetrics.mainSearchFileWait)),
                    clock: .continuous
                )
            } catch {
                return
            }
            guard let self, generation == self.queryGeneration, var matches = self.mainSearchMatches else { return }
            guard !matches.awaitingFiles else { return }
            matches.allowsFallback = true
            self.updateMainSearchMatches(matches, query: query)
        }
        fileSearchService.configure(filePreferences)
        fileSearchService.searchUpdates(query: query, generation: generation,
                                        limit: LauncherMainSearchMatches.fileLimit,
                                        kind: .ordinary) { [weak self] generation, outcome, finished in
            guard let self, generation == self.queryGeneration,
                  self.preferences.appearance.includesFilesInMainSearch,
                  self.preferences.fileSearch == filePreferences,
                  var matches = self.mainSearchMatches, matches.awaitingFiles else { return }
            self.mainSearchFallbackTask?.cancel()
            matches.finishFiles(outcome, finished: finished)
            self.updateMainSearchMatches(matches, query: query)
        }
    }

    private func updateMainSearchMatches(_ matches: LauncherMainSearchMatches, query: String) {
        mainSearchMatches = matches
        if let startedAt = deferredSearchStartedAt {
            guard !matches.awaitingFiles || !matches.files.isEmpty else { return }
            clearDeferredMainSearch()
            publishMainResults(matches.results, query: query, resizePolicy: .ordinarySearch)
            recordDuration(from: startedAt, metric: .queryToResults)
            return
        }
        let results = matches.results
        if results != displayedResults {
            publishMainResults(results, query: query, resizePolicy: .ordinarySearch)
        }
    }

    private func clearDeferredMainSearch() {
        mainSearchShrinkTask?.cancel()
        mainSearchShrinkTask = nil
        deferredSearchStartedAt = nil
    }

    private func flushDeferredMainSearch() {
        guard let startedAt = deferredSearchStartedAt, let matches = mainSearchMatches else { return }
        clearDeferredMainSearch()
        // Publish local results after the short resize wait, but keep the metadata
        // query alive so indexed matches can join the same query when ready.
        mainSearchMatches = matches
        publishMainResults(matches.results, query: panel.query, resizePolicy: .ordinarySearch)
        recordDuration(from: startedAt, metric: .queryToResults)
    }

    private func publishMainResults(
        _ results: [RankedResult], query: String, resizePolicy: LauncherResultResizePolicy = .standard
    ) {
        displayedResults = results
        rememberCalculatorAnswer(in: results)
        clearAccentForArrivingResults(results)
        presentMainResults(query: query, preservingSelection: true, resizePolicy: resizePolicy)
    }

    private func execute(_ result: RankedResult) {
        // Rows from the preceding query can remain visible during the Mail lookup.
        guard !mailResultsPending else { return }
        if recoverAppSearch(result) { return }
        if recoverFileSearchAccess(result) { return }
        let dispatchState = signposter.beginInterval("ReturnToDispatch")
        let dispatchStart = ContinuousClock.now

        if case .action(let id) = result.entry.target,
           let definition = ActionRegistry.definition(id: id),
           definition.risk == .disruptive,
           confirmation.needsConfirmation(for: id) {
            panel.showConfirmation(for: result.entry.id)
            scheduleConfirmationExpiry(id: id)
            signposter.endInterval("ReturnToDispatch", dispatchState)
            recordDuration(from: dispatchStart, metric: .returnToDispatch)
            return
        }

        confirmation.cancel()
        if result.entry.kind == .application
            || result.entry.kind == .systemSetting
            || result.entry.kind == .action {
            recordSelection(result.entry.id)
        }

        switch result.entry.target {
        case .application(let path, let bundleIdentifier):
            dismissForExternalDispatch()
            launchApplication(path: path, bundleIdentifier: bundleIdentifier)
        case .setting(let route):
            dismissForExternalDispatch()
            openSetting(route: route)
        case .action(let id):
            dispatchAction(id: id)
        case .file(let path, _):
            dismissForExternalDispatch()
            _ = NSWorkspace.shared.open(URL(fileURLWithPath: path))
            finishExternalDispatchAfterActivation()
        case .webSearch(let url):
            dismissForExternalDispatch()
            _ = NSWorkspace.shared.open(url)
            finishExternalDispatchAfterActivation()
        case .calculator(let result, let patternKey):
            if let patternKey {
                rememberCalculatorChoice(patternKey)
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(result, forType: .string)
            panel.dismiss()
        case .clipboardCommand:
            guard preferences.clipboard.enabled, clipboardMonitor != nil else {
                panel.dismiss(notify: false)
                onOpenPreferences?(.clipboard)
                break
            }
            cancelSearchWork()
            modeController.enterClipboard()
            categoryFilter.reset()
            panel.setMode(modeController.mode)
            clearUserDirectedSelection()
            searchClipboard("")
        case .clipboardItem(let id):
            guard modeController.mode != .main || preferences.appearance.includesClipboardInMainSearch else { break }
            clipboardMonitor?.restore(id: id) { [weak self] succeeded in
                if succeeded { self?.panel.dismiss() }
            }
        case .appContent(let providerID, let itemID):
            guard case .appSearch(let scope, _) = modeController.mode,
                  scope.providerID == providerID, let provider = appSearchProvider else { break }
            appSearchTask?.cancel()
            let generation = queryGeneration
            appSearchTask = Task { [weak self] in
                do {
                    try await provider.open(itemID)
                    guard let self, !Task.isCancelled, generation == self.queryGeneration else { return }
                    self.dismissForExternalDispatch()
                    self.finishExternalDispatchAfterActivation()
                } catch {
                    guard let self, !Task.isCancelled, generation == self.queryGeneration else { return }
                    if error as? AppSearchError == .permissionDenied {
                        self.showAppSearchStatus("Allow access in System Settings…", action: "permissions")
                    } else {
                        self.showAppSearchStatus("Could not open this item", detail: "The item may have moved. Search again to refresh the results.")
                    }
                }
            }
        case .none:
            break
        }

        signposter.endInterval("ReturnToDispatch", dispatchState)
        recordDuration(from: dispatchStart, metric: .returnToDispatch)
    }

    private func dispatchAction(id: String) {
        switch id {
        case "catalog.refresh":
            panel.dismiss()
            onRefreshCatalog?()
            return
        case "broccoli.preferences":
            panel.dismiss(notify: false)
            onOpenPreferences?(.general)
            return
        case "broccoli.quit":
            NSApp.terminate(nil)
            return
        default:
            break
        }

        if let request = windowManager.request(forActionID: id) {
            executeWindowRequest(request)
            return
        }
        guard let definition = ActionRegistry.definition(id: id) else {
            executeAction(id: id, automationRelated: false)
            return
        }
        guard definition.permission == .automation else {
            executeAction(id: id, automationRelated: false)
            return
        }

        Task {
            let permission = await AutomationPermissionChecker.current()
            switch AutomationPreflightDecision.resolve(permission) {
            case .proceed:
                executeAction(id: id, automationRelated: true)
            case .recoverDenied:
                panel.showAutomationDenied(actionTitle: definition.title)
            case .unavailable:
                panel.showAutomationUnavailable(actionTitle: definition.title)
            }
        }
    }

    private func executeAction(id: String, automationRelated: Bool) {
        Task {
            do {
                let result = try await actionExecutor.execute(id: id)
                switch result {
                case .completed:
                    // Screen Saver launches its own application. Completed system commands
                    // return to the caller, including Sleep when the Mac wakes again.
                    panel.dismiss(notify: id != "screensaver.start")
                case .keepPanelOpen: break
                }
            } catch {
                panel.showError(error, automationRelated: automationRelated)
            }
        }
    }

    private func executeWindowRequest(_ request: WindowRequest) {
        guard AccessibilityPermissionChecker.isTrusted else {
            panel.dismiss(notify: false)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Window Control Access Is Not Active"
            alert.informativeText = "macOS is not currently granting Broccoli access in \(WindowManagementPermissionPresentation.settingsName). If Broccoli is already on, turn it off and on once to refresh the app identity."
            alert.addButton(withTitle: "Review Settings")
            alert.addButton(withTitle: "Cancel")
            alert.buttons.last?.keyEquivalent = "\u{1b}"
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                AccessibilityPermissionChecker.request()
                AccessibilityPermissionChecker.openSettings()
            }
            clearPreviousFocusState()
            return
        }

        // Opened over Broccoli's own window, the action is for that window and never for the
        // application that was in front before it.
        if previousApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            panel.dismiss(notify: false)
            let placed = if case .action(let action) = request { onPlaceOwnWindow?(action) ?? false } else { false }
            if !placed { NSSound.beep() }
            restorePreviousApplication(activateAllWindows: false)
            return
        }
        let targetPID = onResolveWindowTarget?(previousApplication)
        panel.dismiss(notify: false)
        if !request.isIncremental {
            windowActionTask?.cancel()
        }
        windowActionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await windowManager.perform(request, targetPID: targetPID)
                try Task.checkCancellation()
                restorePreviousApplication(activateAllWindows: false)
            } catch is CancellationError {
                return
            } catch {
                clearPreviousFocusState()
                panel.showError(error, automationRelated: false)
            }
        }
    }

    /// Always goes through Launch Services, as the reference interface does. For a running app that sends
    /// the standard reopen event, which is what shows a menu-bar app's interface when it has
    /// no windows; activating the process alone leaves it hidden.
    private func launchApplication(path: String, bundleIdentifier: String?) {
        let running = bundleIdentifier.flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).first
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: Self.applicationLaunchURL(catalogPath: path, runningBundleURL: running?.bundleURL),
            configuration: configuration
        ) { [weak self] application, error in
            guard let self else { return }
            guard let error else {
                Task { @MainActor [weak self] in
                    _ = application?.activate(options: [.activateAllWindows])
                    self?.finishExternalDispatchAfterActivation(expectedApplication: application)
                }
                return
            }
            let nsError = error as NSError
            Logger.launcher.error(
                "Application launch failed (domain: \(nsError.domain, privacy: .public), code: \(nsError.code, privacy: .public))"
            )
            Task { @MainActor [weak self] in
                self?.finishExternalDispatchImmediately()
                self?.panel.showError(error, automationRelated: false)
            }
        }
    }

    /// A running copy is opened at its own bundle, so a duplicate installed elsewhere is not
    /// launched beside it.
    nonisolated static func applicationLaunchURL(catalogPath: String, runningBundleURL: URL?) -> URL {
        runningBundleURL ?? URL(fileURLWithPath: catalogPath)
    }

    private func openSetting(route: String?) {
        if let route, let url = URL(string: route), NSWorkspace.shared.open(url) {
            let settingsApplication = NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.apple.systempreferences"
            ).first
            finishExternalDispatchAfterActivation(expectedApplication: settingsApplication)
            return
        }
        if let settingsURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: settingsURL, configuration: configuration) {
                [weak self] application, _ in
                Task { @MainActor [weak self] in
                    _ = application?.activate(options: [.activateAllWindows])
                    self?.finishExternalDispatchAfterActivation(expectedApplication: application)
                }
            }
        } else {
            finishExternalDispatchImmediately()
        }
    }

    private func dismissForExternalDispatch() {
        defersSuppressedWindowRestoration = true
        panel.dismiss(notify: false)
    }

    private func finishExternalDispatchAfterActivation(
        expectedApplication: NSRunningApplication? = nil
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }

            // Workspace completion means the application launched, not necessarily that its
            // activation transaction has reached the window server. Wait for actual foreground
            // ownership instead of relying on a fixed delay that fails on cold launches.
            let expectedProcessIdentifier = expectedApplication?.processIdentifier
            for _ in 0..<40 {
                let frontmost = NSWorkspace.shared.frontmostApplication
                let targetIsFrontmost: Bool
                if let expectedProcessIdentifier {
                    targetIsFrontmost = frontmost?.processIdentifier == expectedProcessIdentifier
                } else {
                    targetIsFrontmost = frontmost?.bundleIdentifier != Bundle.main.bundleIdentifier
                }
                if targetIsFrontmost { break }
                try? await Task.sleep(for: .milliseconds(25))
            }

            // Some Apple utilities (including Screenshot on some macOS builds) intentionally do
            // not become the frontmost application. In that case return focus to the app that
            // was active before Broccoli, never to Broccoli Settings.
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier,
               let previousApplication = self.previousApplication,
               previousApplication.bundleIdentifier != Bundle.main.bundleIdentifier,
               !previousApplication.isTerminated {
                _ = previousApplication.activate(options: [.activateAllWindows])
                for _ in 0..<8 where !previousApplication.isActive {
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }

            self.finishExternalDispatchImmediately(
                restorationOrdering: .behindForegroundApplication
            )
        }
    }

    private func finishExternalDispatchImmediately(
        restorationOrdering: LauncherWindowVisibilitySession.RestorationOrdering = .original
    ) {
        defersSuppressedWindowRestoration = false
        windowVisibilitySession.restore(ordering: restorationOrdering)
        clearPreviousFocusState()
    }

    private func recordSelection(_ id: String) {
        var record = usage[id] ?? UsageRecord(selectionCount: 0, lastUsed: Date())
        record.selectionCount += 1
        record.lastUsed = Date()
        usage[id] = record
        Task { await usageStore.recordSelection(id: id, at: record.lastUsed) }
    }

    private func scheduleConfirmationExpiry(id: String) {
        let expiresAt = confirmation.expiresAt
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.confirmation.id == id,
                  self.confirmation.expiresAt == expiresAt else { return }
            self.cancelConfirmation()
        }
    }

    private func cancelConfirmation() {
        confirmation.cancel()
        panel.clearConfirmation()
    }

    private func restorePreviousApplication(activateAllWindows: Bool = true) {
        guard let previousApplication, !previousApplication.isTerminated else {
            clearPreviousFocusState()
            return
        }
        if previousApplication.bundleIdentifier == Bundle.main.bundleIdentifier,
           let previousKeyWindow {
            previousKeyWindow.makeKeyAndOrderFront(nil)
            previousKeyWindow.makeFirstResponder(previousFirstResponder)
        } else if !previousApplication.isActive {
            // The nonactivating panel normally leaves its caller active. Restore only
            // when a modal interaction changed activation, never after an outside click.
            previousApplication.activate(
                options: activateAllWindows ? [.activateAllWindows] : []
            )
        }
        clearPreviousFocusState()
    }

    private func clearPreviousFocusState() {
        self.previousApplication = nil
        previousKeyWindow = nil
        previousFirstResponder = nil
    }

    private func activeScreen() -> NSScreen? {
        let point = NSEvent.mouseLocation
        let pointer = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
        switch preferences.appearance.screen {
        case .active: return NSScreen.main ?? pointer ?? NSScreen.screens.first
        case .pointer: return pointer ?? NSScreen.main ?? NSScreen.screens.first
        case .primary: return NSScreen.screens.first ?? NSScreen.main
        }
    }

    private func cancelOrDismiss() {
        switch modeController.mode {
        case .main:
            panel.dismiss()
        case .appSearch:
            cancelSearchWork()
            releaseAppSearchProvider()
            appSearchProvider = nil
            _ = modeController.exitSubmode()
            panel.setMode(.main, initialQuery: appSearchParentQuery)
            restoredAppSelection = appSearchParentSelection
            search(appSearchParentQuery)
        case .fileSearch, .clipboard:
            fileSearchService.cancel()
            _ = modeController.exitSubmode()
            panel.setMode(.main)
            search("")
        }
    }

    /// Escape widens a filtered search first; the next Escape backs out as before.
    private func escape() {
        if modeController.mode == .main, categoryFilter.clear() {
            clearUserDirectedSelection()
            presentMainResults(query: panel.query, preservingSelection: false)
            return
        }
        cancelOrDismiss()
    }

    private func toggleCategory(_ category: LauncherResultCategory) {
        flushDeferredMainSearch()
        guard modeController.mode == .main, categoryFilter.toggle(category) else { return }
        clearUserDirectedSelection()
        presentMainResults(query: panel.query, preservingSelection: false)
    }

    private func cycleCategory(forward: Bool) {
        flushDeferredMainSearch()
        guard modeController.mode == .main, categoryFilter.cycle(forward: forward) else { return }
        clearUserDirectedSelection()
        presentMainResults(query: panel.query, preservingSelection: false)
    }

    /// Drops the accent band. The next paint of the selected row uses the neutral color.
    private func clearUserDirectedSelection() {
        guard userDirectedSelection else { return }
        userDirectedSelection = false
        panel.refreshSelectionBandColor()
    }

    /// The results of a changed query are a new automatic selection, even if an arrow
    /// landed while this search was still running. Later updates of that same query are not.
    private func clearAccentForArrivingResults(_ results: [RankedResult]) {
        guard resetAccentWhenResultsArrive else { return }
        clearUserDirectedSelection()
        if results.contains(where: { $0.entry.kind != .status }) {
            resetAccentWhenResultsArrive = false
        }
    }

    /// Shows the main search's results through the category filter. A typed Liquid Glass
    /// query shows the five fixed chips, and a chip with no rows keeps the filter over an
    /// empty list. Clearing the query, or leaving the main search, drops the filter. It is
    /// never persisted. A changed filter starts the selection on the first visible row.
    private func presentMainResults(
        query: String, preservingSelection: Bool, resizePolicy: LauncherResultResizePolicy = .standard
    ) {
        let narrows = panel.showsCategoryChips
            && modeController.mode == .main
            && LauncherSearchFieldAccessoryPolicy.hasVisibleQuery(query)
        if query != appSearchParentQuery || userDirectedSelection { restoredAppSelection = nil }
        categoryFilter.update(availableIn: narrows ? displayedResults : [],
                              awaitingResults: narrows && mainSearchMatches?.awaitingFiles == true)
        panel.apply(
            categoryFilter.filtered(displayedResults),
            preservingSelection: preservingSelection,
            categoryChips: categoryFilter.chips,
            preservedSelectionID: restoredAppSelection,
            resizePolicy: categoryFilter.active == nil ? resizePolicy : .standard
        )
        if let restoredAppSelection, displayedResults.contains(where: { $0.entry.id == restoredAppSelection }) {
            self.restoredAppSelection = nil
        }
    }

    private func reveal(_ result: RankedResult) {
        if case .file(let path, _) = result.entry.target {
            panel.dismiss(notify: false)
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            execute(result)
        }
    }

    private func mailProvider(for scope: AppSearchScope) -> ScriptAppSearchProvider {
        if let retained = retainedMailProvider, retained.scope == scope { return retained.provider }
        if let old = retainedMailProvider { Task { await old.provider.invalidate() } }
        let provider = ScriptAppSearchProvider(scope: scope)
        if !preferences.disabledAppSearchProviders.contains("mail") { retainedMailProvider = (scope, provider) }
        return provider
    }

    private func releaseAppSearchProvider() {
        guard let provider = appSearchProvider else { return }
        if let mail = provider as? ScriptAppSearchProvider, let retained = retainedMailProvider,
           mail === retained.provider { return }
        Task { await provider.invalidate() }
    }

    private func enterAppSearch(_ scope: AppSearchScope) {
        guard modeController.mode == .main else { return }
        appSearchParentQuery = panel.query
        appSearchParentSelection = panel.selectedResultID
        cancelSearchWork()
        categoryFilter.reset()
        modeController.enterApp(scope)
        switch scope.providerID {
        case "mail": appSearchProvider = mailProvider(for: scope)
        case "notes": appSearchProvider = ScriptAppSearchProvider(scope: scope)
        case "contacts", "calendar", "reminders":
            appSearchProvider = NativeAppSearchProvider(scope: scope, calendarYears: preferences.calendarSearchYears)
        default: appSearchProvider = nil
        }
        panel.setMode(modeController.mode)
        search("")
    }

    private func showAppSearchStatus(_ title: String, detail: String = "", action: String? = nil) {
        panel.apply([RankedResult(entry: SearchEntry(
            id: "app-search-status", kind: action == nil ? .status : .action, title: title, subtitle: detail,
            target: action.map { .action(id: "app-search:" + $0) } ?? .none
        ), score: 0)])
    }

    nonisolated static func shouldPresentMailBatch(_ batch: AppSearchBatch, after presentedItems: [AppSearchItem]?) -> Bool {
        if batch.items.isEmpty && !batch.isComplete { return false }
        return presentedItems != batch.items
    }

    private func searchApp(_ scope: AppSearchScope, query: String, generation: Int) {
        appSearchDisplayedItems = []
        guard !preferences.disabledAppSearchProviders.contains(scope.providerID) else {
            showAppSearchStatus("Search is disabled", action: "enable")
            return
        }
        if scope.providerID == "files" {
            guard preferences.fileSearch.enabled else {
                showAppSearchStatus("File Search is off", action: "files-settings")
                return
            }
            fileSearchService.configure(preferences.fileSearch)
            fileSearchService.search(query: query, generation: generation, limit: 50) { [weak self] generation, outcome in
                guard let self, generation == self.queryGeneration else { return }
                self.panel.apply(FileSearchPresentation.results(for: outcome, query: query, limit: 50), preservingSelection: true)
            }
            if query.isEmpty { panel.apply([]) }
            return
        }
        if scope.providerID == "settings" {
            guard preferences.settingsEnabled else {
                showAppSearchStatus("System Settings search is off", action: "search-settings")
                return
            }
            let settings = SearchSnapshot(entries: snapshot.entries.filter { $0.kind == .systemSetting })
            let results = query.isEmpty ? [] : SearchEngine().search(query: query, snapshot: settings, usage: [:])
            panel.apply(Array(results.prefix(50)), preservingSelection: true)
            if !query.isEmpty && results.isEmpty { showAppSearchStatus("No results") }
            return
        }
        guard let provider = appSearchProvider else { showAppSearchStatus("Search is unavailable"); return }
        let isMail = scope.providerID == "mail"
        let hasQuery = LauncherSearchFieldAccessoryPolicy.hasVisibleQuery(query)
        let keepsRowsWhileSearching = isMail && hasQuery
        mailResultsPending = keepsRowsWhileSearching
        if !keepsRowsWhileSearching { panel.apply([]) }
        appSearchTask = Task { [weak self] in
            let progress: Task<Void, Never>? = keepsRowsWhileSearching ? Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self, generation == self.queryGeneration, self.mailResultsPending else { return }
                self.showAppSearchStatus("Searching Mail…")
            } : nil
            defer { progress?.cancel() }
            let state = await provider.availability()
            guard let self, !Task.isCancelled, generation == self.queryGeneration else { return }
            if state != .ready { self.mailResultsPending = false }
            switch state {
            case .ready: break
            case .accessRequired: self.showAppSearchStatus("Enable \(scope.title) search…", action: "authorize"); return
            case .startRequired: self.showAppSearchStatus("Start \(scope.title) to enable search…", action: "start"); return
            case .denied: self.showAppSearchStatus("Allow access in System Settings…", action: "permissions"); return
            case .missing: self.showAppSearchStatus("Application is unavailable"); return
            case .disabled: self.showAppSearchStatus("Search is disabled", action: "enable"); return
            case .unavailable(let message):
                self.showAppSearchStatus(message, detail: "Press Return to retry the access check.", action: "retry")
                return
            }
            guard hasQuery else { return }
            do {
                if scope.providerID != "mail" { try await Task.sleep(for: .milliseconds(150)) }
                guard generation == self.queryGeneration else { return }
                let detail = scope.providerID == "calendar"
                    ? "Searching \(self.preferences.calendarSearchYears) year(s) before and after today" : ""
                if !isMail { self.showAppSearchStatus("Searching \(scope.title)…", detail: detail) }
                self.appSearchTimeoutTask = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                    guard let self, generation == self.queryGeneration else { return }
                    self.mailResultsPending = false
                    self.appSearchTask?.cancel()
                    self.presentAppSearchItems(self.appSearchDisplayedItems, scope: scope,
                                               status: "Search timed out — results are incomplete")
                }
                let stream = await provider.searchUpdates(query, limit: 50)
                var lastBatch: AppSearchBatch?
                var presentedMailItems: [AppSearchItem]?
                for try await batch in stream {
                    guard !Task.isCancelled, generation == self.queryGeneration else { return }
                    lastBatch = batch
                    if isMail {
                        guard Self.shouldPresentMailBatch(batch, after: presentedMailItems) else { continue }
                        progress?.cancel()
                        self.mailResultsPending = false
                        presentedMailItems = batch.items
                        self.presentAppSearchItems(batch.items, scope: scope,
                            status: batch.items.isEmpty ? "No results" : nil)
                    } else {
                        self.presentAppSearchItems(batch.items, scope: scope,
                            status: batch.isComplete ? nil : "Searching…")
                    }
                    self.appSearchDisplayedItems = batch.items
                }
                guard !Task.isCancelled, generation == self.queryGeneration else { return }
                self.mailResultsPending = false
                self.appSearchTimeoutTask?.cancel()
                if let lastBatch, !lastBatch.isComplete {
                    self.presentAppSearchItems(lastBatch.items, scope: scope, status: "Results are incomplete — search again to refresh")
                } else if !isMail, self.appSearchDisplayedItems.isEmpty {
                    self.showAppSearchStatus(scope.providerID == "calendar" ? "No events in the configured date range" : "No results", detail: detail)
                }

            } catch {
                guard !Task.isCancelled, generation == self.queryGeneration else { return }
                self.mailResultsPending = false
                self.appSearchTimeoutTask?.cancel()
                if error as? AppSearchError == .permissionDenied {
                    self.showAppSearchStatus("Allow access in System Settings…", action: "permissions")
                } else {
                    self.presentAppSearchItems(self.appSearchDisplayedItems, scope: scope,
                                               status: "Search is unavailable — results may be incomplete")
                }
            }
        }
    }

    nonisolated static func appSearchResults(_ items: [AppSearchItem], scope: AppSearchScope,
                                             status: String?) -> [RankedResult] {
        var results = items.enumerated().map { RankedResult(entry: $0.element.entry(in: scope), score: 1_000 - $0.offset) }
        if let status {
            results.append(RankedResult(entry: SearchEntry(id: "app-search-progress", kind: .status,
                title: status, target: .none), score: 0))
        }
        return results
    }

    private func presentAppSearchItems(_ items: [AppSearchItem], scope: AppSearchScope, status: String? = nil) {
        panel.apply(Self.appSearchResults(items, scope: scope, status: status), preservingSelection: true,
                    resizePolicy: scope.providerID == "mail" ? .ordinarySearch : .standard)
    }

    private func recoverAppSearch(_ result: RankedResult) -> Bool {
        guard case .appSearch(let scope, _) = modeController.mode,
              case .action(let id) = result.entry.target else { return false }
        // File recovery uses the existing dedicated Files implementation.
        if id.hasPrefix("files.") || id == FileSearchPresentation.chooseFoldersAction
            || id.hasPrefix(FileSearchPresentation.authorizePrefix) {
            _ = modeController.exitSubmode()
            _ = modeController.update(query: "f " + panel.query, fileSearchEnabled: true)
            panel.setMode(modeController.mode, initialQuery: panel.query)
            return recoverFileSearchAccess(result)
        }
        guard id.hasPrefix("app-search:") else { return false }
        switch String(id.dropFirst("app-search:".count)) {
        case "retry":
            search(panel.query)
        case "enable":
            preferences.disabledAppSearchProviders.remove(scope.providerID)
            search(panel.query)
        case "authorize":
            guard let provider = appSearchProvider else { return true }
            appSearchTask?.cancel()
            let generation = queryGeneration
            appSearchTask = Task { [weak self] in
                _ = await provider.authorize()
                guard let self, !Task.isCancelled, generation == self.queryGeneration else { return }
                self.search(self.panel.query)
            }
        case "start":
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: scope.applicationPath), configuration: configuration) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self, case .appSearch(let current, _) = self.modeController.mode, current == scope else { return }
                    self.search(self.panel.query)
                }
            }
        case "permissions":
            panel.dismiss(notify: false)
            onOpenPreferences?(.privacy)
        case "files-settings":
            panel.dismiss(notify: false)
            onOpenPreferences?(.files)
        case "search-settings":
            panel.dismiss(notify: false)
            onOpenPreferences?(.search)
        default: break
        }
        return true
    }

    private func searchFiles(
        _ query: String,
        generation: Int,
        showsLoadingState: Bool
    ) {
        panel.updateFileTypeOption(
            isAvailable: preferences.fileSearch.enabled && preferences.fileSearch.typeFilter.isRestricted,
            usesAllTypes: modeController.usesAllFileTypes
        )
        fileSearchService.configure(preferences.fileSearch)
        guard preferences.fileSearch.enabled else {
            fileSearchService.cancel()
            panel.apply([RankedResult(entry: SearchEntry(
                id: "files.settings", kind: .file, title: "File Search is off",
                subtitle: "Open Files settings to enable it", iconKey: NSHomeDirectory(),
                target: .action(id: "files.settings")), score: 0)])
            return
        }
        // The field's placeholder already asks for a name or path. An empty query presents
        // the bare search field rather than a status row repeating that prompt.
        if query.isEmpty {
            clearAccentForArrivingResults([])
            panel.apply([])
        } else if showsLoadingState {
            let loading = SearchEntry(
                id: "status:file-searching",
                kind: .status,
                title: "Searching files…",
                subtitle: "Using system search metadata",
                iconKey: "status:file-searching",
                target: .none
            )
            let loadingResult = [RankedResult(entry: loading, score: 0)]
            clearAccentForArrivingResults(loadingResult)
            panel.apply(loadingResult)
        }
        fileSearchService.search(
            query: query,
            generation: generation,
            limit: LauncherSearchLimits.resultSetCap,
            usesAllTypes: modeController.usesAllFileTypes
        ) { [weak self] returnedGeneration, outcome in
            guard let self, returnedGeneration == self.queryGeneration,
                  case .fileSearch = self.modeController.mode else { return }
            let results = FileSearchPresentation.results(for: outcome, query: self.panel.query,
                                                        limit: LauncherSearchLimits.resultSetCap)
            self.clearAccentForArrivingResults(results)
            self.panel.apply(results, preservingSelection: true)
        }
    }

    private func changeFileTypes(_ usesAllTypes: Bool) {
        guard preferences.fileSearch.typeFilter.isRestricted,
              modeController.changeFileTypes(usesAllTypes) else { return }
        search(panel.query)
    }

    /// Recovery rows are transient controls. Never record a folder path as learned usage.
    private func recoverFileSearchAccess(_ result: RankedResult) -> Bool {
        guard case .fileSearch = modeController.mode,
              case .action(let id) = result.entry.target, id == result.entry.id else { return false }
        if id == "files.settings" {
            panel.dismiss(notify: false)
            onOpenPreferences?(.files)
            return true
        }
        guard id == FileSearchPresentation.chooseFoldersAction || id.hasPrefix(FileSearchPresentation.authorizePrefix) else {
            return false
        }
        let query = panel.query
        let path = id.hasPrefix(FileSearchPresentation.authorizePrefix)
            ? String(id.dropFirst(FileSearchPresentation.authorizePrefix.count)) : nil
        fileSearchService.cancel()
        panel.dismiss(notify: false)
        let folders = FileSearchFolderAccess.chooseFolders(startingAt: path.map { URL(fileURLWithPath: $0) })
        if !folders.isEmpty {
            var value = preferences.fileSearch
            if let path { value.folders.removeAll { $0.path == path } }
            folders.forEach { value.remember($0) }
            preferences.fileSearch = value
        }
        // The folder picker may outlive the search window. Restore the same mode and query
        // after either choosing or cancelling, then retry with the current access state.
        panel.show(on: activeScreen())
        panel.setMode(.fileSearch(query: query), initialQuery: query)
        search(query)
        return true
    }

    private func searchClipboard(_ query: String) {
        guard let clipboardMonitor else {
            let entry = SearchEntry(
                id: "status:clipboard-unavailable",
                kind: .status,
                title: "Clipboard history is unavailable",
                subtitle: preferences.clipboard.enabled ? "Unlock it in Broccoli Settings" : "Enable it in Broccoli Settings",
                iconKey: "status:clipboard-unavailable",
                target: .none
            )
            let unavailable = [RankedResult(entry: entry, score: 0)]
            clearAccentForArrivingResults(unavailable)
            panel.apply(unavailable)
            return
        }
        let results = clipboardResults(clipboardMonitor, query: query, limit: LauncherSearchLimits.resultSetCap)
        if results.isEmpty {
            let entry = SearchEntry(
                id: "status:clipboard-empty",
                kind: .status,
                title: query.isEmpty ? "Clipboard history is empty" : "No clipboard matches",
                subtitle: query.isEmpty ? "Copy something to add it here" : "Try a different search",
                iconKey: "status:clipboard-empty",
                target: .none
            )
            let status = [RankedResult(entry: entry, score: 0)]
            clearAccentForArrivingResults(status)
            panel.apply(status)
        } else {
            clearAccentForArrivingResults(results)
            panel.apply(results)
        }
    }

    private func clipboardResults(_ monitor: ClipboardMonitor, query: String, limit: Int) -> [RankedResult] {
        monitor.filteredSummaries(query: query, limit: limit).enumerated().map {
            RankedResult(entry: ClipboardArtworkProvider.entry(for: $0.element), score: 1_000 - $0.offset)
        }
    }

    private func mainClipboardResults(_ query: String) -> [RankedResult] {
        guard preferences.appearance.includesClipboardInMainSearch,
              preferences.clipboard.enabled, let clipboardMonitor else { return [] }
        return clipboardResults(clipboardMonitor, query: query, limit: LauncherMainSearchMatches.clipboardLimit)
    }

    private func attachClipboardMonitor(_ monitor: ClipboardMonitor?) {
        clipboardArtworkProvider?.update([])
        let artwork = monitor.map { monitor in
            ClipboardArtworkProvider(imageLoader: { [weak monitor] id in
                await monitor?.imageRepresentation(id: id)
            })
        }
        clipboardArtworkProvider = artwork
        panel.setClipboardArtworkProvider(artwork)
        artwork?.update(monitor?.summaries ?? [])
        monitor?.onChange = { [weak self] summaries in
            guard let self else { return }
            self.panel.discardClipboardContent(except: Set(summaries.map(\.id)))
            self.clipboardArtworkProvider?.update(summaries)
            if case .clipboard(let query) = self.modeController.mode {
                self.searchClipboard(query)
            } else if var matches = self.mainSearchMatches {
                let query = self.panel.query
                matches.clipboard = self.mainClipboardResults(query)
                self.updateMainSearchMatches(matches, query: query)
            }
        }
    }

    private static let clipboardCommand = SearchEntry(
        id: "command:clipboard",
        kind: .clipboard,
        title: "Clipboard History",
        subtitle: "Browse recent clipboard items",
        keywords: ["clip", "paste", "copy"],
        iconKey: "clipboard:command",
        target: .clipboardCommand
    )

    private func recordDuration(from start: ContinuousClock.Instant, metric: DiagnosticMetric) {
        let duration = start.duration(to: .now)
        let components = duration.components
        let milliseconds = Double(components.seconds) * 1_000
            + Double(components.attoseconds) / 1_000_000_000_000_000
        Task {
            await diagnosticsStore.append(
                DiagnosticSample(metric: metric, durationMilliseconds: milliseconds)
            )
        }
    }
}

extension LauncherCoordinator {
    func updateCurrencyRates(_ snapshot: CurrencyRateSnapshot?) {
        currencyRates = snapshot
    }

    private func makeCalculatorContext() -> CalculatorContext {
        let calculator = preferences.calculator
        let locale = Locale.current
        let home = calculator.homeCurrencyCode.isEmpty
            ? locale.currency?.identifier
            : calculator.homeCurrencyCode
        let secondary = calculator.secondaryCurrencyCode.isEmpty
            ? (home == "USD" ? "EUR" : "USD")
            : calculator.secondaryCurrencyCode
        return CalculatorContext(
            locale: locale,
            homeCurrencyCode: calculator.onlineRatesEnabled ? home : nil,
            secondaryCurrencyCode: calculator.onlineRatesEnabled ? secondary : nil,
            taxPercent: calculator.taxPercent,
            rates: calculator.onlineRatesEnabled ? currencyRates : nil,
            choiceMemory: calculator.choiceMemory,
            lastAnswer: lastCalculatorAnswer,
            gallonChoice: CalculatorGallonChoice(rawValue: calculator.gallonChoice) ?? .automatic,
            pixelsPerInch: calculator.pixelsPerInch,
            baseFontPixels: calculator.baseFontPixels
        )
    }

    private func rememberCalculatorAnswer(in results: [RankedResult]) {
        guard let answer = results.first(where: { $0.entry.id == "calculator:answer" }),
              case .calculator(let text, _) = answer.entry.target,
              let value = Double(text) else { return }
        lastCalculatorAnswer = value
    }

    private func rememberCalculatorChoice(_ patternKey: String) {
        let parts = patternKey.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        var calculator = preferences.calculator
        calculator.rememberChoice(parts[0], parts[1])
        preferences.calculator = calculator
    }

    private func scheduleInterpretation(query: String, generation: Int, evaluation: CalculatorEvaluation) {
        interpretationTask?.cancel()
        guard evaluation == .notExpression,
              preferences.calculator.enabled,
              preferences.calculator.naturalPhrasingEnabled,
              Self.shouldInterpret(query) else { return }
        interpretationTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, generation == self.queryGeneration else { return }
            guard let canonical = await CalculatorIntentInterpreter.interpret(query) else { return }
            guard generation == self.queryGeneration else { return }
            self.mainSearchMatches = nil
            self.mainSearchFallbackTask?.cancel()
            self.clearDeferredMainSearch()
            self.fileSearchService.cancel()
            guard case .value(let result) = self.calculatorEngine.classify(
                canonical,
                context: self.makeCalculatorContext()
            ) else { return }
            guard generation == self.queryGeneration else { return }
            let results = LauncherMainSearchResultComposer.compose(
                catalogResults: [],
                calculatorEvaluation: .value(result),
                hasVisibleQuery: true,
                noMatch: .inlineStatus,
                limit: 1
            )
            self.displayedResults = results
            self.clearAccentForArrivingResults(results)
            self.presentMainResults(query: query, preservingSelection: true)
        }
    }

    private static func shouldInterpret(_ query: String) -> Bool {
        let lowered = query.lowercased()
        guard lowered.contains(where: \.isNumber) else { return false }
        let hints = [
            "percent", "%", " of ", "until", "tomorrow", "yesterday", "square", "root",
            "convert", " into ", " plus ", " minus ", "times", "divided", "half", "quarter",
            "dozen", "degrees"
        ]
        return hints.contains { lowered.contains($0) }
    }
}

private struct SearchConfiguration: Equatable {
    struct SnapshotInputs: Equatable {
        let applicationsEnabled: Bool
        let settingsEnabled: Bool
        let actionsEnabled: Bool
        let enabledActionIDs: Set<String>
        /// Custom layouts and workspaces, searchable like the built-in actions.
        let windowEntries: [SearchEntry]
    }

    let snapshotInputs: SnapshotInputs
    let recentItemsEnabled: Bool
    let adaptiveRankingEnabled: Bool
    let calculatorPreferences: CalculatorPreferences
    let fileSearchPreferences: FileSearchPreferences
    let includesFilesInMainSearch: Bool
    let includesClipboardInMainSearch: Bool
    let webSearchEngine: WebSearchEngine

    @MainActor
    init(preferences: AppPreferences) {
        snapshotInputs = SnapshotInputs(
            applicationsEnabled: preferences.applicationsEnabled,
            settingsEnabled: preferences.settingsEnabled,
            actionsEnabled: preferences.actionsEnabled,
            enabledActionIDs: preferences.enabledActionIDs,
            windowEntries: preferences.actionsEnabled && WindowManagementFeatures.customizationsAvailable
                ? WindowSearchEntries.customizations(preferences.windowManagement)
                : []
        )
        recentItemsEnabled = preferences.recentItemsEnabled
        adaptiveRankingEnabled = preferences.adaptiveRankingEnabled
        calculatorPreferences = preferences.calculator
        fileSearchPreferences = preferences.fileSearch
        includesFilesInMainSearch = preferences.appearance.includesFilesInMainSearch
        includesClipboardInMainSearch = preferences.appearance.includesClipboardInMainSearch
        webSearchEngine = preferences.webSearchEngine
    }
}

private extension Logger {
    static let launcher = Logger(subsystem: "dev.gauravpandey.broccoli", category: "Launcher")
}
