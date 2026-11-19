import BroccoliCore

/// Describes the selected result's existing Return action without changing execution.
enum LauncherReturnHint {
    static func phrase(for target: ExecutableTarget) -> String? {
        switch target {
        case .calculator, .clipboardItem: "Copy"
        case .clipboardCommand, .file, .appContent: "Open"
        default: nil
        }
    }

    static func badge(for target: ExecutableTarget, selected: Bool, numeric: String?) -> String? {
        if case .clipboardItem = target { return selected ? "↩ Copy" : nil }
        guard selected, let phrase = phrase(for: target) else { return numeric }
        return "↩ \(phrase)"
    }
}
