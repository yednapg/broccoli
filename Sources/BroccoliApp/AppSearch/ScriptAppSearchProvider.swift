@preconcurrency import AppKit
import CoreServices
import BroccoliCore

actor ScriptAppSearchProvider: AppSearchProvider {
    let scope: AppSearchScope
    private let mailCache: MailHeaderCache
    init(scope: AppSearchScope) {
        self.scope = scope
        mailCache = MailHeaderCache {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        _ = try await AppSearchScriptRunner.run(Self.mailHeadersScript(scope: scope, query: "", limit: 100_000, snapshot: true)) { data in
                            continuation.yield(try JSONDecoder().decode(AppSearchBatch.self, from: data))
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }

    func availability() async -> AppSearchAvailability {
        let state = await Self.checkAvailability(scope: scope, ask: false)
        if state != .ready { await mailCache.invalidate() }
        return state
    }

    func authorize() async -> AppSearchAvailability { await Self.checkAvailability(scope: scope, ask: true) }

    private static func checkAvailability(scope: AppSearchScope, ask: Bool) async -> AppSearchAvailability {
        guard FileManager.default.fileExists(atPath: scope.applicationPath),
              Bundle(path: scope.applicationPath)?.bundleIdentifier == scope.bundleIdentifier else { return .missing }
        let processIdentifier = await MainActor.run {
            NSWorkspace.shared.runningApplications.first {
                $0.bundleIdentifier == scope.bundleIdentifier
                    && $0.bundleURL?.standardizedFileURL.path == scope.applicationPath
            }?.processIdentifier
        }
        guard let processIdentifier else { return .startRequired }
        let state = await AutomationPermissionChecker.forRunningApplication(processIdentifier: processIdentifier, askUser: ask)
        return Self.availability(for: state)
    }

    nonisolated static func availability(for permission: AutomationPermissionState) -> AppSearchAvailability {
        switch permission {
        case .allowed: .ready
        case .notRequested: .accessRequired
        case .denied: .denied
        case .targetUnavailable: .startRequired
        case .checking, .unknown: .unavailable("Automation access could not be checked")
        }
    }

    func search(_ query: String, limit: Int) async throws -> AppSearchBatch {
        if scope.providerID == "mail" {
            var latest = AppSearchBatch(items: [])
            for try await batch in await searchUpdates(query, limit: limit) { latest = batch }
            return latest
        }
        return try await searchOnce(query, limit: limit)
    }

    private func searchOnce(_ query: String, limit: Int) async throws -> AppSearchBatch {
        guard await availability() == .ready else { throw AppSearchError.permissionDenied }
        let data = try await AppSearchScriptRunner.run(Self.searchScript(scope: scope, query: query, limit: limit))
        let items = try JSONDecoder().decode([AppSearchItem].self, from: data)
        try Task.checkCancellation()
        guard await availability() == .ready else { throw AppSearchError.permissionDenied }
        return AppSearchBatch(items: Array(items.prefix(max(1, min(50, limit)))))
    }

    func searchUpdates(_ query: String, limit: Int) async -> AsyncThrowingStream<AppSearchBatch, Error> {
        let scope = scope
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard await self.availability() == .ready else { throw AppSearchError.permissionDenied }
                    try Task.checkCancellation()
                    if scope.providerID == "mail" {
                        await self.mailCache.enableBackgroundRefresh {
                            await Self.checkAvailability(scope: scope, ask: false) == .ready
                        }
                        for try await batch in await self.mailCache.search(query, limit: limit) {
                            try Task.checkCancellation()
                            continuation.yield(batch)
                        }
                    } else {
                        continuation.yield(try await self.searchOnce(query, limit: limit))
                    }
                    try Task.checkCancellation()
                    guard await self.availability() == .ready else { throw AppSearchError.permissionDenied }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func open(_ itemID: String) async throws {
        guard await availability() == .ready else { throw AppSearchError.permissionDenied }
        _ = try await AppSearchScriptRunner.run(Self.openScript(scope: scope, itemID: itemID))
    }

    func invalidate() async { await mailCache.shutdown() }

    nonisolated static func searchScript(scope: AppSearchScope, query: String, limit: Int) -> String {
        if scope.providerID == "mail" {
            return mailHeadersScript(scope: scope, query: query, limit: limit)
        }
        let app = AppSearchScriptRunner.literal(scope.applicationPath)
        let query = AppSearchScriptRunner.literal(query)
        let limit = max(1, min(50, limit))
        let source: String
        switch scope.providerID {
        case "notes":
            source = """
            for (const account of app.accounts()) {
                const matches = account.notes.whose({_and:[{passwordProtected:false}, {_or:[{name:{_contains:q}}, {plaintext:{_contains:q}}]}]})();
                for (const note of matches) {
                    if (note.passwordProtected()) continue;
                    add(JSON.stringify([String(account.id()), String(note.id())]), note.name(), account.name());
                    if (rows.length >= limit) break;
                }
                if (rows.length >= limit) break;
            }
            """
        default: source = "throw new Error('unsupported provider');"
        }
        return """
        const app = Application(\(app));
        const q = \(query), limit = \(limit), rows = [];
        function add(id, title, subtitle) {
            rows.push({id:id, title:String(title || 'Untitled').slice(0,512), subtitle:String(subtitle || '').slice(0,512)});
        }
        \(source)
        JSON.stringify(rows);
        """
    }

    /// Read columns in bulk instead of evaluating a Mail `whose` predicate per
    /// message. IDs bracketing the reads detect insertions/deletions/reordering so
    /// a displayed subject can never be paired with a different message ID.
    nonisolated static func mailHeadersScript(scope: AppSearchScope, query: String, limit: Int, snapshot: Bool = false) -> String {
        let app = AppSearchScriptRunner.literal(scope.applicationPath)
        let query = AppSearchScriptRunner.literal(query)
        return """
        ObjC.import('Foundation');
        const app = Application(\(app));
        const q = \(query), limit = \(max(1, min(snapshot ? 100_000 : 50, limit))), rows = [], seen = new Set();
        const snapshot = \(snapshot ? "true" : "false");
        let total = 0;
        let complete = true;
        function normalized(value) {
            return String(value || '').normalize('NFD').replace(/[\\u0300-\\u036f]/g, '').toLocaleLowerCase();
        }
        const needle = normalized(q);
        function emit(done) {
            const line = JSON.stringify({items: rows, isComplete: done}) + '\\n';
            $.NSFileHandle.fileHandleWithStandardOutput.writeData($(line).dataUsingEncoding($.NSUTF8StringEncoding));
            if (snapshot) rows.length = 0;
        }
        function headers(box, accountID) {
            for (let attempt = 0; attempt < 2; attempt++) {
                const before = box.messages.id();
                if (!before.length) return;
                const subjects = box.messages.subject();
                const senders = box.messages.sender();
                const after = box.messages.id();
                if (subjects.length !== before.length || senders.length !== before.length ||
                    after.length !== before.length || before.some((id, i) => id !== after[i])) continue;
                for (let i = 0; i < before.length && total < limit; i++) {
                    if (!snapshot && !normalized(subjects[i]).includes(needle) && !normalized(senders[i]).includes(needle)) continue;
                    const id = JSON.stringify([accountID, String(before[i])]);
                    if (seen.has(id)) continue;
                    seen.add(id);
                    rows.push({id: id, title: String(subjects[i] || 'Untitled').slice(0,512),
                               subtitle: String(senders[i] || '').slice(0,512)});
                    total++;
                    if (snapshot && rows.length >= 250) emit(false);
                }
                emit(false);
                return;
            }
            complete = false;
        }
        for (const account of app.accounts()) {
            const accountID = String(account.id()), pending = account.mailboxes();
            for (let cursor = 0; cursor < pending.length && total < limit; cursor++) {
                const box = pending[cursor];
                headers(box, accountID);
                if (total < limit) pending.push(...box.mailboxes());
            }
            if (total >= limit) break;
        }
        emit(complete && (!snapshot || total < limit));
        '';
        """
    }

    nonisolated static func openScript(scope: AppSearchScope, itemID: String) -> String {
        let app = AppSearchScriptRunner.literal(scope.applicationPath)
        let id = AppSearchScriptRunner.literal(itemID)
        let action: String
        switch scope.providerID {
        case "mail":
            action = """
            const identity = JSON.parse(id);
            const accounts = app.accounts.whose({id:identity[0]})();
            if (accounts.length !== 1) throw new Error('missing account');
            let found = null;
            function find(boxes) {
                for (const box of boxes) {
                    const matches = box.messages.whose({id:Number(identity[1])})();
                    if (matches.length) { found = matches[0]; return; }
                    find(box.mailboxes());
                    if (found) return;
                }
            }
            find(accounts[0].mailboxes());
            if (!found) throw new Error('missing item');
            app.open(found);
            """
        case "notes":
            action = """
            const identity = JSON.parse(id);
            const accounts = app.accounts.whose({id:identity[0]})();
            if (accounts.length !== 1) throw new Error('missing account');
            const notes = accounts[0].notes.whose({id:identity[1]})();
            if (notes.length !== 1 || notes[0].passwordProtected()) throw new Error('missing item');
            app.show(notes[0]);
            """
        case "contacts":
            action = "const items = app.people.whose({id:id})(); if (!items.length) throw new Error('missing item'); app.selection = [items[0]];"
        case "calendar":
            action = """
            const identity = JSON.parse(id);
            const calendars = app.calendars.whose({uid:identity[0]})();
            if (!calendars.length) throw new Error('missing calendar');
            const items = calendars[0].events.whose({uid:identity[1]})();
            const occurrence = items.filter(item => Math.abs(item.startDate().getTime()/1000 - Number(identity[2])) < 1);
            if (occurrence.length !== 1) throw new Error('missing occurrence');
            app.show(occurrence[0]);
            """
        case "reminders":
            action = "const items = app.reminders.whose({id:id})(); if (!items.length) throw new Error('missing item'); app.show(items[0]);"
        default: action = "throw new Error('unsupported provider');"
        }
        return "const app = Application(\(app)); const id = \(id); \(action) app.activate(); JSON.stringify({opened:true});"
    }
}
