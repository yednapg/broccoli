import BroccoliCore
import Foundation

/// Selects information that belongs beside the editable query instead of in the result list.
/// The policy is intentionally pure and allocation-light because it runs for every published
/// search generation.
enum LauncherInlineSuggestionManager {
    static let noResultsEntryID = "status:no-results"
    static let noFilesEntryID = "status:no-files"
    static let emptyClipboardEntryID = "status:clipboard-empty"

    static func suggestion(
        from results: [RankedResult],
        mode: LauncherMode = .main,
        emptyCategory: LauncherResultCategory? = nil,
        calculatorFitsInline: Bool = true
    ) -> RankedResult? {
        switch mode {
        case .main:
            if let suggestion = results.first(where: {
                ($0.entry.id == "calculator:answer" && calculatorFitsInline)
                    || $0.entry.id == noResultsEntryID
            }) {
                return suggestion
            }
            guard results.isEmpty, let emptyCategory else { return nil }
            return RankedResult(
                entry: SearchEntry(
                    id: noResultsEntryID,
                    kind: .status,
                    title: "No matches in \(emptyCategory.title)",
                    target: .none
                ),
                score: 0
            )
        case .appSearch:
            return results.first { $0.entry.kind == .status && $0.entry.target == .none }
        case .fileSearch:
            return results.first { $0.entry.id == noFilesEntryID }
        case .clipboard:
            return results.first { $0.entry.id == emptyClipboardEntryID || $0.entry.id == "status:clipboard-unavailable" }
        }
    }

    static func displayText(for result: RankedResult, query: String) -> String {
        if result.entry.kind == .status { return "— \(result.entry.title)" }
        guard result.entry.kind == .calculator else { return result.entry.title }
        let answer: String
        if let separator = result.entry.title.range(of: " = ", options: .backwards) {
            // Conversion results carry a complete descriptive title for accessibility and
            // execution. Inline, only the converted value belongs after the user's query.
            answer = String(result.entry.title[separator.upperBound...])
        } else {
            answer = result.entry.title
        }
        return query.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("=")
            ? answer
            : "= \(answer)"
    }

    static func presentationText(for result: RankedResult, query: String) -> String {
        displayText(for: result, query: query)
    }

    static func accessibilityLabel(for result: RankedResult, query: String) -> String {
        result.entry.kind == .calculator
            ? "Calculator result \(displayText(for: result, query: query)). Press Return to copy"
            : result.entry.title
    }
}

/// The reference interface's search field speaks for the selected result: its icon replaces the clear
/// button, and the rest of its title follows the typed query. Both are presentation only.
/// The query, ranking, learned usage, and execution never see them.
enum LauncherSearchFieldAccessoryPolicy {
    /// The result the field shows, or `nil`. Only the main Liquid Glass launcher does this;
    /// Files and Clipboard keep the clear button, and an inline calculator answer or
    /// “No results” already occupies the space after the query.
    static func accessoryResult(
        selected: RankedResult?,
        showsAccessories: Bool,
        mode: LauncherMode,
        showsInlineSuggestion: Bool
    ) -> RankedResult? {
        guard showsAccessories, mode == .main, !showsInlineSuggestion,
              let selected, selected.entry.kind != .status,
              selected.entry.kind != .calculator else { return nil }
        return selected
    }

    static func hasVisibleQuery(_ query: String) -> Bool {
        !query.allSatisfy(\.isWhitespace)
    }

    /// The word after the em dash, or `nil` when the result has no clear one.
    static func verb(for kind: SearchKind) -> String? {
        switch kind {
        case .application, .systemSetting, .file, .appContent: "Open"
        case .action, .clipboard, .calculator, .webSearch, .status: nil
        }
    }

    /// Calculator and web-search titles restate the query, so completing them would echo it.
    static func completesTitle(of kind: SearchKind) -> Bool {
        switch kind {
        case .application, .systemSetting, .file, .action, .clipboard, .appContent: true
        case .calculator, .webSearch, .status: false
        }
    }

    /// The part of `title` after the characters `query` stands for, compared the way search
    /// compares names: ignoring case, diacritics, width, and repeated spaces. A trailing
    /// space in the query must meet a space in the title. `nil` when the title does not
    /// start with the query.
    static func remainder(of title: String, after query: String) -> Substring? {
        guard let first = query.first, !first.isWhitespace else { return nil }
        let target = SearchNormalizer.normalize(query)
        guard !target.isEmpty, SearchNormalizer.normalize(title).hasPrefix(target) else { return nil }
        let wantsTrailingSpace = query.last?.isWhitespace == true
        var end = title.startIndex
        while end < title.endIndex {
            end = title.index(after: end)
            let prefix = title[..<end]
            let normalized = SearchNormalizer.normalize(String(prefix))
            guard target.hasPrefix(normalized) else { return nil }
            guard normalized == target else { continue }
            let endsWithSpace = prefix.last?.isWhitespace == true
            if endsWithSpace == wantsTrailingSpace {
                return title[end...]
            }
            if !wantsTrailingSpace { return nil }
        }
        return nil
    }

    /// What follows the typed query: the rest of the title, then “ — ” and the verb. A
    /// title the query already spells out completes with the verb alone.
    static func completionText(title: String, kind: SearchKind, query: String) -> String? {
        guard completesTitle(of: kind), let remainder = remainder(of: title, after: query) else { return nil }
        if let verb = verb(for: kind) { return "\(remainder) — \(verb)" }
        return remainder.isEmpty ? nil : String(remainder)
    }

    /// The completion is a suggestion for the end of the line. It steps aside while the
    /// user composes marked text, selects text, or moves the caret back into the query.
    static func editorAllowsCompletion(
        hasMarkedText: Bool,
        selection: NSRange,
        length: Int
    ) -> Bool {
        !hasMarkedText && selection.length == 0 && selection.location == length
    }
}
