@preconcurrency import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import Observation

enum PreferencesSection: String, CaseIterable, Identifiable, Hashable {
    case general, appearance, search, files, calculator, clipboard, windows, actions, privacy, about

    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .search: "Search"
        case .files: "Files"
        case .calculator: "Calculator"
        case .clipboard: "Clipboard"
        case .windows: "Window Management"
        case .actions: "Actions"
        case .privacy: "Permissions"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintbrush.fill"
        case .search: "magnifyingglass"
        case .files: "folder.fill"
        case .calculator: "function"
        case .clipboard: "clipboard.fill"
        case .windows: "macwindow"
        case .actions: "bolt.fill"
        case .privacy: "hand.raised.fill"
        case .about: "info.circle.fill"
        }
    }
}

enum SettingsDestination: Hashable {
    case section(PreferencesSection)
    case shortcutTroubleshooting
    case excludedLocations
    case ignoredApplications
    case automation

    var section: PreferencesSection {
        switch self {
        case .section(let section): section
        case .shortcutTroubleshooting: .general
        case .excludedLocations: .files
        case .ignoredApplications: .clipboard
        case .automation: .privacy
        }
    }

    var title: String {
        switch self {
        case .section(let section): section.title
        case .shortcutTroubleshooting: "Shortcut Troubleshooting"
        case .excludedLocations: "Excluded Locations"
        case .ignoredApplications: "Ignored Applications"
        case .automation: "Automation"
        }
    }
}

enum LaunchAtLoginMessageStyle: Equatable {
    case none
    case information
    case error

    var symbol: String {
        switch self {
        case .none, .information: "info.circle"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .none, .information: .secondary
        case .error: .red
        }
    }
}

enum SettingsShellLayout {
    static let searchResultIconSpacing: CGFloat = 8
    static let searchResultTitleFontSize: CGFloat = 13
    static let searchResultContextFontSize: CGFloat = 11
    static let searchResultVerticalPadding: CGFloat = 4
    static let folderListMaximumHeight: CGFloat = 160
    static let folderListEmptyHeight: CGFloat = 64
    static let fittedListVerticalPadding: CGFloat = 8
    static let fittedListRowVerticalPadding: CGFloat = 4
    // Cherry's reference Settings window uses a 209-point sidebar inside a 980-point scene.
    // The compatibility split view and the native scene's initial split position share it.
    static let sidebarWidth: CGFloat = 209
    static let contentWidth: CGFloat = 980
    static let searchFieldControlSize: NSControl.ControlSize = .large
    static let sidebarLabelFontSize: CGFloat = 14
    static let searchFieldFontSize = sidebarLabelFontSize
    static let sidebarRowContentHeight: CGFloat = 22
    static let sidebarIconCanvasSize: CGFloat = 18
    static let sidebarIconTrailingPadding: CGFloat = 3
    static let detailContentWidth: CGFloat = 660
    static let detailHorizontalPadding: CGFloat = 28
    static let paneVerticalSpacing: CGFloat = 16
    static let paneTopPadding: CGFloat = 16
    static let paneBottomPadding: CGFloat = 24
    static let sectionHeaderFontSize: CGFloat = 14
    static let sectionHeaderSpacing: CGFloat = 8
    static let rowHorizontalPadding: CGFloat = 16
    static let rowVerticalPadding: CGFloat = 10
    static let rowAccessorySpacing: CGFloat = 16
}

enum SettingsWindowGeometry {
    static let initialContentSize = NSSize(width: SettingsShellLayout.contentWidth, height: 680)
}

enum SettingsPaneRestoration {
    static let defaultsKey = "settings.lastPane"

    static func restoredSection(from defaults: UserDefaults) -> PreferencesSection {
        guard let rawValue = defaults.string(forKey: defaultsKey),
              let section = PreferencesSection(rawValue: rawValue) else {
            return .general
        }
        return section
    }

    static func save(_ section: PreferencesSection, to defaults: UserDefaults) {
        defaults.set(section.rawValue, forKey: defaultsKey)
    }
}

enum IgnoredApplicationsCopy {
    static func invalidSelectionMessage(count: Int) -> String? {
        guard count > 0 else { return nil }
        let noun = count == 1 ? "application" : "applications"
        return "\(count) selected \(noun) did not provide a valid bundle identifier and \(count == 1 ? "was" : "were") not added."
    }
}

struct IgnoredApplicationDraft: Identifiable {
    let bundleIdentifier: String
    let displayName: String
    let icon: NSImage
    let isResolved: Bool

    var id: String { bundleIdentifier }
}

/// A history entry preserves what was actually visible, including an in-progress search.
struct SettingsNavigationEntry: Equatable {
    let destination: SettingsDestination
    let searchQuery: String
    let revealedSetting: String?
    var selectedSearchResultID: String? = nil
}

/// One model owns sidebar navigation, search presentation, and Back/Forward history.
@MainActor
@Observable
final class SettingsShellModel {
    private(set) var selection: PreferencesSection
    private(set) var destination: SettingsDestination
    private(set) var revealedSetting: String?
    var selectedSearchResultID: String?
    private(set) var backHistory: [SettingsNavigationEntry] = []
    private(set) var forwardHistory: [SettingsNavigationEntry] = []
    var searchQuery = "" {
        didSet {
            guard !isRestoringEntry else { return }
            let wasSearching = !oldValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if wasSearching != isSearching {
                appendHistory(SettingsNavigationEntry(
                    destination: destination,
                    searchQuery: oldValue,
                    revealedSetting: revealedSetting,
                    selectedSearchResultID: selectedSearchResultID
                ))
            }
            if oldValue != searchQuery {
                forwardHistory.removeAll(keepingCapacity: true)
                revealedSetting = nil
                selectedSearchResultID = searchResults.first?.id
            }
            presentationDidChange?()
        }
    }
    var isSearchPresented = false

    @ObservationIgnored var presentationDidChange: (() -> Void)?
    @ObservationIgnored var selectionDidChange: ((PreferencesSection) -> Void)?
    @ObservationIgnored private var isRestoringEntry = false
    private static let maximumHistoryEntries = 100

    init(initialSection: PreferencesSection = .general) {
        selection = initialSection
        destination = .section(initialSection)
    }

    var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var searchResults: [SettingsSearchItem] { SettingsSearchItem.results(for: searchQuery) }
    var canGoBack: Bool { !backHistory.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }
    var sidebarSelection: PreferencesSection? { isSearching ? nil : selection }

    func selectSection(_ section: PreferencesSection, clearingSearch: Bool = true) {
        transition(to: SettingsNavigationEntry(
            destination: .section(section),
            searchQuery: clearingSearch ? "" : searchQuery,
            revealedSetting: nil
        ))
    }

    func navigate(to destination: SettingsDestination) {
        transition(to: SettingsNavigationEntry(
            destination: destination,
            searchQuery: "",
            revealedSetting: nil
        ))
    }

    func openSearchResult(_ result: SettingsSearchItem) {
        transition(to: SettingsNavigationEntry(
            destination: result.destination,
            searchQuery: searchQuery,
            revealedSetting: result.anchor,
            selectedSearchResultID: result.id
        ))
    }

    func moveSearchSelection(by offset: Int) {
        let results = searchResults
        guard !results.isEmpty else { selectedSearchResultID = nil; return }
        let current = results.firstIndex { $0.id == selectedSearchResultID } ?? (offset > 0 ? -1 : results.count)
        selectedSearchResultID = results[min(max(current + offset, 0), results.count - 1)].id
    }

    func openSelectedSearchResult() {
        let results = searchResults
        guard let result = results.first(where: { $0.id == selectedSearchResultID }) ?? results.first else { return }
        openSearchResult(result)
    }

    func dismissSearch() {
        guard isSearching else {
            isSearchPresented = false
            return
        }
        if let previous = backHistory.last,
           previous.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           previous.destination == destination {
            goBack()
        } else {
            transition(to: SettingsNavigationEntry(
                destination: destination,
                searchQuery: "",
                revealedSetting: nil
            ))
        }
    }

    func goBack() {
        guard let entry = backHistory.popLast() else { return }
        forwardHistory.append(currentEntry)
        restore(entry)
    }

    func goForward() {
        guard let entry = forwardHistory.popLast() else { return }
        appendHistory(currentEntry)
        restore(entry)
    }

    private var currentEntry: SettingsNavigationEntry {
        SettingsNavigationEntry(
            destination: destination,
            searchQuery: searchQuery,
            revealedSetting: revealedSetting,
            selectedSearchResultID: selectedSearchResultID
        )
    }

    private func transition(to entry: SettingsNavigationEntry) {
        guard entry != currentEntry else {
            isSearchPresented = isSearching
            return
        }
        appendHistory(currentEntry)
        forwardHistory.removeAll(keepingCapacity: true)
        restore(entry)
    }

    private func appendHistory(_ entry: SettingsNavigationEntry) {
        guard backHistory.last != entry else { return }
        backHistory.append(entry)
        if backHistory.count > Self.maximumHistoryEntries {
            backHistory.removeFirst(backHistory.count - Self.maximumHistoryEntries)
        }
    }

    private func restore(_ entry: SettingsNavigationEntry) {
        isRestoringEntry = true
        destination = entry.destination
        selection = entry.destination.section
        searchQuery = entry.searchQuery
        revealedSetting = entry.revealedSetting
        isSearchPresented = isSearching
        selectedSearchResultID = entry.selectedSearchResultID.flatMap { id in
            searchResults.contains { $0.id == id } ? id : nil
        } ?? searchResults.first?.id
        isRestoringEntry = false
        selectionDidChange?(selection)
        presentationDidChange?()
    }
}

/// Dependencies and persistent navigation state owned by Broccoli's native SwiftUI Settings
/// scene. The scene, rather than an AppKit window controller, now owns the Settings window.
@MainActor
final class BroccoliSettingsContext {
    let shell: SettingsShellModel
    let preferences: AppPreferences
    let initialShortcutError: String?
    let onShortcutChanged: (HotKeyConfiguration) -> String?
    let initialWindowShortcutError: String?
    let onWindowShortcutChanged: (WindowShortcutTarget, HotKeyConfiguration?) -> WindowShortcutChangeResult
    let onWindowShortcutsEnabledChanged: (Bool) -> String?
    let onResetWindowShortcutsToDefaults: () -> String?
    let onCaptureWorkspace: (String) async -> String?
    let onClearClipboard: () -> Void
    let clipboardAccess: ClipboardHistoryAccess
    let runtimeStatus: SettingsRuntimeStatus
    let currencyRates: CurrencyRateService?
    let onRetryClipboard: () -> Void
    let onExportDiagnostics: () -> Void
    let previewRenderer: LauncherPreviewRenderer
    let onWindowAttached: (NSWindow) -> Void

    init(
        preferences: AppPreferences,
        initialShortcutError: String?,
        onShortcutChanged: @escaping (HotKeyConfiguration) -> String?,
        initialWindowShortcutError: String?,
        onWindowShortcutChanged: @escaping (WindowShortcutTarget, HotKeyConfiguration?) -> WindowShortcutChangeResult,
        onWindowShortcutsEnabledChanged: @escaping (Bool) -> String?,
        onResetWindowShortcutsToDefaults: @escaping () -> String?,
        onCaptureWorkspace: @escaping (String) async -> String?,
        onClearClipboard: @escaping () -> Void,
        onExportDiagnostics: @escaping () -> Void,
        onWindowAttached: @escaping (NSWindow) -> Void,
        restorationDefaults: UserDefaults = .standard,
        clipboardAccess: ClipboardHistoryAccess = ClipboardHistoryAccess(),
        onRetryClipboard: @escaping () -> Void = {},
        runtimeStatus: SettingsRuntimeStatus = SettingsRuntimeStatus(),
        currencyRates: CurrencyRateService? = nil
    ) {
        let shell = SettingsShellModel(
            initialSection: SettingsPaneRestoration.restoredSection(from: restorationDefaults)
        )
        shell.selectionDidChange = { section in
            SettingsPaneRestoration.save(section, to: restorationDefaults)
        }

        self.shell = shell
        self.preferences = preferences
        self.initialShortcutError = initialShortcutError
        self.onShortcutChanged = onShortcutChanged
        self.initialWindowShortcutError = initialWindowShortcutError
        self.onWindowShortcutChanged = onWindowShortcutChanged
        self.onWindowShortcutsEnabledChanged = onWindowShortcutsEnabledChanged
        self.onResetWindowShortcutsToDefaults = onResetWindowShortcutsToDefaults
        self.onCaptureWorkspace = onCaptureWorkspace
        self.onClearClipboard = onClearClipboard
        self.clipboardAccess = clipboardAccess
        self.runtimeStatus = runtimeStatus
        self.currencyRates = currencyRates
        self.onRetryClipboard = onRetryClipboard
        self.onExportDiagnostics = onExportDiagnostics
        previewRenderer = LauncherPreviewRenderer()
        self.onWindowAttached = onWindowAttached
    }
}

/// Root content declared directly inside `Settings {}` in `BroccoliMain`, matching Cherry's
/// native scene ownership and material composition.
