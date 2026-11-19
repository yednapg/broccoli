import Foundation
import SwiftUI

struct SettingsSearchItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let destination: SettingsDestination
    let terms: String
    /// The visible row label also identifies its scroll target within the destination pane.
    let anchor: String?
    private let titleWords: [String]
    private let contextWords: [String]
    private let allWords: [String]

    init(
        id: String,
        title: String,
        subtitle: String,
        destination: SettingsDestination,
        terms: String,
        anchor: String? = nil
    ) {
        self.id = id
        self.title = title
        self.subtitle = title == subtitle ? "" : subtitle
        self.destination = destination
        self.terms = terms
        self.anchor = anchor
        titleWords = Self.words(in: title)
        contextWords = titleWords + Self.words(in: subtitle)
        allWords = contextWords + Self.words(in: terms)
    }

    static let all: [Self] = [
        .init(id: "app-search", title: "App Search", subtitle: "Search", destination: .section(.search), terms: "mail notes contacts calendar reminders tab applications permissions", anchor: "App Search"),
        .init(id: "calendar-search-range", title: "Calendar Search Range", subtitle: "Search", destination: .section(.search), terms: "events years dates", anchor: "Calendar Search Range"),
        .init(id: "general-section", title: "General", subtitle: "", destination: .section(.general), terms: "startup launcher hotkey"),
        .init(id: "appearance-section", title: "Appearance", subtitle: "", destination: .section(.appearance), terms: "theme design"),
        .init(id: "search-section", title: "Search", subtitle: "", destination: .section(.search), terms: "ranking results suggestions"),
        .init(id: "files-section", title: "Files", subtitle: "", destination: .section(.files), terms: "file search folders"),
        .init(id: "calculator", title: "Calculator", subtitle: "", destination: .section(.calculator), terms: "math expression scientific conversion units currency time zone date percent rates"),
        .init(id: "clipboard-section", title: "Clipboard", subtitle: "", destination: .section(.clipboard), terms: "copy paste history"),
        .init(id: "window-management", title: "Window Management", subtitle: "", destination: .section(.windows), terms: "rectangle snap tile resize move window shortcut monitor display larger smaller quarter third sixth nudge almost maximize"),
        .init(id: "actions-section", title: "Actions", subtitle: "", destination: .section(.actions), terms: "commands system power audio"),
        .init(id: "permissions-section", title: "Permissions", subtitle: "", destination: .section(.privacy), terms: "privacy access automation diagnostics"),
        .init(id: "about", title: "About", subtitle: "", destination: .section(.about), terms: "broccoli version updates diagnostics"),
        .init(id: "shortcut", title: "Global Shortcut", subtitle: "General", destination: .section(.general), terms: "hotkey command space registered unavailable", anchor: "Global Shortcut"),
        .init(id: "spotlight-shortcut-setup", title: "Spotlight Shortcut Setup", subtitle: "General", destination: .section(.general), terms: "replace spotlight command space option space global shortcut", anchor: "Spotlight Shortcut Setup"),
        .init(id: "shortcut-help", title: "Shortcut Troubleshooting", subtitle: "General", destination: .shortcutTroubleshooting, terms: "system search conflict keyboard shortcuts recover trouble invalid unavailable having shortcut"),
        .init(id: "login", title: "Launch at Login", subtitle: "General", destination: .section(.general), terms: "startup automatic sign in", anchor: "Launch at Login"),
        .init(id: "design", title: "Launcher Design", subtitle: "Appearance", destination: .section(.appearance), terms: "minimal liquid glass theme", anchor: "Launcher Design"),
        .init(id: "launcher-preview", title: "Launcher Preview", subtitle: "Appearance", destination: .section(.appearance), terms: "sample preview interactive", anchor: "Launcher Preview"),
        .init(id: "color", title: "Color Mode", subtitle: "Appearance", destination: .section(.appearance), terms: "system light dark colour", anchor: "Color Mode"),
        .init(id: "glass-colour", title: "Custom Glass Color", subtitle: "Appearance", destination: .section(.appearance), terms: "liquid glass tint color colour strength transparency", anchor: "Custom Glass Color"),
        .init(id: "glass-color-picker", title: "Glass Color", subtitle: "Appearance", destination: .section(.appearance), terms: "colour picker", anchor: "Custom Glass Color"),
        .init(id: "tint-strength", title: "Tint Strength", subtitle: "Appearance", destination: .section(.appearance), terms: "glass colour color opacity transparency", anchor: "Custom Glass Color"),
        .init(id: "visible-results", title: "Visible Results", subtitle: "Appearance", destination: .section(.appearance), terms: "rows count scroll list", anchor: "Visible Results"),
        .init(id: "display", title: "Display", subtitle: "Appearance", destination: .section(.appearance), terms: "screen active primary pointer monitor", anchor: "Display"),
        .init(id: "position", title: "Launcher Position", subtitle: "Appearance", destination: .section(.appearance), terms: "display and position move drag location", anchor: "Display"),
        .init(id: "main-search-results", title: "Main Search Results", subtitle: "Appearance", destination: .section(.appearance), terms: "sources categories default launcher", anchor: "Main Search Results"),
        .init(id: "main-search-apps", title: "Apps", subtitle: "Appearance", destination: .section(.appearance), terms: "applications main search results", anchor: "Apps"),
        .init(id: "main-search-settings", title: "System Settings", subtitle: "Appearance", destination: .section(.appearance), terms: "main search results panes", anchor: "System Settings"),
        .init(id: "main-search-files", title: "Files and Folders", subtitle: "Appearance", destination: .section(.appearance), terms: "main search results", anchor: "Files and Folders"),
        .init(id: "main-search-clipboard", title: "Clipboard Items", subtitle: "Appearance", destination: .section(.appearance), terms: "main search results clipboard history", anchor: "Clipboard Items"),
        .init(id: "show-subtitles-for", title: "Show Subtitles For", subtitle: "Appearance", destination: .section(.appearance), terms: "result details locations", anchor: "Show Subtitles For"),
        .init(id: "result-shortcuts", title: "Show Keyboard Shortcuts", subtitle: "Appearance", destination: .section(.appearance), terms: "result numbers keys", anchor: "Show Keyboard Shortcuts"),
        .init(id: "sources", title: "Result Sources", subtitle: "Search", destination: .section(.search), terms: "applications system settings actions", anchor: "Applications"),
        .init(id: "application-source", title: "Applications", subtitle: "Search", destination: .section(.search), terms: "apps result source", anchor: "Applications"),
        .init(id: "settings-source", title: "System Settings", subtitle: "Search", destination: .section(.search), terms: "macos panes destinations source", anchor: "System Settings"),
        .init(id: "action-source", title: "System Actions", subtitle: "Search", destination: .section(.search), terms: "commands result source", anchor: "System Actions"),
        .init(id: "recent-selections", title: "Recent Selections", subtitle: "Search", destination: .section(.search), terms: "recents suggestions empty query", anchor: "Recent Selections"),
        .init(id: "ranking", title: "Adaptive Ranking", subtitle: "Search", destination: .section(.search), terms: "recent selections learned usage", anchor: "Adaptive Ranking"),
        .init(id: "web-search", title: "Web Search", subtitle: "Search", destination: .section(.search), terms: "google duckduckgo internet browser fallback no results", anchor: "Web Search"),
        .init(id: "file-search", title: "Enable File Search", subtitle: "Files", destination: .section(.files), terms: "find system search metadata filename folder", anchor: "Enable File Search"),
        .init(id: "file-prefixes", title: "Search Prefixes", subtitle: "Files", destination: .section(.files), terms: "f find space", anchor: "Search Prefixes"),
        .init(id: "file-scope", title: "Search Scope", subtitle: "Files", destination: .section(.files), terms: "search locations home mounted volumes only these folders scope", anchor: "Search Scope"),
        .init(id: "file-types", title: "File Types", subtitle: "Files", destination: .section(.files), terms: "file extensions filter png jpeg jpg mp4 pdf docx ppt pptx images documents videos", anchor: "File Types"),
        .init(id: "file-include-folders", title: "Include Folders", subtitle: "Files", destination: .section(.files), terms: "file search directory folder results", anchor: "Include Folders"),
        .init(id: "file-add-folder", title: "Search Folders", subtitle: "Files", destination: .section(.files), terms: "add folder allow access locate remove", anchor: "Search Folders"),
        .init(id: "excluded-locations", title: "Excluded Locations", subtitle: "Files", destination: .excludedLocations, terms: "hidden library system inaccessible application bundles"),
        .init(id: "calculator-enabled", title: "Enable Calculator", subtitle: "Calculator", destination: .section(.calculator), terms: "math expressions automatic detect", anchor: "Enable Calculator"),
        .init(id: "digits", title: "Significant Digits", subtitle: "Calculator", destination: .section(.calculator), terms: "precision decimals rounding formatting", anchor: "Significant Digits"),
        .init(id: "grouping", title: "Grouping Separators", subtitle: "Calculator", destination: .section(.calculator), terms: "thousands comma regional formatting", anchor: "Grouping Separators"),
        .init(id: "tax-tip", title: "Tax or Tip Rate", subtitle: "Calculator", destination: .section(.calculator), terms: "vat percent percentage", anchor: "Tax or Tip Rate"),
        .init(id: "gallon", title: "Gallon", subtitle: "Calculator", destination: .section(.calculator), terms: "imperial us automatic units", anchor: "Gallon"),
        .init(id: "pixels-inch", title: "Pixels per Inch", subtitle: "Calculator", destination: .section(.calculator), terms: "ppi dpi screen resolution units", anchor: "Pixels per Inch"),
        .init(id: "font-size", title: "Base Font Size", subtitle: "Calculator", destination: .section(.calculator), terms: "em rem px pixels units", anchor: "Base Font Size"),
        .init(id: "natural-phrasing", title: "Natural Phrasing", subtitle: "Calculator", destination: .section(.calculator), terms: "apple intelligence model language wording", anchor: "Natural Phrasing"),
        .init(id: "home-currency", title: "Home Currency", subtitle: "Calculator", destination: .section(.calculator), terms: "automatic locale usd eur gbp inr jpy cad aud", anchor: "Home Currency"),
        .init(id: "extra-currency", title: "Extra Currency", subtitle: "Calculator", destination: .section(.calculator), terms: "secondary automatic usd eur gbp inr jpy cad aud", anchor: "Extra Currency"),
        .init(id: "currency-rates", title: "Currency Rates", subtitle: "Calculator", destination: .section(.calculator), terms: "download daily provider date snapshot freshness stale offline status", anchor: "Currency Rates"),
        .init(id: "calculator-supported", title: "Supported Calculations", subtitle: "Calculator", destination: .section(.calculator), terms: "arithmetic scientific functions length area volume mass temperature time speed angle data size percentages dates time zones currency example", anchor: "Supported"),
        .init(id: "clipboard", title: "Clipboard History", subtitle: "Clipboard", destination: .section(.clipboard), terms: "copy paste encrypted capture enable", anchor: "Clipboard History"),
        .init(id: "retention", title: "Retention", subtitle: "Clipboard", destination: .section(.clipboard), terms: "history days expiration", anchor: "Retention"),
        .init(id: "maximum-items", title: "Maximum Items", subtitle: "Clipboard", destination: .section(.clipboard), terms: "history count limit capacity", anchor: "Maximum Items"),
        .init(id: "capture-text", title: "Plain & Rich Text", subtitle: "Clipboard", destination: .section(.clipboard), terms: "capture content types", anchor: "Plain & Rich Text"),
        .init(id: "capture-links", title: "Links", subtitle: "Clipboard", destination: .section(.clipboard), terms: "urls capture content types", anchor: "Links"),
        .init(id: "capture-files", title: "Files", subtitle: "Clipboard", destination: .section(.clipboard), terms: "capture content types", anchor: "Files"),
        .init(id: "capture-images", title: "Images", subtitle: "Clipboard", destination: .section(.clipboard), terms: "pictures capture content types", anchor: "Images"),
        .init(id: "ignored-apps", title: "Ignored Applications", subtitle: "Clipboard", destination: .ignoredApplications, terms: "password concealed sensitive apps protection"),
        .init(id: "concealed-content", title: "Sensitive Content", subtitle: "Clipboard", destination: .section(.clipboard), terms: "concealed password capture privacy", anchor: "Sensitive Content"),
        .init(id: "temporary-content", title: "Temporary Content", subtitle: "Clipboard", destination: .section(.clipboard), terms: "transient capture privacy", anchor: "Temporary Content"),
        .init(id: "generated-content", title: "Automatically Generated Content", subtitle: "Clipboard", destination: .section(.clipboard), terms: "autogenerated capture privacy", anchor: "Automatically Generated Content"),
        .init(id: "clear-clipboard", title: "Clear Clipboard History", subtitle: "Clipboard", destination: .section(.clipboard), terms: "delete permanently remove encrypted items", anchor: "Clear Clipboard History"),
        .init(id: "window-shortcuts", title: "Enable Window Shortcuts", subtitle: "Window Management", destination: .section(.windows), terms: "global keys hotkeys", anchor: "Enable Window Shortcuts"),
        .init(id: "reset-shortcuts", title: "Reset Shortcuts…", subtitle: "Window Management", destination: .section(.windows), terms: "reset shortcuts to defaults restore default keys mappings", anchor: "Reset Shortcuts…"),
        .init(id: "resize-step", title: "Resize Step", subtitle: "Window Management", destination: .section(.windows), terms: "larger smaller points size", anchor: "Resize Step"),
        .init(id: "almost-maximize", title: "Almost Maximize", subtitle: "Window Management", destination: .section(.windows), terms: "fraction percentage screen fill", anchor: "Almost Maximize"),
        .init(id: "screen-gap", title: "Screen Edge Gap", subtitle: "Window Management", destination: .section(.windows), terms: "space padding margin", anchor: "Screen Edge Gap"),
        .init(id: "window-gap", title: "Gap Between Windows", subtitle: "Window Management", destination: .section(.windows), terms: "space padding side by side", anchor: "Gap Between Windows"),
        .init(id: "repeat-behavior", title: "When Pressed Again", subtitle: "Window Management", destination: .section(.windows), terms: "repeat behavior cycle sizes halves thirds do nothing", anchor: "When Pressed Again"),
        .init(id: "drag-snap", title: "Snap by Dragging", subtitle: "Window Management", destination: .section(.windows), terms: "screen edges corners macos tiling", anchor: "Snap by Dragging"),
        .init(id: "window-ignored-apps", title: "Ignored Applications", subtitle: "Window Management", destination: .section(.windows), terms: "apps ignore shortcuts snapping exclude", anchor: "Ignored Applications"),
        .init(id: "appearance-actions", title: "Appearance and Audio Actions", subtitle: "Actions", destination: .section(.actions), terms: "dark mode volume mute screen saver", anchor: "Switch Light / Dark Mode"),
        .init(id: "power-actions", title: "Power Actions", subtitle: "Actions", destination: .section(.actions), terms: "sleep restart shutdown log out", anchor: "Sleep"),
        .init(id: "automation", title: "Automation", subtitle: "Permissions", destination: .automation, terms: "system events permission denied"),
        .init(id: "permissions-window-control", title: "Window Control", subtitle: "Permissions", destination: .section(.privacy), terms: "accessibility access status", anchor: "Window Control"),
        .init(id: "permissions-files", title: "Files & Folders", subtitle: "Permissions", destination: .section(.privacy), terms: "access search permissions", anchor: "Files & Folders"),
        .init(id: "github", title: "GitHub", subtitle: "About", destination: .section(.about), terms: "downloads release notes support", anchor: "GitHub"),
        .init(id: "diagnostics", title: "Export Diagnostics", subtitle: "Permissions", destination: .section(.privacy), terms: "local json errors performance report", anchor: "Export Diagnostics"),
        .init(id: "version", title: "Version", subtitle: "About", destination: .section(.about), terms: "build number broccoli information", anchor: "Version"),
    ] + LauncherSubtitleKind.allCases.map { kind in
        .init(id: "subtitles-\(kind.id)", title: kind.title, subtitle: "Appearance",
              destination: .section(.appearance), terms: "show subtitles result details locations",
              anchor: "Show Subtitles For")
    } + ActionRegistry.definitions.filter { !$0.id.hasPrefix("window.") }.map { definition in
        Self(
            id: "action-setting-\(definition.id)",
            title: definition.title,
            subtitle: "Actions",
            destination: .section(.actions),
            terms: definition.aliases.joined(separator: " "),
            anchor: definition.title
        )
    } + WindowAction.available.map { action in
        Self(
            id: "window-setting-\(action.rawValue)",
            title: action.title,
            subtitle: "Window Management",
            destination: .section(.windows),
            terms: action.aliases.joined(separator: " "),
            anchor: action.title
        )
    }

    func matches(_ query: String) -> Bool { score(for: Self.words(in: query)) != nil }

    static func results(for query: String, in items: [Self] = all) -> [Self] {
        let words = words(in: query)
        guard !words.isEmpty else { return [] }
        var ranked: [(item: Self, score: Int, index: Int)] = []
        for (index, item) in items.enumerated() {
            if let score = item.score(for: words) {
                ranked.append((item: item, score: score, index: index))
            }
        }
        ranked.sort {
            $0.score == $1.score ? $0.index < $1.index : $0.score < $1.score
        }
        // A single letter should find visible titles, not every hidden help keyword.
        if (words.count == 1 && words[0].count == 1) || ranked.contains(where: { $0.score <= 20 }) {
            ranked.removeAll { $0.score > 20 }
        }
        return ranked.map { $0.item }
    }

    private func score(for query: [String]) -> Int? {
        guard !query.isEmpty, Self.matches(query, in: allWords) else { return nil }
        if query == titleWords { return 0 }
        if titleWords.starts(with: query) { return 10 }
        if Self.matches(query, in: titleWords) { return 20 }
        if Self.matches(query, in: contextWords) { return 30 }
        return 40
    }

    private static func matches(_ query: [String], in words: [String]) -> Bool {
        query.allSatisfy { part in words.contains { $0.hasPrefix(part) } }
    }

    private static func words(in string: String) -> [String] {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}

/// Search replaces the pane list below the native sidebar search field, as in System Settings.
struct SettingsSearchResultsView: View {
    @Bindable var shell: SettingsShellModel
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if shell.searchResults.isEmpty {
            Text("No Results")
                .foregroundStyle(.secondary)
                .listRowSeparator(.hidden)
        } else {
            ForEach(shell.searchResults) { result in
                let symbolCenter = SettingsSearchInkAlignment.symbolCenter(
                    result.destination.section.symbol, scale: displayScale)
                let textOffsets = SettingsSearchInkAlignment.textBaselineOffsets(
                    title: result.title, subtitle: result.subtitle)
                HStack(alignment: .center, spacing: SettingsShellLayout.searchResultIconSpacing) {
                    SettingsSidebarSymbol(symbol: result.destination.section.symbol,
                        isSelected: shell.selectedSearchResultID == result.id)
                        .frame(width: SettingsShellLayout.sidebarIconCanvasSize,
                               height: SettingsShellLayout.sidebarIconCanvasSize)
                        .alignmentGuide(VerticalAlignment.center) { _ in
                            symbolCenter
                        }
                        .padding(.trailing, SettingsShellLayout.sidebarIconTrailingPadding)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title)
                            .font(.system(size: SettingsShellLayout.searchResultTitleFontSize, weight: .regular))
                            .fontWeight(.regular)
                            .lineLimit(2)
                            .foregroundStyle(shell.selectedSearchResultID == result.id ? Color.white : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !result.subtitle.isEmpty {
                            Text(result.subtitle)
                                .font(.system(size: SettingsShellLayout.searchResultContextFontSize, weight: .regular))
                                .fontWeight(.regular)
                                .foregroundStyle(shell.selectedSearchResultID == result.id ? Color.white.opacity(0.85) : Color.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .alignmentGuide(VerticalAlignment.center) { dimensions in
                        (dimensions[.firstTextBaseline] - textOffsets.first
                            + dimensions[.lastTextBaseline] - textOffsets.last) / 2
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.system(size: SettingsShellLayout.searchResultTitleFontSize, weight: .regular))
                .listRowInsets(EdgeInsets(top: SettingsShellLayout.searchResultVerticalPadding, leading: 8,
                                         bottom: SettingsShellLayout.searchResultVerticalPadding, trailing: 8))
                .contentShape(Rectangle())
                .onTapGesture { shell.openSearchResult(result) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { shell.openSearchResult(result) }
                .accessibilityHint("Open in " + result.destination.section.title)
                .tag(result.id)
                .id(result.id)
            }
        }
    }
}
