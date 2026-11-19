import BroccoliCore

/// The chips a Liquid Glass search shows above its results, in fixed order.
/// The row does not follow which kinds came back: every chip stays, including one
/// whose category has no rows. Calculator results and actions other than Window
/// Management match no chip and stay in the unfiltered list.
enum LauncherResultCategory: CaseIterable, Sendable {
    case applications
    case settings
    case clipboard
    case file
    case windowManagement

    /// Window Management action identifiers. Search rows store the same identifier
    /// after `action:`, as in `action:window.leftHalf` and `action:window.layout.<uuid>`.
    static let windowActionPrefix = "window."

    var title: String {
        switch self {
        case .applications: "Applications"
        case .settings: "Settings"
        case .clipboard: "Clipboard"
        case .file: "File"
        case .windowManagement: "Window Management"
        }
    }

    /// Whether a result belongs to this chip. Other actions, calculations, web search,
    /// and status rows belong to none of them.
    func contains(_ entry: SearchEntry) -> Bool {
        switch self {
        case .applications: entry.kind == .application
        case .settings: entry.kind == .systemSetting
        case .clipboard: entry.kind == .clipboard
        case .file: entry.kind == .file
        case .windowManagement: Self.isWindowManagementAction(entry)
        }
    }

    /// An action whose identifier starts with `window.`, including `window.leftHalf`,
    /// `window.layout.<uuid>`, and `window.workspace.<uuid>`.
    static func isWindowManagementAction(_ entry: SearchEntry) -> Bool {
        guard entry.kind == .action else { return false }
        return actionIdentifier(of: entry).hasPrefix(windowActionPrefix)
    }

    /// The chips above a result list. While the search is showing results, the five
    /// chips stay in order even when a category has no rows. A status row or a calculator
    /// answer that sits beside the query is not a result list, so it adds no chips.
    static func categories(in results: [RankedResult]) -> [LauncherResultCategory] {
        let inline = LauncherInlineSuggestionManager.suggestion(from: results)?.entry.id
        let showingResults = results.contains { $0.entry.id != inline && $0.entry.kind != .status }
        guard showingResults else { return [] }
        return Array(allCases)
    }

    private static func actionIdentifier(of entry: SearchEntry) -> String {
        if case .action(let id) = entry.target { return id }
        let storedPrefix = "action:"
        if entry.id.hasPrefix(storedPrefix) { return String(entry.id.dropFirst(storedPrefix.count)) }
        return entry.id
    }
}

/// What the chip row shows: the five fixed chips while a search is showing results,
/// and the one the list is narrowed to, if any.
struct LauncherCategoryChips: Equatable, Sendable {
    let categories: [LauncherResultCategory]
    let active: LauncherResultCategory?

    static let none = LauncherCategoryChips(categories: [], active: nil)

    var isEmpty: Bool { categories.isEmpty }
}

/// The main launcher's category filter. The coordinator owns the only instance; it is
/// presentation state for the current query, so it is never persisted and never reaches
/// ranking, learned usage, or execution.
struct LauncherCategoryFilter: Equatable, Sendable {
    private(set) var categories: [LauncherResultCategory] = []
    private(set) var active: LauncherResultCategory?

    var chips: LauncherCategoryChips { LauncherCategoryChips(categories: categories, active: active) }

    /// Shows the five chips while `results` is a result list, and keeps an active filter
    /// when its category has no rows. An empty result array is a cleared query or a design
    /// without chips, so both the chips and the filter go away.
    mutating func update(availableIn results: [RankedResult], awaitingResults: Bool = false) {
        if results.isEmpty && !awaitingResults {
            reset()
            return
        }
        let showingResults = !LauncherResultCategory.categories(in: results).isEmpty
        guard showingResults || active != nil else {
            reset()
            return
        }
        categories = Array(LauncherResultCategory.allCases)
    }

    /// Narrows to `category`, or widens again when it is already the filter.
    @discardableResult
    mutating func toggle(_ category: LauncherResultCategory) -> Bool {
        guard categories.contains(category) else { return false }
        active = active == category ? nil : category
        return true
    }

    /// Steps through all results and then each category, wrapping in either direction.
    @discardableResult
    mutating func cycle(forward: Bool) -> Bool {
        guard !categories.isEmpty else { return false }
        let states: [LauncherResultCategory?] = [nil] + categories
        let current = states.firstIndex(of: active) ?? 0
        let next = (current + (forward ? 1 : states.count - 1)) % states.count
        active = states[next]
        return true
    }

    /// Returns whether a filter was active.
    @discardableResult
    mutating func clear() -> Bool {
        guard active != nil else { return false }
        active = nil
        return true
    }

    mutating func reset() {
        categories = []
        active = nil
    }

    /// The rows the filter keeps, in their ranked order. A category with no rows yields
    /// an empty list and leaves the filter in place.
    func filtered(_ results: [RankedResult]) -> [RankedResult] {
        guard let active else { return results }
        return results.filter { active.contains($0.entry) }
    }
}
