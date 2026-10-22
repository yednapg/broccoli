@preconcurrency import AppKit
@preconcurrency import Foundation
import BroccoliCore

struct FileSearchItem: Equatable, Sendable {
    let path: String
    let title: String
    let subtitle: String
    let isDirectory: Bool
    let modifiedAt: Date?

    var searchEntry: SearchEntry {
        SearchEntry(
            id: "file:\(path)",
            kind: .file,
            title: title,
            subtitle: subtitle,
            keywords: [],
            iconKey: path,
            target: .file(path: path, isDirectory: isDirectory)
        )
    }
}

enum FileSearchOutcome: Sendable {
    case results([FileSearchItem])
    case restricted(items: [FileSearchItem], issues: [FileSearchAccessIssue], needsFolders: Bool)
    case unavailable

    var items: [FileSearchItem] {
        switch self {
        case .results(let items), .restricted(let items, _, _): items
        case .unavailable: []
        }
    }
}

enum FileSearchPolicy {
    static func isAllowed(
        path: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        searchScopes: [URL]? = nil
    ) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        if let searchScopes,
           !searchScopes.contains(where: { FileSearchFolderAccess.contains(url.path, in: $0.standardizedFileURL.path) }) {
            return false
        }
        let components = url.pathComponents
        guard !components.contains(where: {
            ($0.hasPrefix(".") && $0 != "." && $0 != "..")
                || $0.lowercased().hasSuffix(".app")
        }) else { return false }

        let home = homeDirectory.standardizedFileURL.path
        if url.path == home || url.path.hasPrefix(home + "/") {
            let library = homeDirectory.appendingPathComponent("Library").standardizedFileURL.path
            return url.path != library && !url.path.hasPrefix(library + "/")
        }

        guard url.path.hasPrefix("/Volumes/") else { return false }
        let relativeComponents = Array(components.dropFirst(3))
        let systemRoots: Set<String> = ["System", "Library", "private", "usr", "bin", "sbin"]
        return relativeComponents.first.map { !systemRoots.contains($0) } ?? false
    }
}

private final class MetadataQueryBox: @unchecked Sendable {
    let value: NSMetadataQuery
    init(_ value: NSMetadataQuery) { self.value = value }
}

@MainActor
final class FileSearchService {
    private let metadataQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "dev.gauravpandey.broccoli.file-metadata"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private var pendingTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var activeQuery: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var volumeObservers: [NSObjectProtocol] = []
    private var activeGeneration = 0
    private var lastDeliveredPaths: [String] = []
    private var scopePreferences = FileSearchPreferences()
    private var scopePreparationTask: Task<FileSearchScopeSnapshot, Never>?

    init() {
        refreshSearchScopes()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            volumeObservers.append(center.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSearchScopes() }
            })
        }
    }

    isolated deinit {
        pendingTask?.cancel()
        timeoutTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        activeQuery?.stop()
        volumeObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    func configure(_ preferences: FileSearchPreferences) {
        guard preferences != scopePreferences else { return }
        cancel()
        scopePreferences = preferences
        refreshSearchScopes()
    }

    func search(
        query rawQuery: String,
        generation: Int,
        limit: Int,
        completion: @escaping @MainActor (Int, FileSearchOutcome) -> Void
    ) {
        cancel()
        activeGeneration = generation
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            completion(generation, .results([]))
            return
        }

        pendingTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(25))
            } catch {
                return
            }
            guard let self, generation == self.activeGeneration else { return }
            guard let scopes = await self.scopePreparationTask?.value,
                  generation == self.activeGeneration, !Task.isCancelled else { return }
            let home = FileManager.default.homeDirectoryForCurrentUser
            let roots = FileSearchFolderAccess.accessRoots(scopes: scopes.urls, home: home)
            let accessIssues = await Task.detached(priority: .userInitiated) {
                roots.compactMap { root in
                    // A standard home folder that does not exist is not a broken choice.
                    if !FileManager.default.fileExists(atPath: root.path),
                       ["Desktop", "Documents", "Downloads"].contains(root.lastPathComponent),
                       root.deletingLastPathComponent() == home { return nil as FileSearchAccessIssue? }
                    return FileSearchFolderAccess.issue(for: root)
                }
            }.value
            guard generation == self.activeGeneration, !Task.isCancelled else { return }
            let issues = scopes.issues + accessIssues
            let needsFolders = self.scopePreferences.scope == .selectedFolders && self.scopePreferences.folders.isEmpty
            if !issues.isEmpty || needsFolders {
                self.deliverIfChanged([], issues: issues, needsFolders: needsFolders,
                                      generation: generation, completion: completion)
            }
            guard !scopes.urls.isEmpty else { return }
            self.startMetadataQuery(
                text: query,
                generation: generation,
                limit: limit,
                scopes: scopes,
                accessRoots: roots,
                issues: issues,
                completion: completion
            )
        }
    }

    func cancel() {
        activeGeneration &+= 1
        pendingTask?.cancel()
        pendingTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        activeQuery?.stop()
        activeQuery = nil
        lastDeliveredPaths = []
    }

    private func startMetadataQuery(
        text: String,
        generation: Int,
        limit: Int,
        scopes: FileSearchScopeSnapshot,
        accessRoots: [URL],
        issues: [FileSearchAccessIssue],
        completion: @escaping @MainActor (Int, FileSearchOutcome) -> Void
    ) {
        let query = NSMetadataQuery()
        query.operationQueue = metadataQueue
        query.notificationBatchingInterval = 0.05
        // Scope discovery can touch Disk Arbitration and volume resource properties. Keep a
        // prepared URL-only snapshot so the per-keystroke file-search path never does that
        // synchronous work on the main actor.
        query.searchScopes = scopes.urls
        query.predicate = NSCompoundPredicate(orPredicateWithSubpredicates: [
            NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, text),
            NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemPathKey, text),
        ])
        activeQuery = query
        let queryBox = MetadataQueryBox(query)
        let queryIdentifier = ObjectIdentifier(query)

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .NSMetadataQueryGatheringProgress,
            object: query,
            queue: metadataQueue
        ) { [weak self, queryBox] _ in
            let query = queryBox.value
            query.disableUpdates()
            let values = query.results
            query.enableUpdates()
            let batch = Self.makeItems(from: values, searchText: text, limit: limit,
                                       scopes: scopes.urls, accessRoots: accessRoots)
            guard !batch.items.isEmpty || !batch.issues.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self,
                      generation == self.activeGeneration,
                      self.activeQuery.map(ObjectIdentifier.init) == queryIdentifier else { return }
                self.deliverIfChanged(batch.items, issues: issues + batch.issues,
                                      generation: generation, completion: completion)
            }
        })

        observers.append(center.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: query,
            queue: metadataQueue
        ) { [weak self, queryBox] _ in
            let query = queryBox.value
            query.disableUpdates()
            let values = query.results
            query.stop()
            let batch = Self.makeItems(from: values, searchText: text, limit: limit,
                                       scopes: scopes.urls, accessRoots: accessRoots)
            Task { @MainActor [weak self] in
                guard let self,
                      generation == self.activeGeneration,
                      self.activeQuery.map(ObjectIdentifier.init) == queryIdentifier else { return }
                self.observers.forEach(NotificationCenter.default.removeObserver)
                self.observers.removeAll()
                self.activeQuery = nil
                self.timeoutTask?.cancel()
                self.timeoutTask = nil
                self.deliverIfChanged(batch.items, issues: issues + batch.issues,
                                      generation: generation, completion: completion, force: true)
            }
        })

        guard query.start() else {
            cancel()
            activeGeneration = generation
            completion(generation, .unavailable)
            return
        }
        timeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, generation == self.activeGeneration,
                  self.activeQuery.map(ObjectIdentifier.init) == queryIdentifier else { return }
            self.cancel()
            self.activeGeneration = generation
            completion(generation, .unavailable)
        }
    }

    private func deliverIfChanged(
        _ items: [FileSearchItem],
        issues: [FileSearchAccessIssue] = [],
        needsFolders: Bool = false,
        generation: Int,
        completion: @escaping @MainActor (Int, FileSearchOutcome) -> Void,
        force: Bool = false
    ) {
        var seen = Set<String>()
        let issues = issues.filter { seen.insert($0.path).inserted }
        let paths = items.map(\.path) + issues.map { "issue:\($0.path):\($0.reason)" }
            + (needsFolders ? ["needs-folders"] : [])
        guard force || paths != lastDeliveredPaths else { return }
        lastDeliveredPaths = paths
        completion(generation, issues.isEmpty && !needsFolders ? .results(items)
                   : .restricted(items: items, issues: issues, needsFolders: needsFolders))
    }

    private func refreshSearchScopes() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let preferences = scopePreferences
        scopePreparationTask = Task.detached(priority: .utility) {
            var urls: [URL] = []
            var accessed: [URL] = []
            var issues: [FileSearchAccessIssue] = []
            for folder in preferences.folders {
                do {
                    var stale = false
                    let url = try URL(resolvingBookmarkData: folder.bookmark,
                                      options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
                    guard FileSearchPolicy.isAllowed(path: url.resolvingSymlinksInPath().path) else {
                        if preferences.scope == .selectedFolders {
                            issues.append(.init(path: folder.path, reason: .unavailable))
                        }
                        continue
                    }
                    if url.startAccessingSecurityScopedResource() { accessed.append(url) }
                    if preferences.scope == .selectedFolders { urls.append(url.standardizedFileURL) }
                } catch {
                    if preferences.scope == .selectedFolders {
                        issues.append(.init(path: folder.path, reason: .accessRequired))
                    }
                }
            }
            if preferences.scope == .allLocations { urls = Self.discoverSearchScopes(home: home) }
            return FileSearchScopeSnapshot(urls: urls, issues: issues, accessedURLs: accessed)
        }
    }

    nonisolated private static func discoverSearchScopes(home: URL) -> [URL] {
        var scopes = [home]
        let keys: [URLResourceKey] = [.volumeIsBrowsableKey, .volumeIsRemovableKey]
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) ?? []
        for volume in volumes {
            guard volume.path.hasPrefix("/Volumes/") else { continue }
            let values = try? volume.resourceValues(forKeys: Set(keys))
            guard values?.volumeIsBrowsable != false else { continue }
            scopes.append(volume)
        }
        return scopes
    }

    nonisolated private static func makeItems(
        from values: [Any],
        searchText: String,
        limit: Int,
        scopes: [URL],
        accessRoots: [URL]
    ) -> (items: [FileSearchItem], issues: [FileSearchAccessIssue]) {
        var seen: Set<String> = []
        var issues: [String: FileSearchAccessIssue] = [:]
        var ranked: [(item: FileSearchItem, score: Int)] = []
        ranked.reserveCapacity(min(values.count, 200))

        for value in values {
            guard let metadata = value as? NSMetadataItem,
                  let rawPath = metadata.value(forAttribute: NSMetadataItemPathKey) as? String else {
                continue
            }
            let path = URL(fileURLWithPath: rawPath).standardizedFileURL.path
            guard seen.insert(path).inserted, FileSearchPolicy.isAllowed(path: path, searchScopes: scopes) else { continue }
            let url = URL(fileURLWithPath: path)
            let resourceValues = try? url.resourceValues(forKeys: [.isDirectoryKey, .isReadableKey])
            guard resourceValues?.isReadable == true else {
                let root = accessRoots.first { FileSearchFolderAccess.contains(path, in: $0.path) }
                    ?? url.deletingLastPathComponent()
                issues[root.path] = .init(path: root.path, reason: .accessRequired)
                continue
            }
            let title = (metadata.value(forAttribute: NSMetadataItemDisplayNameKey) as? String)
                ?? url.lastPathComponent
            guard !title.isEmpty else { continue }
            let modifiedAt = metadata.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
            let item = FileSearchItem(
                path: path,
                title: title,
                subtitle: url.deletingLastPathComponent().path,
                isDirectory: resourceValues?.isDirectory == true,
                modifiedAt: modifiedAt
            )
            ranked.append((item, score(item: item, query: searchText)))
        }

        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.item.modifiedAt != rhs.item.modifiedAt {
                return (lhs.item.modifiedAt ?? .distantPast) > (rhs.item.modifiedAt ?? .distantPast)
            }
            let order = lhs.item.title.localizedStandardCompare(rhs.item.title)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.item.path < rhs.item.path
        }
        return (Array(ranked.prefix(max(1, limit)).map(\.item)), issues.values.sorted { $0.path < $1.path })
    }

    nonisolated private static func score(item: FileSearchItem, query: String) -> Int {
        let normalizedQuery = SearchNormalizer.normalize(query)
        let normalizedTitle = SearchNormalizer.normalize(item.title)
        let normalizedPath = SearchNormalizer.normalize(item.path)
        if normalizedTitle == normalizedQuery { return 1_000 }
        if normalizedTitle.hasPrefix(normalizedQuery) { return 800 }
        if SearchNormalizer.tokens(item.title).contains(where: { $0.hasPrefix(normalizedQuery) }) {
            return 650
        }
        if SearchNormalizer.acronym(item.title).hasPrefix(normalizedQuery) { return 600 }
        if normalizedTitle.contains(normalizedQuery) { return 450 }
        if normalizedPath.contains(normalizedQuery) { return 250 }
        return 0
    }
}
