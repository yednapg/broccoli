import BroccoliCore
import Foundation

enum LauncherDesign: String, Codable, CaseIterable, Identifiable, Sendable {
    case minimal
    case liquidGlass

    var id: String { rawValue }
    var title: String {
        switch self {
        case .minimal: "Minimal"
        case .liquidGlass: "Liquid Glass"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        self = Self(rawValue: rawValue) ?? .liquidGlass
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

enum LauncherAppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum LauncherScreenPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case active
    case pointer
    case primary

    var id: String { rawValue }
    var title: String {
        switch self {
        case .active: "Active display"
        case .pointer: "Display under pointer"
        case .primary: "Primary display"
        }
    }
}

/// Portable sRGB components keep colour preferences independent of AppKit archives.
struct LauncherGlassColourPreferences: Codable, Equatable, Sendable {
    var enabled = false
    var red = 0.2
    var green = 0.45
    var blue = 0.9
    var strength = 0.5

    mutating func sanitize() {
        red = Self.component(red, fallback: 0.2)
        green = Self.component(green, fallback: 0.45)
        blue = Self.component(blue, fallback: 0.9)
        strength = Self.component(strength, fallback: 0.5)
    }

    private static func component(_ value: Double, fallback: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : fallback
    }
}

enum LauncherSubtitleKind: String, CaseIterable, Identifiable, Sendable {
    case apps, settings, files, folders, actions, calculator, clipboard

    static let defaults: Set<Self> = [.files, .folders]
    var id: String { rawValue }

    var menuTitle: String {
        switch self {
        case .apps: "Apps"
        case .settings: "System Settings"
        case .files: "Files"
        case .folders: "Folders"
        case .actions: "Actions"
        case .calculator: "Calculator"
        case .clipboard: "Clipboard"
        }
    }

    static func selectionSummary(for selection: Set<Self>) -> String {
        switch selection.count {
        case 0: "None"
        case allCases.count: "All"
        case 1...2: allCases.filter(selection.contains).map(\.menuTitle).joined(separator: ", ")
        default: "\(selection.count) selected"
        }
    }

    var title: String {
        switch self {
        case .apps: "App Subtitles"
        case .settings: "System Settings Subtitles"
        case .files: "File Subtitles"
        case .folders: "Folder Subtitles"
        case .actions: "Action Subtitles"
        case .calculator: "Calculator Subtitles"
        case .clipboard: "Clipboard Subtitles"
        }
    }

    init?(entry: SearchEntry) {
        switch entry.kind {
        case .application: self = .apps
        case .systemSetting: self = .settings
        case .file:
            guard case .file(_, let isDirectory) = entry.target else { return nil }
            self = isDirectory ? .folders : .files
        case .action: self = .actions
        case .calculator: self = .calculator
        case .clipboard: self = .clipboard
        case .webSearch, .status, .appContent: return nil
        }
    }
}

struct LauncherAppearancePreferences: Codable, Equatable, Sendable {
    var design: LauncherDesign
    var mode: LauncherAppearanceMode
    var visibleResultCount: Int
    var screen: LauncherScreenPreference
    /// Remaining-width fraction of the panel's leading edge in the visible frame. `0.5` is centered.
    var originX: Double
    /// Top-edge inset as a fraction of the visible frame height. Migrated from the retired `verticalPosition`.
    var originY: Double
    var subtitleKinds = LauncherSubtitleKind.defaults
    var includesFilesInMainSearch = true
    var includesClipboardInMainSearch = false
    var showsShortcuts: Bool
    var glassColour = LauncherGlassColourPreferences()

    static let defaultOriginX: Double = 0.5
    static let defaultOriginY: Double = 0.18

    static func defaults(design: LauncherDesign = .liquidGlass) -> Self {
        Self(
            design: design,
            mode: .system,
            visibleResultCount: 7,
            screen: .active,
            originX: defaultOriginX,
            originY: defaultOriginY,
            showsShortcuts: true
        )
    }

    mutating func sanitize() {
        glassColour.sanitize()
        visibleResultCount = min(10, max(3, visibleResultCount))
        originX = Self.sanitizedOrigin(originX, fallback: Self.defaultOriginX)
        originY = Self.sanitizedOrigin(originY, fallback: Self.defaultOriginY)
    }

    private static func sanitizedOrigin(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(1, max(0, value))
    }

    private enum CodingKeys: String, CodingKey {
        case design, mode, visibleResultCount, screen
        case originX, originY, verticalPosition
        case showsSubtitles, subtitleKinds, showsShortcuts, glassColour
        case includesFilesInMainSearch, includesClipboardInMainSearch
    }

    init(
        design: LauncherDesign,
        mode: LauncherAppearanceMode,
        visibleResultCount: Int,
        screen: LauncherScreenPreference,
        originX: Double,
        originY: Double,
        showsShortcuts: Bool
    ) {
        self.design = design
        self.mode = mode
        self.visibleResultCount = visibleResultCount
        self.screen = screen
        self.originX = originX
        self.originY = originY
        self.showsShortcuts = showsShortcuts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        design = try container.decodeIfPresent(LauncherDesign.self, forKey: .design) ?? .liquidGlass
        mode = try container.decodeIfPresent(LauncherAppearanceMode.self, forKey: .mode) ?? .system
        visibleResultCount = try container.decodeIfPresent(Int.self, forKey: .visibleResultCount) ?? 7
        screen = try container.decodeIfPresent(LauncherScreenPreference.self, forKey: .screen) ?? .active
        if let kinds = try? container.decode([String].self, forKey: .subtitleKinds) {
            subtitleKinds = Set(kinds.compactMap(LauncherSubtitleKind.init(rawValue:)))
        } else if (try? container.decode(Bool.self, forKey: .showsSubtitles)) == false {
            subtitleKinds = []
        }
        includesFilesInMainSearch = (try? container.decode(Bool.self, forKey: .includesFilesInMainSearch)) ?? true
        includesClipboardInMainSearch = (try? container.decode(Bool.self, forKey: .includesClipboardInMainSearch)) ?? false
        showsShortcuts = try container.decodeIfPresent(Bool.self, forKey: .showsShortcuts) ?? true
        // A damaged optional customization must not reset unrelated appearance choices.
        glassColour = (try? container.decode(LauncherGlassColourPreferences.self, forKey: .glassColour))
            ?? LauncherGlassColourPreferences()
        let decodedX = try container.decodeIfPresent(Double.self, forKey: .originX)
        let decodedY = try container.decodeIfPresent(Double.self, forKey: .originY)
        let legacyY = try container.decodeIfPresent(Double.self, forKey: .verticalPosition)
        originX = decodedX ?? Self.defaultOriginX
        originY = decodedY ?? legacyY ?? Self.defaultOriginY
        sanitize()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(design, forKey: .design)
        try container.encode(mode, forKey: .mode)
        try container.encode(visibleResultCount, forKey: .visibleResultCount)
        try container.encode(screen, forKey: .screen)
        try container.encode(originX, forKey: .originX)
        try container.encode(originY, forKey: .originY)
        try container.encode(subtitleKinds.map(\.rawValue).sorted(), forKey: .subtitleKinds)
        try container.encode(includesFilesInMainSearch, forKey: .includesFilesInMainSearch)
        try container.encode(includesClipboardInMainSearch, forKey: .includesClipboardInMainSearch)
        try container.encode(showsShortcuts, forKey: .showsShortcuts)
        try container.encode(glassColour, forKey: .glassColour)
    }
}

struct FileSearchPreferences: Codable, Equatable, Sendable {
    var enabled = true
    var scope: FileSearchScope = .allLocations
    var folders: [FileSearchFolder] = []
    var typeFilter = FileSearchTypeFilter()

    init(enabled: Bool = true, scope: FileSearchScope = .allLocations, folders: [FileSearchFolder] = []) {
        self.enabled = enabled
        self.scope = scope
        self.folders = folders
        sanitize()
    }

    private enum CodingKeys: String, CodingKey { case enabled, scope, folders, typeFilter }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? values.decode(Bool.self, forKey: .enabled)) ?? true
        let rawScope = try? values.decode(String.self, forKey: .scope)
        // An invalid restricted scope must never widen a search to the whole home folder.
        scope = values.contains(.scope) ? rawScope.flatMap(FileSearchScope.init(rawValue:)) ?? .selectedFolders : .allLocations
        folders = (try? values.decode([FileSearchFolder].self, forKey: .folders)) ?? []
        typeFilter = (try? values.decode(FileSearchTypeFilter.self, forKey: .typeFilter)) ?? .init()
        sanitize()
    }

    mutating func sanitize() {
        typeFilter.extensions = FileSearchTypeFilter.normalized(typeFilter.extensions)
        var seen = Set<String>()
        folders = folders.compactMap { folder in
            guard folder.path.hasPrefix("/"), !folder.bookmark.isEmpty else { return nil }
            let path = URL(fileURLWithPath: folder.path).standardizedFileURL.path
            guard seen.insert(path).inserted else { return nil }
            return FileSearchFolder(path: path, bookmark: folder.bookmark)
        }
    }

    mutating func remember(_ folder: FileSearchFolder) {
        folders.removeAll { $0.path == folder.path }
        folders.append(folder)
        sanitize()
    }
}

struct FileSearchTypeFilter: Codable, Equatable, Sendable {
    var mode: Mode = .all
    var extensions: [String] = []
    var includesFolders = true
    var isRestricted: Bool { mode == .selected || !includesFolders }

    enum Mode: String, Codable, CaseIterable, Identifiable, Sendable {
        case all, selected
        var id: String { rawValue }
        var title: String { self == .all ? "All file types" : "Selected extensions" }
    }

    static func normalized(_ entries: [String]) -> [String] {
        var seen = Set<String>()
        for entry in entries {
            let token = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = token.hasPrefix(".") ? String(token.dropFirst()) : token
            guard (1...24).contains(value.utf8.count),
                  value.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
            else { continue }
            seen.insert(value)
            if seen.count == 40 { break }
        }
        return seen.sorted()
    }

    static func parse(_ text: String) -> [String] {
        normalized(text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init))
    }

    func includes(fileExtension: String, isDirectory: Bool) -> Bool {
        if isDirectory { return includesFolders }
        return mode == .all || extensions.contains(fileExtension.lowercased())
    }
}

enum FileSearchScope: String, Codable, CaseIterable, Identifiable, Sendable {
    case allLocations, selectedFolders
    var id: String { rawValue }
    var title: String {
        switch self {
        case .allLocations: "Home and mounted volumes"
        case .selectedFolders: "Only these folders"
        }
    }
}

/// Explicitly chosen search locations, not queries or selected search results.
struct FileSearchFolder: Codable, Equatable, Identifiable, Sendable {
    var path: String
    var bookmark: Data
    var id: String { path }
}

struct CalculatorPreferences: Codable, Equatable, Sendable {
    var enabled: Bool
    var significantDigits: Int
    var usesGroupingSeparator: Bool
    var homeCurrencyCode: String
    var secondaryCurrencyCode: String
    var onlineRatesEnabled: Bool
    var naturalPhrasingEnabled: Bool
    var taxPercent: Double
    var choiceMemory: [String: String]
    var gallonChoice: String
    var pixelsPerInch: Double
    var baseFontPixels: Double

    init(
        enabled: Bool = true,
        significantDigits: Int = 12,
        usesGroupingSeparator: Bool = false,
        homeCurrencyCode: String = "",
        secondaryCurrencyCode: String = "",
        onlineRatesEnabled: Bool = true,
        naturalPhrasingEnabled: Bool = true,
        taxPercent: Double = 0,
        choiceMemory: [String: String] = [:],
        gallonChoice: String = "",
        pixelsPerInch: Double = 72,
        baseFontPixels: Double = 16
    ) {
        self.enabled = enabled
        self.significantDigits = significantDigits
        self.usesGroupingSeparator = usesGroupingSeparator
        self.homeCurrencyCode = homeCurrencyCode
        self.secondaryCurrencyCode = secondaryCurrencyCode
        self.onlineRatesEnabled = onlineRatesEnabled
        self.naturalPhrasingEnabled = naturalPhrasingEnabled
        self.taxPercent = taxPercent
        self.choiceMemory = choiceMemory
        self.gallonChoice = gallonChoice
        self.pixelsPerInch = pixelsPerInch
        self.baseFontPixels = baseFontPixels
        sanitize()
    }

    mutating func sanitize() {
        significantDigits = [6, 9, 12].contains(significantDigits) ? significantDigits : 12
        homeCurrencyCode = Self.currencyCode(homeCurrencyCode)
        secondaryCurrencyCode = Self.currencyCode(secondaryCurrencyCode)
        if !taxPercent.isFinite || taxPercent < 0 || taxPercent > 100 { taxPercent = 0 }
        choiceMemory = choiceMemory.filter { $0.key == "percent-pair" && ($0.value == "of" || $0.value == "add") }
        if !["", "us", "imperial"].contains(gallonChoice) { gallonChoice = "" }
        if !pixelsPerInch.isFinite || pixelsPerInch < 36 || pixelsPerInch > 600 { pixelsPerInch = 72 }
        if !baseFontPixels.isFinite || baseFontPixels < 8 || baseFontPixels > 72 { baseFontPixels = 16 }
    }

    mutating func rememberChoice(_ key: String, _ value: String) {
        choiceMemory[key] = value
        sanitize()
    }

    private static func currencyCode(_ value: String) -> String {
        let code = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 3, code.allSatisfy(\.isLetter) else { return "" }
        return code
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, significantDigits, usesGroupingSeparator
        case homeCurrencyCode, secondaryCurrencyCode, onlineRatesEnabled
        case naturalPhrasingEnabled, taxPercent, choiceMemory
        case gallonChoice, pixelsPerInch, baseFontPixels
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        significantDigits = try container.decodeIfPresent(Int.self, forKey: .significantDigits) ?? 12
        usesGroupingSeparator = try container.decodeIfPresent(
            Bool.self,
            forKey: .usesGroupingSeparator
        ) ?? false
        homeCurrencyCode = try container.decodeIfPresent(String.self, forKey: .homeCurrencyCode) ?? ""
        secondaryCurrencyCode = try container.decodeIfPresent(String.self, forKey: .secondaryCurrencyCode) ?? ""
        onlineRatesEnabled = try container.decodeIfPresent(Bool.self, forKey: .onlineRatesEnabled) ?? true
        naturalPhrasingEnabled = try container.decodeIfPresent(Bool.self, forKey: .naturalPhrasingEnabled) ?? true
        taxPercent = try container.decodeIfPresent(Double.self, forKey: .taxPercent) ?? 0
        choiceMemory = try container.decodeIfPresent([String: String].self, forKey: .choiceMemory) ?? [:]
        gallonChoice = try container.decodeIfPresent(String.self, forKey: .gallonChoice) ?? ""
        pixelsPerInch = try container.decodeIfPresent(Double.self, forKey: .pixelsPerInch) ?? 72
        baseFontPixels = try container.decodeIfPresent(Double.self, forKey: .baseFontPixels) ?? 16
        sanitize()
    }
}

struct ClipboardPreferences: Codable, Equatable, Sendable {
    var enabled = false
    var retentionDays = 7
    var maximumItems = 500
    var maximumItemBytes = 10 * 1_024 * 1_024
    var capturesText = true
    var capturesURLs = true
    var capturesFiles = true
    var capturesImages = true
    var capturesSensitiveContent = false
    var capturesTemporaryContent = false
    var capturesAutomaticallyGeneratedContent = false
    var ignoredBundleIdentifiers: Set<String> = Self.defaultIgnoredBundleIdentifiers

    static let defaultIgnoredBundleIdentifiers: Set<String> = [
        "com.agilebits.onepassword7",
        "com.1password.1password",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
    ]

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, retentionDays, maximumItems, maximumItemBytes
        case capturesText, capturesURLs, capturesFiles, capturesImages
        case capturesSensitiveContent, capturesTemporaryContent, capturesAutomaticallyGeneratedContent
        case ignoredBundleIdentifiers
    }

    init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        retentionDays = try values.decodeIfPresent(Int.self, forKey: .retentionDays) ?? retentionDays
        maximumItems = try values.decodeIfPresent(Int.self, forKey: .maximumItems) ?? maximumItems
        maximumItemBytes = try values.decodeIfPresent(Int.self, forKey: .maximumItemBytes) ?? maximumItemBytes
        capturesText = try values.decodeIfPresent(Bool.self, forKey: .capturesText) ?? capturesText
        capturesURLs = try values.decodeIfPresent(Bool.self, forKey: .capturesURLs) ?? capturesURLs
        capturesFiles = try values.decodeIfPresent(Bool.self, forKey: .capturesFiles) ?? capturesFiles
        capturesImages = try values.decodeIfPresent(Bool.self, forKey: .capturesImages) ?? capturesImages
        capturesSensitiveContent = try values.decodeIfPresent(Bool.self, forKey: .capturesSensitiveContent) ?? capturesSensitiveContent
        capturesTemporaryContent = try values.decodeIfPresent(Bool.self, forKey: .capturesTemporaryContent) ?? capturesTemporaryContent
        capturesAutomaticallyGeneratedContent = try values.decodeIfPresent(Bool.self, forKey: .capturesAutomaticallyGeneratedContent) ?? capturesAutomaticallyGeneratedContent
        ignoredBundleIdentifiers = try values.decodeIfPresent(Set<String>.self, forKey: .ignoredBundleIdentifiers) ?? ignoredBundleIdentifiers
        sanitize()
    }

    mutating func sanitize() {
        retentionDays = [1, 7, 30].contains(retentionDays) ? retentionDays : 7
        maximumItems = [100, 500, 1_000].contains(maximumItems) ? maximumItems : 500
        maximumItemBytes = 10 * 1_024 * 1_024
    }
}

enum LauncherMode: Equatable, Sendable {
    case main
    case fileSearch(query: String)
    case appSearch(scope: AppSearchScope, query: String)
    case clipboard(query: String)
}
