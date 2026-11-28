import Foundation
import XCTest
import BroccoliCore
@testable import BroccoliApp

final class MailHeaderCacheTests: XCTestCase {
    private actor Source {
        var calls = 0
        func count() -> Int { calls }
        func next() -> AppSearchBatch {
            calls += 1
            return AppSearchBatch(items: [.init(id: "\(calls)", title: "Café invoice \(calls)", subtitle: "Sender")])
        }
        nonisolated func stream() -> AsyncThrowingStream<AppSearchBatch, Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        let batch = await self.next()
                        try await Task.sleep(for: .milliseconds(20))
                        continuation.yield(batch)
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }
    private static func results(_ cache: MailHeaderCache, _ query: String) async throws -> [AppSearchBatch] {
        var batches: [AppSearchBatch] = []
        for try await batch in await cache.search(query, limit: 49) { batches.append(batch) }
        return batches
    }

    func testWarmQueriesReuseHeadersAndNormalizeSubjectAndSender() async throws {
        let source = Source(), cache = MailHeaderCache(loader: { source.stream() })
        _ = try await Self.results(cache, "cafe")
        let sender = try await Self.results(cache, "SENDER")
        XCTAssertEqual(sender.last?.items.first?.id, "1")
        let miss = try await Self.results(cache, "absent")
        XCTAssertEqual(miss.last?.items.count, 0)
        let calls = await source.count()
        XCTAssertEqual(calls, 1)
    }

    func testKeystrokesShareRefreshAndCancellationDoesNotRestartIt() async throws {
        let source = Source(), cache = MailHeaderCache(loader: { source.stream() })
        let first = Task { try await Self.results(cache, "c") }
        try await Task.sleep(for: .milliseconds(5))
        first.cancel()
        let second = try await Self.results(cache, "cafe")
        _ = try? await first.value
        XCTAssertEqual(second.last?.items.first?.id, "1")
        let calls = await source.count()
        XCTAssertEqual(calls, 1)
    }

    func testExpiredSnapshotIsReplacedAndInvalidationClearsIt() async throws {
        let source = Source(), cache = MailHeaderCache(lifetime: .zero, loader: { source.stream() })
        _ = try await Self.results(cache, "invoice")
        let refreshed = try await Self.results(cache, "invoice")
        XCTAssertEqual(refreshed.first?.items.first?.id, "1")
        XCTAssertEqual(refreshed.first?.isComplete, false)
        XCTAssertEqual(refreshed.last?.items.map(\.id), ["2"])
        await cache.invalidate()
        let cleared = try await Self.results(cache, "invoice")
        XCTAssertEqual(cleared.first?.items.map(\.id), ["3"])
    }

    func testPartialSnapshotIsNeverMarkedFresh() async throws {
        let cache = MailHeaderCache {
            AsyncThrowingStream { continuation in
                continuation.yield(AppSearchBatch(items: [.init(id: "partial", title: "Invoice", subtitle: "")], isComplete: false))
                continuation.finish(throwing: AppSearchError.timeout)
            }
        }
        var received: [AppSearchBatch] = []
        do {
            for try await batch in await cache.search("invoice", limit: 49) { received.append(batch) }
            XCTFail("Expected timeout")
        } catch { XCTAssertEqual(error as? AppSearchError, .timeout) }
        XCTAssertEqual(received.last?.items.count, 1)
        XCTAssertEqual(received.last?.isComplete, false)
        await cache.invalidate()
    }

    func testShutdownRejectsLateQueriesWithoutRestartingFetch() async throws {
        let source = Source(), cache = MailHeaderCache(loader: { source.stream() })
        await cache.shutdown()
        do {
            _ = try await Self.results(cache, "invoice")
            XCTFail("Closed session must not fetch")
        } catch { XCTAssertTrue(error is CancellationError) }
        let calls = await source.count()
        XCTAssertEqual(calls, 0)
    }

    func testCappedSnapshotRemainsReusableButIncomplete() async throws {
        let cache = MailHeaderCache {
            AsyncThrowingStream { continuation in
                continuation.yield(AppSearchBatch(items: [.init(id: "1", title: "東京 Café", subtitle: "JOSÉ")], isComplete: false))
                continuation.finish()
            }
        }
        _ = try await Self.results(cache, "東京")
        let warm = try await Self.results(cache, "jose")
        XCTAssertEqual(warm.count, 1)
        XCTAssertEqual(warm.last?.items.map(\.id), ["1"])
        XCTAssertEqual(warm.last?.isComplete, false)
        let accent = try await Self.results(cache, "cafe")
        XCTAssertEqual(accent.last?.items.count, 1)
    }

    func testBackgroundRefreshRunsWithoutSearchSubscribersAndStopsOnShutdown() async throws {
        let source = Source(), cache = MailHeaderCache(loader: { source.stream() })
        _ = try await Self.results(cache, "invoice")
        await cache.enableBackgroundRefresh(interval: .milliseconds(40), isAvailable: { true })
        for _ in 0..<100 {
            if await source.count() >= 2 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        // The background fetch takes 20 ms; poll for its result instead of racing a fixed
        // sleep, because hosted CI runners can be far slower than a desktop Mac.
        var refreshedID: String?
        for _ in 0..<200 {
            refreshedID = try await Self.results(cache, "invoice").first?.items.first?.id
            if refreshedID != "1" { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotEqual(refreshedID, "1", "The background refresh replaces the first snapshot")
        await cache.shutdown()
        let stoppedCount = await source.count()
        try await Task.sleep(for: .milliseconds(90))
        let finalCount = await source.count()
        XCTAssertEqual(finalCount, stoppedCount)
    }

    func testDeniedBackgroundRefreshClearsHeadersWithoutFetching() async throws {
        let source = Source(), cache = MailHeaderCache(loader: { source.stream() })
        _ = try await Self.results(cache, "invoice")
        await cache.enableBackgroundRefresh(interval: .milliseconds(20), isAvailable: { false })
        try await Task.sleep(for: .milliseconds(60))
        let calls = await source.count()
        XCTAssertEqual(calls, 1)
        // A subsequent authorized lookup must fetch again, not return old headers.
        // Close the periodic loop first to isolate the lookup from another denial.
        await cache.stopBackgroundRefresh()
        let reopened = try await Self.results(cache, "invoice")
        XCTAssertEqual(reopened.first?.items.first?.id, "2")
        await cache.shutdown()
    }

    func testRefreshKeepsOldSnapshotUntilReplacementFinishes() async throws {
        let source = Source()
        let cache = MailHeaderCache {
            AsyncThrowingStream { continuation in
                let task = Task {
                    let batch = await source.next()
                    continuation.yield(AppSearchBatch(items: batch.items, isComplete: false))
                    do {
                        try await Task.sleep(for: .milliseconds(60))
                        continuation.yield(AppSearchBatch(items: []))
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        _ = try await Self.results(cache, "invoice")
        await cache.enableBackgroundRefresh(interval: .milliseconds(30), isAvailable: { true })
        for _ in 0..<100 {
            if await source.count() >= 2 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        let during = try await Self.results(cache, "invoice")
        XCTAssertEqual(during.first?.items.first?.id, "1")
        await cache.shutdown()
    }

    func testFailedBackgroundRefreshDoesNotReplaceUsableSnapshot() async throws {
        let source = Source()
        let cache = MailHeaderCache {
            AsyncThrowingStream { continuation in
                let task = Task {
                    let batch = await source.next()
                    if batch.items.first?.id == "1" {
                        continuation.yield(batch); continuation.finish()
                    } else {
                        continuation.yield(AppSearchBatch(items: batch.items, isComplete: false))
                        continuation.finish(throwing: AppSearchError.timeout)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        _ = try await Self.results(cache, "invoice")
        await cache.enableBackgroundRefresh(interval: .milliseconds(20), isAvailable: { true })
        try await Task.sleep(for: .milliseconds(70))
        await cache.stopBackgroundRefresh()
        let reopened = try await Self.results(cache, "invoice")
        XCTAssertEqual(reopened.first?.items.first?.id, "1")
        await cache.shutdown()
    }

    func testOptInWarmCacheBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["BROCCOLI_MAIL_BENCHMARK"] == "1" else {
            throw XCTSkip("Set BROCCOLI_MAIL_BENCHMARK=1 for the warm cache benchmark")
        }
        for count in [10_000, 100_000] {
            let items = (0..<count).map { i in
                AppSearchItem(id: "\(i)", title: i < 50 ? "Hello invoice \(i)" : "Archived record \(i)", subtitle: "sender@example.test")
            }
            let cache = MailHeaderCache {
                AsyncThrowingStream { continuation in
                    continuation.yield(AppSearchBatch(items: items)); continuation.finish()
                }
            }
            _ = try await Self.results(cache, "he")
            for query in ["he", "no-such-subject"] {
                var times: [Double] = []
                for iteration in 0..<105 {
                    let start = ContinuousClock.now
                    let batches = try await Self.results(cache, query)
                    let elapsed = start.duration(to: .now).components
                    XCTAssertEqual(batches.last?.items.count, query == "he" ? 49 : 0)
                    if iteration >= 5 { times.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15) }
                }
                times.sort()
                print(String(format: "MAIL WARM messages=%d case=%@ n=100 median=%.3f ms p95=%.3f ms", count,
                    query == "he" ? "early-hit" : "miss", (times[49] + times[50]) / 2, times[94]))
                XCTAssertLessThan(times[94], 100, "Warm cache p95 must stay below 100 ms")
            }
            await cache.invalidate()
        }
    }
}
