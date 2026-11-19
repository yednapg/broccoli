import Foundation
import XCTest
import BroccoliCore
@testable import BroccoliApp

/// A JavaScript Mail double exercises the generated production script without
/// launching Mail, requesting consent, or accessing any personal messages.
final class MailHeaderSearchTests: XCTestCase {
    private let scope = AppSearchScope(providerID: "mail", bundleIdentifier: "com.apple.mail",
                                        applicationPath: "/Applications/Test Mail.app", title: "Mail")

    private func fixture(count: Int = 10_000, changes: Bool = false) -> String {
        """
        ObjC.import('Foundation');
        let reads = 0, bodyReads = 0, idReads = 0;
        let records = Array.from({length:\(count)}, (_, i) => ({id:i+1,
            subject:i<50 ? 'Hello invoice ' + i : 'Archived record ' + i,
            sender:'sender@example.test', body:'x'.repeat(4096) + 'hello'}));
        const messages = {
            id() {
                reads++; idReads++;
                if (\(changes ? "true" : "false") && idReads === 2) {
                    records.unshift({id:90001, subject:'Hello new arrival', sender:'new@example.test', body:'unused'});
                }
                return records.map(r => r.id);
            },
            subject() { reads++; return records.map(r => r.subject); },
            sender() { reads++; return records.map(r => r.sender); },
            whose() {
                const matching = records.filter(r => {
                    reads++;
                    if (r.subject.toLowerCase().includes('he') || r.sender.toLowerCase().includes('he')) return true;
                    bodyReads++;
                    return r.body.toLowerCase().includes('he');
                });
                return () => matching.map(r => ({
                    id() { reads++; return r.id; }, subject() { reads++; return r.subject; },
                    sender() { reads++; return r.sender; }, dateReceived() { reads++; return new Date(0); }
                }));
            }
        };
        const box = {messages:messages, mailboxes:() => []};
        function Application() { return {accounts:() => [{id:() => 'account', mailboxes:() => [box]}]}; }
        """
    }

    private struct Metrics: Decodable {
        let reads: Int
        let bodyReads: Int
        let ids: [String]
    }

    private func run(_ source: String) async throws -> (Metrics, [AppSearchBatch], Double) {
        let start = ContinuousClock.now
        // Keep the test Application function local; JXA's global Application is read-only.
        let executable = "(function(){\n" + source.replacingOccurrences(of: metrics, with: "return " + metrics) + "\n})();"
        let data = try await AppSearchScriptRunner.run(executable)
        let milliseconds = start.duration(to: .now).components
        let elapsed = Double(milliseconds.seconds) * 1_000 + Double(milliseconds.attoseconds) / 1e15
        var lines = data.split(separator: 10).map { Data($0) }
        let metrics = try JSONDecoder().decode(Metrics.self, from: XCTUnwrap(lines.popLast()))
        let batches = try lines.map { try JSONDecoder().decode(AppSearchBatch.self, from: $0) }
        return (metrics, batches, elapsed)
    }

    private var metrics: String { "JSON.stringify({reads:reads, bodyReads:bodyReads, ids:rows.map(r => r.id)});" }

    func testHeadersUseBulkReadsAndNeverEvaluateMessageBodies() async throws {
        let source = fixture() + ScriptAppSearchProvider.mailHeadersScript(scope: scope, query: "he", limit: 50) + metrics
        let (result, batches, _) = try await run(source)
        XCTAssertEqual(result.reads, 4)
        XCTAssertEqual(result.bodyReads, 0)
        XCTAssertEqual(result.ids.count, 50)
        XCTAssertEqual(batches.map(\.isComplete), [false, true])
        XCTAssertEqual(batches.last?.items.first?.title, "Hello invoice 0")
    }

    func testChangingMailboxRetriesBeforePairingTitlesWithIDs() async throws {
        let source = fixture(count: 2, changes: true)
            + ScriptAppSearchProvider.mailHeadersScript(scope: scope, query: "he", limit: 50) + metrics
        let (result, batches, _) = try await run(source)
        XCTAssertEqual(result.reads, 8)
        XCTAssertEqual(batches.last?.items.first?.title, "Hello new arrival")
        XCTAssertEqual(batches.last?.items.first?.id, "[\"account\",\"90001\"]")
        XCTAssertEqual(batches.last?.isComplete, true)
    }

    func testBeforeAndAfterHeaderLatencyOnTheSameSyntheticMailbox() async throws {
        // Preserve the previous provider's whole-mailbox predicate and per-item reads.
        let baseline = fixture() + """
        const app = Application(), rows = [], limit = 50;
        for (const account of app.accounts()) {
            for (const box of account.mailboxes()) {
                const matches = box.messages.whose({_or:[{subject:{_contains:'he'}}, {sender:{_contains:'he'}}, {content:{_contains:'he'}}]})();
                for (const message of matches) {
                    rows.push({id:JSON.stringify([String(account.id()), String(message.id())]),
                        title:message.subject(), subtitle:message.sender() + message.dateReceived().toLocaleDateString()});
                    if (rows.length >= limit) break;
                }
            }
        }
        """ + metrics
        let optimized = fixture() + ScriptAppSearchProvider.mailHeadersScript(scope: scope, query: "he", limit: 50) + metrics
        var before: [Double] = [], after: [Double] = []
        for iteration in 0..<11 {
            let old = try await run(baseline)
            let new = try await run(optimized)
            XCTAssertEqual(old.0.ids, new.0.ids)
            XCTAssertEqual(old.0.bodyReads, 9_950)
            XCTAssertEqual(new.0.bodyReads, 0)
            if iteration > 0 { before.append(old.2); after.append(new.2) }
        }
        before.sort(); after.sort()
        print(String(format: "MAIL SYNTHETIC 10,000 messages (includes helper startup): before median %.2f ms p95 %.2f ms; after median %.2f ms p95 %.2f ms", before[5], before[9], after[5], after[9]))
    }

    func testSnapshotStreamsAllHeadersInBoundedChunksAndMarksTheCap() async throws {
        for limit in [300, 2_000] {
            let source = fixture(count: 1_000)
                + ScriptAppSearchProvider.mailHeadersScript(scope: scope, query: "ignored", limit: limit, snapshot: true) + metrics
            let (result, batches, _) = try await run(source)
            XCTAssertEqual(result.bodyReads, 0)
            XCTAssertTrue(batches.allSatisfy { $0.items.count <= 250 })
            let items = batches.flatMap(\.items)
            XCTAssertEqual(items.count, min(limit, 1_000))
            XCTAssertEqual(Set(items.map(\.id)).count, items.count)
            XCTAssertEqual(batches.last?.isComplete, limit > 1_000)
        }
    }

    func testOptInHeaderScalingBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["BROCCOLI_MAIL_BENCHMARK"] == "1" else {
            throw XCTSkip("Set BROCCOLI_MAIL_BENCHMARK=1 to measure synthetic mailbox scaling")
        }
        // Includes fixture creation and worker startup, but no real Apple Events.
        // A miss scans every header; an early hit stops after the result cap.
        for count in [1_000, 10_000, 100_000] {
            for query in ["he", "no-such-subject"] {
                let source = fixture(count: count)
                    + ScriptAppSearchProvider.mailHeadersScript(scope: scope, query: query, limit: 49) + metrics
                var samples: [Double] = []
                for iteration in 0..<22 {
                    let (result, batches, elapsed) = try await run(source)
                    XCTAssertEqual(result.bodyReads, 0)
                    XCTAssertEqual(result.ids.count, query == "he" ? 49 : 0)
                    XCTAssertEqual(batches.last?.isComplete, true)
                    if iteration >= 2 { samples.append(elapsed) }
                }
                samples.sort()
                print(String(format: "MAIL SCALE messages=%d case=%@ n=%d median=%.2f ms p95=%.2f ms",
                    count, query == "he" ? "early-hit" : "miss", samples.count,
                    (samples[9] + samples[10]) / 2, samples[18]))
            }
        }
    }

    func testWorkerStreamsMoreThanOneMegabyteWithoutBufferingTheSnapshot() async throws {
        let source = """
        ObjC.import('Foundation');
        const line = JSON.stringify({items:[{id:'1',title:'x'.repeat(512),subtitle:'s'}],isComplete:false}) + '\\n';
        for (let i = 0; i < 3000; i++) {
            $.NSFileHandle.fileHandleWithStandardOutput.writeData($(line).dataUsingEncoding($.NSUTF8StringEncoding));
        }
        '';
        """
        let stream = AsyncThrowingStream<AppSearchBatch, Error> { continuation in
            let task = Task {
                do {
                    _ = try await AppSearchScriptRunner.run(source) { line in
                        continuation.yield(try JSONDecoder().decode(AppSearchBatch.self, from: line))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        var count = 0
        for try await _ in stream { count += 1 }
        XCTAssertEqual(count, 3000)
    }

    func testWorkerDeliversLinesBeforeTheProcessFinishes() async throws {
        let source = """
        ObjC.import('Foundation');
        function emit(value) {
            $.NSFileHandle.fileHandleWithStandardOutput.writeData($(JSON.stringify(value) + '\\n').dataUsingEncoding($.NSUTF8StringEncoding));
        }
        emit({items:[],isComplete:false});
        delay(0.15);
        emit({items:[],isComplete:true});
        '';
        """
        let stream = AsyncThrowingStream<AppSearchBatch, Error> { continuation in
            let task = Task {
                do {
                    _ = try await AppSearchScriptRunner.run(source) { line in
                        continuation.yield(try JSONDecoder().decode(AppSearchBatch.self, from: line))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        var received: [(Bool, ContinuousClock.Instant)] = []
        for try await batch in stream { received.append((batch.isComplete, .now)) }
        XCTAssertEqual(received.map(\.0), [false, true])
        XCTAssertGreaterThan(received[0].1.duration(to: received[1].1), .milliseconds(50))
    }
}
