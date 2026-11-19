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
    case incomplete(items: [FileSearchItem])

    var items: [FileSearchItem] {
        switch self {
        case .results(let items), .restricted(let items, _, _), .incomplete(let items): items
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
            let cloudDocuments = library + "/Mobile Documents/com~apple~CloudDocs"
            let cloudStorage = library + "/CloudStorage"
            if FileSearchFolderAccess.contains(url.path, in: cloudDocuments)
                || FileSearchFolderAccess.contains(url.path, in: cloudStorage) { return true }
            return url.path != library && !url.path.hasPrefix(library + "/")
        }

        guard url.path.hasPrefix("/Volumes/") else { return false }
        let relativeComponents = Array(components.dropFirst(3))
        let systemRoots: Set<String> = ["System", "Library", "private", "usr", "bin", "sbin"]
        return relativeComponents.first.map { !systemRoots.contains($0) } ?? false
    }
}

enum FileSearchRequestKind: Sendable {
    case ordinary, dedicated, ordinaryContent, dedicatedContent

    var isDedicated: Bool { self == .dedicated || self == .dedicatedContent }
    var isContent: Bool { self == .ordinaryContent || self == .dedicatedContent }

    func includesPaths(for text: String) -> Bool {
        isDedicated || text.contains("/")
    }

    func includes(path: URL, text: String) -> Bool {
        includesPaths(for: text) || !path.pathComponents.contains {
            $0 == "node_modules" || $0 == "__pycache__"
        }
    }

    /// An ordinary file match starts at a word boundary in the filename.
    static func ordinaryNameScore(_ filename: String, query: String, compactQuery: String) -> Int? {
        let name = SearchNormalizer.normalize(filename)
        if name == query { return 1_000 }
        if name.hasPrefix(query) { return 800 }
        return SearchNormalizer.matchesFromWordStart(compactQuery, in: filename) ? 650 : nil
    }
}

enum FileSearchMetadataPredicate {
    static func make(text: String, kind: FileSearchRequestKind) -> NSPredicate {
        let name = NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, text)
        if kind.isContent {
            return NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemTextContentKey, text)
        }
        return kind.includesPaths(for: text)
            ? NSCompoundPredicate(orPredicateWithSubpredicates: [
                name, NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemPathKey, text),
            ]) : name
    }
}

private final class MetadataQueryBox: @unchecked Sendable {
    let value: NSMetadataQuery
    init(_ value: NSMetadataQuery) { self.value = value }
}

@MainActor
final class FileMetadataSearchWorker {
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
    private var activeSearchCancellation: SearchCancellationToken?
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
        activeSearchCancellation?.cancel()
        pendingTask?.cancel()
        timeoutTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        activeQuery?.stop()
        volumeObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    func configure(_ preferences: FileSearchPreferences) {
        guard preferences != scopePreferences else { return }
        cancel()
        let locationsChanged = preferences.scope != scopePreferences.scope
            || preferences.folders != scopePreferences.folders
        scopePreferences = preferences
        if locationsChanged { refreshSearchScopes() }
    }

    func search(
        query rawQuery: String,
        generation: Int,
        limit: Int,
        usesAllTypes: Bool = false,
        completion: @escaping @MainActor (Int, FileSearchOutcome) -> Void
    ) {
        searchUpdates(query: rawQuery, generation: generation, limit: limit, usesAllTypes: usesAllTypes) { generation, outcome, _ in
            completion(generation, outcome)
        }
    }

    func searchUpdates(
        query rawQuery: String,
        generation: Int,
        limit: Int,
        kind: FileSearchRequestKind = .dedicated,
        usesAllTypes: Bool = false,
        completion: @escaping @MainActor (Int, FileSearchOutcome, Bool) -> Void
    ) {
        cancel()
        activeGeneration = generation
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter = usesAllTypes && kind.isDedicated ? FileSearchTypeFilter() : scopePreferences.typeFilter
        guard !query.isEmpty, filter.mode == .all || filter.includesFolders || !filter.extensions.isEmpty else {
            completion(generation, .results([]), true)
            return
        }

        let cancellation = SearchCancellationToken()
        activeSearchCancellation = cancellation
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
            let accessIssues: [FileSearchAccessIssue] = !kind.isDedicated ? [] : await Task.detached(priority: .userInitiated) {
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
            if scopes.urls.isEmpty || !issues.isEmpty || needsFolders {
                self.deliverIfChanged([], issues: issues, needsFolders: needsFolders,
                                      generation: generation, finished: scopes.urls.isEmpty,
                                      completion: completion)
            }
            guard !scopes.urls.isEmpty else { return }
            self.startMetadataQuery(
                text: query,
                generation: generation,
                limit: limit,
                scopes: scopes,
                accessRoots: roots,
                issues: issues,
                kind: kind,
                filter: filter,
                cancellation: cancellation,
                completion: completion
            )
        }
    }

    func cancel() {
        activeSearchCancellation?.cancel()
        activeSearchCancellation = nil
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
        kind: FileSearchRequestKind,
        filter: FileSearchTypeFilter,
        cancellation: SearchCancellationToken,
        completion: @escaping @MainActor (Int, FileSearchOutcome, Bool) -> Void
    ) {
        let query = NSMetadataQuery()
        query.operationQueue = metadataQueue
        query.notificationBatchingInterval = 0.05
        // Scope discovery can touch Disk Arbitration and volume resource properties. Keep a
        // prepared URL-only snapshot so the per-keystroke file-search path never does that
        // synchronous work on the main actor.
        query.searchScopes = scopes.urls
        query.predicate = FileSearchMetadataPredicate.make(text: text, kind: kind)
        activeQuery = query
        let queryBox = MetadataQueryBox(query)
        let queryIdentifier = ObjectIdentifier(query)

        let center = NotificationCenter.default
        if kind.isDedicated {
            observers.append(center.addObserver(
                forName: .NSMetadataQueryGatheringProgress,
                object: query,
                queue: metadataQueue
            ) { [weak self, queryBox] _ in
                guard !cancellation.isCancelled else { return }
                let query = queryBox.value
                query.disableUpdates()
                let values = query.results
                query.enableUpdates()
                let batch = Self.makeItems(from: values, searchText: text, limit: limit,
                                           scopes: scopes.urls, accessRoots: accessRoots, kind: kind, filter: filter,
                                           cancellation: cancellation)
                guard !batch.items.isEmpty || !batch.issues.isEmpty else { return }
                Task { @MainActor [weak self] in
                    guard let self,
                          generation == self.activeGeneration,
                          self.activeQuery.map(ObjectIdentifier.init) == queryIdentifier else { return }
                    self.deliverIfChanged(batch.items, issues: issues + batch.issues,
                                          generation: generation, completion: completion)
                }
            })
        }

        observers.append(center.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: query,
            queue: metadataQueue
        ) { [weak self, queryBox] _ in
            guard !cancellation.isCancelled else { return }
            let query = queryBox.value
            query.disableUpdates()
            let values = query.results
            query.stop()
            let batch = Self.makeItems(from: values, searchText: text, limit: limit,
                                       scopes: scopes.urls, accessRoots: accessRoots, kind: kind, filter: filter,
                                       cancellation: cancellation)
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
                                      generation: generation, finished: true, completion: completion)
            }
        })

        guard query.start() else {
            cancel()
            activeGeneration = generation
            completion(generation, .unavailable, true)
            return
        }
        timeoutTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, generation == self.activeGeneration,
                  self.activeQuery.map(ObjectIdentifier.init) == queryIdentifier else { return }
            self.cancel()
            self.activeGeneration = generation
            completion(generation, .unavailable, true)
        }
    }

    private func deliverIfChanged(
        _ items: [FileSearchItem],
        issues: [FileSearchAccessIssue] = [],
        needsFolders: Bool = false,
        generation: Int,
        finished: Bool = false,
        completion: @escaping @MainActor (Int, FileSearchOutcome, Bool) -> Void
    ) {
        var seen = Set<String>()
        let issues = issues.filter { seen.insert($0.path).inserted }
        let paths = items.map(\.path) + issues.map { "issue:\($0.path):\($0.reason)" }
            + (needsFolders ? ["needs-folders"] : [])
        guard finished || paths != lastDeliveredPaths else { return }
        lastDeliveredPaths = paths
        completion(generation, issues.isEmpty && !needsFolders ? .results(items)
                   : .restricted(items: items, issues: issues, needsFolders: needsFolders), finished)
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
        accessRoots: [URL],
        kind: FileSearchRequestKind,
        filter: FileSearchTypeFilter,
        cancellation: SearchCancellationToken
    ) -> (items: [FileSearchItem], issues: [FileSearchAccessIssue]) {
        struct Candidate {
            let url: URL
            let title: String
            let modifiedAt: Date?
            let score: Int
        }
        var seen: Set<String> = []
        var issues: [String: FileSearchAccessIssue] = [:]
        var ranked: [Candidate] = []
        ranked.reserveCapacity(min(values.count, 200))
        let query = SearchNormalizer.normalize(searchText)
        let compactQuery = SearchNormalizer.compact(searchText)
        let checksPath = kind.includesPaths(for: searchText)

        for value in values {
            if cancellation.isCancelled { return ([], []) }
            guard let metadata = value as? NSMetadataItem,
                  let rawPath = metadata.value(forAttribute: NSMetadataItemPathKey) as? String else {
                continue
            }
            let url = URL(fileURLWithPath: rawPath).standardizedFileURL
            guard kind.includes(path: url, text: searchText) else { continue }
            let nameScore: Int?
            if checksPath {
                nameScore = nil
            } else {
                // The metadata query already matched either the filename or indexed
                // contents. Keep content-only matches below filename matches without
                // loading document contents into the launcher process.
                nameScore = kind.isContent ? 100 : FileSearchRequestKind.ordinaryNameScore(
                    url.lastPathComponent, query: query, compactQuery: compactQuery
                ) ?? (SearchNormalizer.normalize(url.lastPathComponent).contains(query) ? 450 : 100)
            }
            // On this index, adding an OR of extension and type clauses makes Spotlight
            // slower. Filter metadata before ranking or opening file resources instead.
            if !filter.includes(fileExtension: url.pathExtension, isDirectory: false) {
                guard filter.includesFolders else { continue }
                if let types = metadata.value(forAttribute: NSMetadataItemContentTypeTreeKey) as? [String],
                   !types.isEmpty, !types.contains("public.directory"), !types.contains("public.folder") {
                    continue
                }
            }
            guard seen.insert(url.path).inserted,
                  FileSearchPolicy.isAllowed(path: url.path, searchScopes: scopes) else { continue }
            let title = (metadata.value(forAttribute: NSMetadataItemDisplayNameKey) as? String)
                ?? url.lastPathComponent
            guard !title.isEmpty else { continue }
            ranked.append(Candidate(
                url: url, title: title,
                modifiedAt: metadata.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date,
                score: nameScore ?? score(title: title, query: query, path: url.path)
            ))
        }

        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.modifiedAt != rhs.modifiedAt {
                return (lhs.modifiedAt ?? .distantPast) > (rhs.modifiedAt ?? .distantPast)
            }
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.url.path < rhs.url.path
        }

        // The launcher only needs to touch enough files to fill its result budget.
        // Dedicated Files also reports unreadable locations for its recovery controls.
        var items: [FileSearchItem] = []
        let limit = max(1, limit)
        let resourceKeys: Set<URLResourceKey> = [.isDirectoryKey, .isReadableKey]
        for candidate in ranked {
            if cancellation.isCancelled { return ([], []) }
            if items.count == limit, !kind.isDedicated { break }
            let url = candidate.url
            let resourceValues = try? url.resourceValues(forKeys: resourceKeys)
            guard resourceValues?.isReadable == true else {
                if kind.isDedicated {
                    let root = accessRoots.first { FileSearchFolderAccess.contains(url.path, in: $0.path) }
                        ?? url.deletingLastPathComponent()
                    issues[root.path] = .init(path: root.path, reason: .accessRequired)
                }
                continue
            }
            let isDirectory = resourceValues?.isDirectory == true
            guard items.count < limit, filter.includes(fileExtension: url.pathExtension, isDirectory: isDirectory) else {
                continue
            }
            items.append(FileSearchItem(
                path: url.path, title: candidate.title, subtitle: url.deletingLastPathComponent().path,
                isDirectory: isDirectory, modifiedAt: candidate.modifiedAt
            ))
        }
        return (items, issues.values.sorted { $0.path < $1.path })
    }

    nonisolated private static func score(title: String, query: String, path: String?) -> Int {
        let normalizedTitle = SearchNormalizer.normalize(title)
        if normalizedTitle == query { return 1_000 }
        if normalizedTitle.hasPrefix(query) { return 800 }
        if SearchNormalizer.tokens(title).contains(where: { $0.hasPrefix(query) }) {
            return 650
        }
        if SearchNormalizer.acronym(title).hasPrefix(query) { return 600 }
        if normalizedTitle.contains(query) { return 450 }
        if let path, SearchNormalizer.normalize(path).contains(query) { return 250 }
        return 0
    }
}


/// Names and contents have separate metadata queries: slow full-text results cannot
/// hold back filename matches. Both workers share the same access and type policy.
@MainActor
final class FileSearchService {
    private let names = FileMetadataSearchWorker()
    private let contents = FileMetadataSearchWorker()
    private var contentTask: Task<Void, Never>?
    private var revision = 0
    private var preferences = FileSearchPreferences()

    func configure(_ preferences: FileSearchPreferences) {
        if self.preferences != preferences {
            cancel()
            self.preferences = preferences
        }
        names.configure(preferences)
        contents.configure(preferences)
    }

    func cancel() {
        revision &+= 1
        names.cancel()
        contents.cancel()
        contentTask?.cancel()
        contentTask = nil
    }

    func search(query: String, generation: Int, limit: Int, usesAllTypes: Bool = false,
                completion: @escaping @MainActor (Int, FileSearchOutcome) -> Void) {
        searchUpdates(query: query, generation: generation, limit: limit, usesAllTypes: usesAllTypes) {
            generation, outcome, finished in
            if finished || !outcome.items.isEmpty { completion(generation, outcome) }
            else if case .restricted = outcome { completion(generation, outcome) }
        }
    }

    func searchUpdates(query: String, generation: Int, limit: Int,
                       kind: FileSearchRequestKind = .dedicated, usesAllTypes: Bool = false,
                       completion: @escaping @MainActor (Int, FileSearchOutcome, Bool) -> Void) {
        cancel()
        let request = revision
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            completion(generation, .results([]), true)
            return
        }
        var batch = FileSearchBatches(limit: limit)
        names.searchUpdates(query: query, generation: generation, limit: limit,
                            kind: kind, usesAllTypes: usesAllTypes) { [weak self] _, outcome, finished in
            guard let self, self.revision == request else { return }
            batch.names = outcome
            batch.namesFinished = finished
            if finished, case .restricted(let items, let issues, let needsFolders) = outcome,
               items.isEmpty, needsFolders || (self.preferences.scope == .selectedFolders
                   && issues.count >= self.preferences.folders.count) {
                batch.contentsFinished = true
                self.contentTask?.cancel()
            }
            completion(generation, batch.outcome, batch.finished)
        }
        contentTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self, self.revision == request, !batch.contentsFinished else { return }
            self.contents.searchUpdates(query: query, generation: generation, limit: limit,
                                        kind: kind.isDedicated ? .dedicatedContent : .ordinaryContent,
                                        usesAllTypes: usesAllTypes) { [weak self] _, outcome, finished in
                guard let self, self.revision == request else { return }
                batch.contents = outcome
                batch.contentsFinished = finished
                completion(generation, batch.outcome, batch.finished)
            }
        }
    }
}

struct FileSearchBatches {
    let limit: Int
    var names: FileSearchOutcome = .results([])
    var contents: FileSearchOutcome = .results([])
    var namesFinished = false
    var contentsFinished = false
    var finished: Bool { namesFinished && contentsFinished }

    var outcome: FileSearchOutcome {
        var seen = Set<String>()
        let items = (names.items + contents.items).filter { seen.insert($0.path).inserted }.prefix(max(1, limit))
        var issues: [FileSearchAccessIssue] = []
        var needsFolders = false
        var unavailable = false
        for result in [names, contents] {
            switch result {
            case .restricted(_, let value, let needs): issues += value; needsFolders = needsFolders || needs
            case .unavailable, .incomplete: unavailable = true
            case .results: break
            }
        }
        if !issues.isEmpty || needsFolders { return .restricted(items: Array(items), issues: issues, needsFolders: needsFolders) }
        if unavailable { return items.isEmpty ? .unavailable : .incomplete(items: Array(items)) }
        return .results(Array(items))
    }
}
