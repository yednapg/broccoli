import AppKit
import BroccoliCore
import Foundation

struct FileSearchAccessIssue: Equatable, Sendable {
    enum Reason: Equatable, Sendable { case accessRequired, unavailable }
    let path: String
    let reason: Reason

    var title: String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return reason == .accessRequired ? "Allow access to \(name)…" : "Reconnect \(name)…"
    }
}

/// Retains each successful security scope for as long as its metadata query needs it.
final class FileSearchScopeSnapshot: Sendable {
    let urls: [URL]
    let issues: [FileSearchAccessIssue]
    private let accessedURLs: [URL]

    init(urls: [URL], issues: [FileSearchAccessIssue], accessedURLs: [URL]) {
        self.urls = urls
        self.issues = issues
        self.accessedURLs = accessedURLs
    }

    deinit { accessedURLs.forEach { $0.stopAccessingSecurityScopedResource() } }
}

enum FileSearchFolderAccess {
    nonisolated static func issue(for folder: FileSearchFolder) -> FileSearchAccessIssue? {
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: folder.bookmark,
                              options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
            guard FileSearchPolicy.isAllowed(path: url.resolvingSymlinksInPath().path) else {
                return FileSearchAccessIssue(path: folder.path, reason: .unavailable)
            }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let issue = issue(for: url) {
                return FileSearchAccessIssue(path: folder.path, reason: issue.reason)
            }
            return nil
        } catch {
            return FileSearchAccessIssue(path: folder.path, reason: .accessRequired)
        }
    }

    /// This check does not display a permission dialog or enumerate folder contents.
    nonisolated static func issue(for url: URL) -> FileSearchAccessIssue? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return FileSearchAccessIssue(path: url.path, reason: .unavailable)
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            return FileSearchAccessIssue(path: url.path, reason: .accessRequired)
        }
        return nil
    }

    nonisolated static func contains(_ path: String, in root: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }

    nonisolated static func accessRoots(scopes: [URL], home: URL) -> [URL] {
        var roots = scopes.filter { $0.standardizedFileURL != home.standardizedFileURL }
        if scopes.contains(home) {
            roots += ["Desktop", "Documents", "Downloads"].map { home.appendingPathComponent($0) }
        }
        return roots
    }

    @MainActor
    static func chooseFolders(startingAt url: URL? = nil) -> [FileSearchFolder] {
        let panel = NSOpenPanel()
        panel.title = "Choose Search Folders"
        panel.message = "Allow Broccoli to search filenames, paths, and indexed document contents inside the folders you choose."
        panel.prompt = "Allow Search"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.directoryURL = url
        NSApp.activate()
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { url in
            guard FileSearchPolicy.isAllowed(path: url.resolvingSymlinksInPath().path) else {
                let alert = NSAlert()
                alert.messageText = "Choose a searchable folder"
                alert.informativeText = "Choose a folder in your home folder or a mounted user volume. Hidden folders, Library, system locations, and application bundles stay excluded."
                alert.runModal()
                return nil
            }
            // Keep the Powerbox authorization across launches. A failed bookmark is surfaced
            // to the user instead of storing a path that will silently lose its access.
            do {
                let bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
                return FileSearchFolder(path: url.standardizedFileURL.path, bookmark: bookmark)
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn’t save access to \(url.lastPathComponent)"
                alert.informativeText = error.localizedDescription
                alert.runModal()
                return nil
            }
        }
    }
}

enum FileSearchPresentation {
    static let chooseFoldersAction = "files.choose-folders"
    static let authorizePrefix = "files.authorize:"

    static func results(for outcome: FileSearchOutcome, query: String, limit: Int) -> [RankedResult] {
        let items: [FileSearchItem]
        let recovery: [RankedResult]
        switch outcome {
        case .results(let matches):
            items = matches
            recovery = []
        case .incomplete(let matches):
            items = matches
            recovery = [RankedResult(entry: SearchEntry(id: "file:incomplete", kind: .file,
                title: "Some results are unavailable", subtitle: "Open System Settings to check indexing and search privacy.",
                target: .setting(route: nil)), score: 0)]
        case .restricted(let matches, let issues, let needsFolders):
            items = matches
            recovery = Array(recoveryResults(for: issues, needsFolders: needsFolders).prefix(max(1, min(3, limit))))
        case .unavailable:
            return [RankedResult(entry: SearchEntry(
                id: "file:unavailable", kind: .file, title: "File search is unavailable",
                subtitle: "Open System Settings to check file indexing and search privacy.", iconKey: "file:unavailable",
                target: .setting(route: nil)
            ), score: 0)]
        }
        let matches = items.prefix(max(0, limit - recovery.count)).enumerated().map {
            RankedResult(entry: $0.element.searchEntry, score: 1_000 - $0.offset)
        }
        if !matches.isEmpty || !recovery.isEmpty { return matches + recovery }
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return [RankedResult(entry: SearchEntry(id: "status:no-files", kind: .status,
                    title: "No files found", iconKey: "status:no-files", target: .none), score: 0)]
    }

    static func recoveryResults(for issues: [FileSearchAccessIssue], needsFolders: Bool) -> [RankedResult] {
        if needsFolders {
            return [recovery(id: chooseFoldersAction, title: "Choose folders to search…",
                             subtitle: "Add a folder in Files settings to start searching", path: nil)]
        }
        return issues.map { issue in
            recovery(id: authorizePrefix + issue.path, title: issue.title,
                     subtitle: issue.reason == .accessRequired
                        ? "Choose this folder to allow search. Press Return to continue."
                        : "This folder is unavailable. Choose it again or update Files settings.",
                     path: issue.path)
        }
    }

    private static func recovery(id: String, title: String, subtitle: String, path: String?) -> RankedResult {
        RankedResult(entry: SearchEntry(id: id, kind: .file, title: title, subtitle: subtitle,
                                       iconKey: path ?? NSHomeDirectory(), target: .action(id: id)), score: 0)
    }
}
