import BroccoliCore
import Foundation

@MainActor
final class LauncherModeController {
    private(set) var mode: LauncherMode = .main
    private(set) var usesAllFileTypes = false

    func reset() {
        mode = .main
        usesAllFileTypes = false
    }

    func enterApp(_ scope: AppSearchScope) {
        mode = .appSearch(scope: scope, query: "")
        usesAllFileTypes = false
    }

    func enterClipboard() {
        mode = .clipboard(query: "")
        usesAllFileTypes = false
    }

    @discardableResult
    func changeFileTypes(_ usesAllTypes: Bool) -> Bool {
        guard case .fileSearch = mode, usesAllFileTypes != usesAllTypes else { return false }
        usesAllFileTypes = usesAllTypes
        return true
    }

    func update(query: String, fileSearchEnabled: Bool) -> LauncherMode {
        switch mode {
        case .appSearch(let scope, _):
            mode = .appSearch(scope: scope, query: query)
        case .clipboard:
            mode = .clipboard(query: query)
        case .fileSearch:
            mode = .fileSearch(query: query)
        case .main:
            if fileSearchEnabled, let value = Self.fileQuery(from: query) {
                mode = .fileSearch(query: value)
            }
        }
        return mode
    }

    @discardableResult
    func exitSubmode() -> Bool {
        guard mode != .main else { return false }
        reset()
        return true
    }

    static func fileQuery(from rawQuery: String) -> String? {
        let lowered = rawQuery.lowercased()
        if lowered.hasPrefix("f ") { return String(rawQuery.dropFirst(2)) }
        if lowered.hasPrefix("find ") { return String(rawQuery.dropFirst(5)) }
        return nil
    }

    /// The mode Tab enters from a highlighted result, or `nil` when Tab does nothing there.
    /// Only the Clipboard History command leads into a mode; Files starts from typed text.
    nonisolated static func modeEnteredByTab(on entry: SearchEntry) -> LauncherMode? {
        switch entry.target {
        case .clipboardCommand:
            .clipboard(query: "")
        case .application:
            AppSearchRegistry.scope(for: entry).map { .appSearch(scope: $0, query: "") }
        case .setting, .action, .file, .calculator, .clipboardItem, .webSearch, .appContent, .none:
            nil
        }
    }
}

extension LauncherMode {
    /// What searching in this mode is called: the field's accessibility label, and the Tab
    /// hint on a result that enters the mode.
    var searchTitle: String {
        switch self {
        case .main: "Search Broccoli"
        case .fileSearch: "Search Files"
        case .clipboard: "Search Clipboard History"
        case .appSearch(let scope, _): "Search \(scope.title)"
        }
    }
}
