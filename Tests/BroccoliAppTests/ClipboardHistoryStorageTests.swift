import BroccoliCore
import CryptoKit
import Foundation
import XCTest
@testable import BroccoliApp

/// Uses temporary files and encrypted stores only; never touches Keychain or native UI.
final class ClipboardHistoryStorageTests: XCTestCase {
    func testModernHistoryPreservesLegacyDatabaseAndSidecarsAfterOpening() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacyFiles = ["clipboard.sqlite3", "clipboard.sqlite3-wal", "clipboard.sqlite3-shm"]
        for filename in legacyFiles {
            try Data("legacy encrypted bytes: \(filename)".utf8)
                .write(to: directory.appendingPathComponent(filename))
        }

        let store = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 71, count: 32),
            mode: .persistent,
            supportDirectory: directory
        )
        _ = try await saveFixture(in: store)

        for filename in legacyFiles {
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(filename)),
                           Data("legacy encrypted bytes: \(filename)".utf8))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("clipboard-v2-") && $0.hasSuffix(".sqlite3") })
    }

    func testPersistentHistoryReopensWithTheSameKey() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Data(repeating: 72, count: 32)
        var original: ClipboardStore? = try ClipboardHistoryStorage.open(
            keyData: key,
            mode: .persistent,
            supportDirectory: directory
        )
        let saved = try await saveFixture(in: XCTUnwrap(original))
        original = nil

        let reopened = try ClipboardHistoryStorage.open(
            keyData: key,
            mode: .persistent,
            supportDirectory: directory
        )
        let summaries = try await reopened.loadSummaries(maximumItems: 100)
        let payload = try await reopened.payload(id: saved.id)
        XCTAssertEqual(summaries.map(\.id), [saved.id])
        XCTAssertEqual(summaries.first?.preview, "private history fixture")
        XCTAssertEqual(payload, fixturePayload)
    }

    func testChangedKeyStartsAnEmptyGenerationAndPreservesEarlierHistory() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var original: ClipboardStore? = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 73, count: 32),
            mode: .persistent,
            supportDirectory: directory
        )
        let saved = try await saveFixture(in: XCTUnwrap(original))
        original = nil
        let retiredNames = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertFalse(retiredNames.isEmpty)
        let replacement = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 74, count: 32),
            mode: .persistent,
            supportDirectory: directory
        )

        let replacementSummaries = try await replacement.loadSummaries(maximumItems: 100)
        let replacementPayload = try await replacement.payload(id: saved.id)
        XCTAssertTrue(replacementSummaries.isEmpty)
        XCTAssertNil(replacementPayload)

        for filename in retiredNames {
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(filename).path))
        }
        let reopened = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 73, count: 32), mode: .persistent, supportDirectory: directory)
        let recoveredPayload = try await reopened.payload(id: saved.id)
        XCTAssertEqual(recoveredPayload, fixturePayload)
    }

    func testSessionHistoryDoesNotCreateAMissingSupportDirectory() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let missingDirectory = directory.appendingPathComponent("missing/support", isDirectory: true)
        let store = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 75, count: 32),
            mode: .sessionOnly,
            supportDirectory: missingDirectory
        )
        let saved = try await saveFixture(in: store)
        let payload = try await store.payload(id: saved.id)
        XCTAssertEqual(payload, fixturePayload)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingDirectory.path))
    }

    func testSessionHistoryWorksWithAnUnusableSupportDirectoryWithoutChangingFiles() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let unusableDirectory = directory.appendingPathComponent("not-a-directory")
        let sentinel = Data("existing unrelated file".utf8)
        try sentinel.write(to: unusableDirectory)

        let store = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 76, count: 32),
            mode: .sessionOnly,
            supportDirectory: unusableDirectory
        )
        let saved = try await saveFixture(in: store)
        let payload = try await store.payload(id: saved.id)
        XCTAssertEqual(payload, fixturePayload)
        XCTAssertEqual(try Data(contentsOf: unusableDirectory), sentinel)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["not-a-directory"])
    }

    func testSessionHistoryPreservesAllExistingFiles() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let retired = "clipboard-v2-\(String(repeating: "a", count: 64)).sqlite3"
        let ownedFiles = ["clipboard.sqlite3", "clipboard.sqlite3-wal", "clipboard.sqlite3-shm"]
        let preservedFiles = [retired, retired + "-wal", retired + "-shm",
                            "unrelated.sqlite3", "clipboard.sqlite3.backup", "clipboard.sqlite3-wal-wal",
                            "clipboard-v2-\(String(repeating: "a", count: 63)).sqlite3",
                            // Keep a distinct identifier on case-insensitive macOS volumes.
                            "clipboard-v2-\(String(repeating: "C", count: 64)).sqlite3",
                            retired + ".backup"]
        let sentinel = Data("preserved unrelated bytes".utf8)
        for filename in ownedFiles + preservedFiles {
            try sentinel.write(to: directory.appendingPathComponent(filename))
        }
        let ownedLookingDirectory = directory.appendingPathComponent(
            "clipboard-v2-\(String(repeating: "b", count: 64)).sqlite3",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: ownedLookingDirectory, withIntermediateDirectories: true)
        try sentinel.write(to: ownedLookingDirectory.appendingPathComponent("keep.txt"))

        _ = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 77, count: 32),
            mode: .sessionOnly,
            supportDirectory: directory
        )

        for filename in ownedFiles + preservedFiles {
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(filename)), sentinel)
        }
        XCTAssertEqual(try Data(contentsOf: ownedLookingDirectory.appendingPathComponent("keep.txt")), sentinel)
    }

    func testSessionOnlyBuildPreservesHistoryForTheProvisionedBuild() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Data(repeating: 82, count: 32)
        var persistent: ClipboardStore? = try ClipboardHistoryStorage.open(
            keyData: key,
            mode: .persistent,
            supportDirectory: directory
        )
        let saved = try await saveFixture(in: XCTUnwrap(persistent))
        persistent = nil

        let session = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 83, count: 32),
            mode: .sessionOnly,
            supportDirectory: directory
        )
        let sessionItems = try await session.loadSummaries(maximumItems: 100)
        XCTAssertTrue(sessionItems.isEmpty)

        let reopened = try ClipboardHistoryStorage.open(
            keyData: key,
            mode: .persistent,
            supportDirectory: directory
        )
        let summaries = try await reopened.loadSummaries(maximumItems: 100)
        let payload = try await reopened.payload(id: saved.id)
        XCTAssertEqual(summaries.map(\.id), [saved.id])
        XCTAssertEqual(payload, fixturePayload)
    }

    func testPersistentOpenPreservesUnrelatedFilesAndDirectories() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let unknownFiles = ["clipboard.sqlite3.backup", "clipboard.sqlite3-wal-wal",
                            "clipboard-v2-\(String(repeating: "a", count: 63)).sqlite3",
                            "clipboard-v2-\(String(repeating: "C", count: 64)).sqlite3",
                            "clipboard-v2-\(String(repeating: "a", count: 64)).sqlite3.backup"]
        let sentinel = Data("preserved unrelated bytes".utf8)
        for filename in unknownFiles {
            try sentinel.write(to: directory.appendingPathComponent(filename))
        }
        let ownedLookingDirectory = directory.appendingPathComponent(
            "clipboard-v2-\(String(repeating: "b", count: 64)).sqlite3",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: ownedLookingDirectory, withIntermediateDirectories: true)
        try sentinel.write(to: ownedLookingDirectory.appendingPathComponent("keep.txt"))

        _ = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 84, count: 32),
            mode: .persistent,
            supportDirectory: directory
        )

        for filename in unknownFiles {
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(filename)), sentinel)
        }
        XCTAssertEqual(try Data(contentsOf: ownedLookingDirectory.appendingPathComponent("keep.txt")), sentinel)
    }

    func testSessionHistoryPreservesSymbolicLinksAndTheirTargets() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("unrelated-target")
        let sentinel = Data("symlink target stays intact".utf8)
        try sentinel.write(to: target)
        let link = directory.appendingPathComponent("clipboard.sqlite3")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        _ = try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 78, count: 32),
            mode: .sessionOnly,
            supportDirectory: directory
        )

        XCTAssertEqual(try Data(contentsOf: target), sentinel)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
    }

    func testInvalidKeyDoesNotRemoveExistingHistory() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = directory.appendingPathComponent("clipboard.sqlite3")
        let sentinel = Data("history survives rejected key".utf8)
        try sentinel.write(to: legacy)

        for mode in [ClipboardHistoryStorage.Mode.persistent, .sessionOnly] {
            XCTAssertThrowsError(try ClipboardHistoryStorage.open(
                keyData: Data(repeating: 1, count: 16),
                mode: mode,
                supportDirectory: directory
            ))
            XCTAssertEqual(try Data(contentsOf: legacy), sentinel)
        }
    }

    func testFailedReplacementOpenDoesNotRemoveExistingHistory() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Data(repeating: 79, count: 32)
        let identifier = SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined()
        let blockedDatabase = directory.appendingPathComponent("clipboard-v2-\(identifier).sqlite3", isDirectory: true)
        try FileManager.default.createDirectory(at: blockedDatabase, withIntermediateDirectories: true)
        let legacy = directory.appendingPathComponent("clipboard.sqlite3")
        let sentinel = Data("history survives failed open".utf8)
        try sentinel.write(to: legacy)

        XCTAssertThrowsError(try ClipboardHistoryStorage.open(
            keyData: key,
            mode: .persistent,
            supportDirectory: directory
        ))
        XCTAssertEqual(try Data(contentsOf: legacy), sentinel)
    }

    func testSessionHistoryWorksWithoutWriteAccessToExistingHistory() throws {
        let directory = try temporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let legacy = directory.appendingPathComponent("clipboard.sqlite3")
        let sentinel = Data("undeletable history".utf8)
        try sentinel.write(to: legacy)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)

        XCTAssertNoThrow(try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 80, count: 32),
            mode: .sessionOnly,
            supportDirectory: directory
        ))
        XCTAssertEqual(try Data(contentsOf: legacy), sentinel)
    }

    func testSessionHistoryDoesNotRequireReadingTheSupportDirectory() throws {
        let directory = try temporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: directory.path)

        XCTAssertNoThrow(try ClipboardHistoryStorage.open(
            keyData: Data(repeating: 81, count: 32),
            mode: .sessionOnly,
            supportDirectory: directory
        ))
    }

    private var fixturePayload: ClipboardPayload {
        .init(items: [
            .init(representations: [
                .init(type: "public.text", data: Data("private history fixture".utf8)),
            ]),
        ])
    }

    private func saveFixture(in store: ClipboardStore) async throws -> ClipboardItemSummary {
        try await store.save(
            payload: fixturePayload,
            kind: .text,
            preview: "private history fixture",
            sourceBundleIdentifier: "example.fixture",
            retentionDays: 7,
            maximumItems: 100
        )
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliHistoryStorage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
