import BroccoliCore
import Foundation

@MainActor
final class LauncherModeController {
    private(set) var mode: LauncherMode = .main

    func reset() { mode = .main }

    func enterClipboard() { mode = .clipboard(query: "") }

    func update(query: String, fileSearchEnabled: Bool) -> LauncherMode {
        switch mode {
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
        mode = .main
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
        case .application, .setting, .action, .file, .calculator, .clipboardItem, .webSearch, .none:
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
        }
    }
}
