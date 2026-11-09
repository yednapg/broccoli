import Foundation
import BroccoliCore
import XCTest
@testable import BroccoliApp

@MainActor
final class CurrencyRateServiceTests: XCTestCase {
    func testEnablingDownloadsAfterStartupFetchesWithoutRestart() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var enabled = false
        var requests = 0
        var updates = 0
        let date = Date()
        let service = CurrencyRateService(
            store: CurrencyRateStore(fileURL: directory.appendingPathComponent("rates.json")),
            isEnabled: { enabled },
            onUpdate: { _ in updates += 1 },
            fetchSnapshot: { date in requests += 1; return self.snapshot(at: date) },
            now: { date }
        )
        defer { service.stop() }
        service.start()
        await eventually { updates == 1 }
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(service.statusTitle, "Downloads Off")

        enabled = true
        service.preferencesDidChange()
        await eventually { service.snapshot != nil && !service.isRefreshing }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(service.statusTitle, "Up to Date")
        XCTAssertTrue(service.statusDetail.contains("Test Provider"))
    }

    func testAutomaticRefreshUpdatesAnAgingTableInALongSession() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var date = Date()
        var requests = 0
        let service = CurrencyRateService(
            store: CurrencyRateStore(fileURL: directory.appendingPathComponent("rates.json")),
            isEnabled: { true }, onUpdate: { _ in },
            fetchSnapshot: { date in requests += 1; return self.snapshot(at: date) },
            now: { date }, automaticRefreshInterval: 0.01, retryInterval: 0.01
        )
        defer { service.stop() }
        service.start()
        await eventually { requests == 1 && !service.isRefreshing }
        date = date.addingTimeInterval(13 * 60 * 60)
        await eventually { requests == 2 && !service.isRefreshing }
        XCTAssertEqual(service.snapshot?.fetchedAt, date)
    }

    func testFailedDownloadRetriesAndManualRefreshBypassesBackoff() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var requests = 0
        let service = CurrencyRateService(
            store: CurrencyRateStore(fileURL: directory.appendingPathComponent("rates.json")),
            isEnabled: { true }, onUpdate: { _ in },
            fetchSnapshot: { date in
                requests += 1
                return requests == 1 ? nil : self.snapshot(at: date)
            }
        )
        defer { service.stop() }
        service.start()
        await eventually { service.lastError != nil }
        service.refreshIfNeeded()
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(service.statusTitle, "Update Failed")
        service.refreshIfNeeded(force: true)
        await eventually { service.snapshot != nil && !service.isRefreshing }
        XCTAssertEqual(requests, 2)
        XCTAssertNil(service.lastError)
    }

    func testAutomaticRetryRecoversWithoutUserInteraction() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var requests = 0
        let service = CurrencyRateService(
            store: CurrencyRateStore(fileURL: directory.appendingPathComponent("rates.json")),
            isEnabled: { true }, onUpdate: { _ in },
            fetchSnapshot: { date in
                requests += 1
                return requests == 1 ? nil : self.snapshot(at: date)
            },
            automaticRefreshInterval: 60, retryInterval: 0.01
        )
        defer { service.stop() }
        service.start()
        await eventually { service.snapshot != nil && !service.isRefreshing }
        XCTAssertEqual(requests, 2)
        XCTAssertNil(service.lastError)
    }

    func testDisablingCancelsLateResponseAndStopsScheduledRequests() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var enabled = true
        var requests = 0
        var accepted: [CurrencyRateSnapshot] = []
        var completion: CheckedContinuation<CurrencyRateSnapshot?, Never>?
        let service = CurrencyRateService(
            store: CurrencyRateStore(fileURL: directory.appendingPathComponent("rates.json")),
            isEnabled: { enabled },
            onUpdate: { if let snapshot = $0 { accepted.append(snapshot) } },
            fetchSnapshot: { _ in
                requests += 1
                return await withCheckedContinuation { completion = $0 }
            },
            automaticRefreshInterval: 0.01, retryInterval: 0.01
        )
        defer { service.stop() }
        service.start()
        await eventually { completion != nil }
        enabled = false
        service.preferencesDidChange()
        completion?.resume(returning: snapshot(at: Date()))
        completion = nil
        try await Task.sleep(for: .milliseconds(35))
        XCTAssertFalse(service.isRefreshing)
        XCTAssertEqual(service.statusTitle, "Downloads Off")
        XCTAssertNil(service.snapshot)
        XCTAssertTrue(accepted.isEmpty)
        XCTAssertEqual(requests, 1)
    }

    func testStaleCacheStaysDatedWhenRefreshFails() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CurrencyRateStore(fileURL: directory.appendingPathComponent("rates.json"))
        let old = snapshot(at: Date().addingTimeInterval(-10 * 24 * 60 * 60))
        await store.save(old)
        let service = CurrencyRateService(
            store: store, isEnabled: { true }, onUpdate: { _ in }, fetchSnapshot: { _ in nil }
        )
        defer { service.stop() }
        service.start()
        await eventually { service.lastError != nil }
        XCTAssertEqual(service.snapshot, old)
        XCTAssertTrue(service.statusDetail.contains(old.providerDate))
        XCTAssertEqual(service.statusTitle, "Update Failed")
    }

    private func snapshot(at date: Date) -> CurrencyRateSnapshot {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return CurrencyRateSnapshot(base: "USD", rates: ["USD": 1, "EUR": Decimal(string: "0.9")!],
                                    providerDate: formatter.string(from: date), fetchedAt: date,
                                    sourceName: "Test Provider")
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("BroccoliRatesTests-\(UUID())")
    }

    private func eventually(_ condition: @MainActor () -> Bool,
                            file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<250 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("Rate service did not reach the expected state", file: file, line: line)
    }
}
