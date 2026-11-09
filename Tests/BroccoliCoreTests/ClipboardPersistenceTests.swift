import Foundation
import Testing
@testable import BroccoliCore

struct ClipboardPersistenceTests {
    @Test func cipherRoundTripAndTamperRejection() throws {
        let cipher = try ClipboardCipher(keyData: Data(repeating: 7, count: 32))
        let original = Data("private clipboard text".utf8)
        let sealed = try cipher.seal(original)
        #expect(try cipher.open(sealed) == original)

        var tampered = sealed
        tampered[tampered.startIndex] ^= 0xff
        #expect(throws: ClipboardPersistenceError.self) { try cipher.open(tampered) }
    }

    @Test func encryptedStoreRoundTripDeduplicatesAndClears() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliClipboardTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ClipboardStore(
            databaseURL: directory.appendingPathComponent("history.sqlite3"),
            keyData: Data(repeating: 11, count: 32)
        )
        let payload = ClipboardPayload(items: [
            ClipboardPayloadItem(representations: [
                ClipboardRepresentation(type: "public.utf8-plain-text", data: Data("hello".utf8)),
            ]),
        ])

        _ = try await store.save(
            payload: payload,
            kind: .text,
            preview: "hello",
            sourceBundleIdentifier: "example.source",
            retentionDays: 7,
            maximumItems: 100
        )
        let newest = try await store.save(
            payload: payload,
            kind: .text,
            preview: "hello",
            sourceBundleIdentifier: "example.source",
            retentionDays: 7,
            maximumItems: 100
        )

        let summaries = try await store.loadSummaries(maximumItems: 100)
        #expect(summaries.count == 1)
        #expect(summaries.first?.id == newest.id)
        #expect(try await store.payload(id: newest.id) == payload)
        let rawDatabase = try Data(contentsOf: directory.appendingPathComponent("history.sqlite3"))
        #expect(!String(decoding: rawDatabase, as: UTF8.self).contains("hello"))
        try await store.clear()
        #expect(try await store.loadSummaries(maximumItems: 100).isEmpty)
    }

    @Test func retentionRemovesExpiredItems() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliClipboardExpiry-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ClipboardStore(
            databaseURL: directory.appendingPathComponent("history.sqlite3"),
            keyData: Data(repeating: 19, count: 32)
        )
        let payload = ClipboardPayload(items: [
            .init(representations: [.init(type: "public.text", data: Data("expired".utf8))]),
        ])
        _ = try await store.save(
            payload: payload,
            kind: .text,
            preview: "expired",
            sourceBundleIdentifier: nil,
            createdAt: Date().addingTimeInterval(-3 * 86_400),
            retentionDays: 1,
            maximumItems: 100
        )
        #expect(try await store.loadSummaries(maximumItems: 100).isEmpty)
    }

    @Test func inMemoryHistoryRoundTripsDeduplicatesAndClears() async throws {
        let store = try ClipboardStore(inMemoryWithKeyData: Data(repeating: 61, count: 32))
        let payload = ClipboardPayload(items: [
            .init(representations: [
                .init(type: "public.text", data: Data("session clipboard text".utf8)),
            ]),
        ])
        let now = Date()
        for offset in 0..<2 {
            _ = try await store.save(
                payload: payload,
                kind: .text,
                preview: "session clipboard text",
                sourceBundleIdentifier: "example.session",
                createdAt: now.addingTimeInterval(Double(offset)),
                retentionDays: 7,
                maximumItems: 100
            )
        }

        let summaries = try await store.loadSummaries(maximumItems: 100, now: now)
        #expect(summaries.count == 1)
        let summary = try #require(summaries.first)
        #expect(summary.preview == "session clipboard text")
        #expect(summary.sourceBundleIdentifier == "example.session")
        #expect(try await store.payload(id: summary.id) == payload)

        try await store.clear()
        #expect(try await store.loadSummaries(maximumItems: 100, now: now).isEmpty)
        #expect(try await store.payload(id: summary.id) == nil)
    }

    @Test func inMemoryHistoryEnforcesCountAndRetentionLimits() async throws {
        let store = try ClipboardStore(inMemoryWithKeyData: Data(repeating: 62, count: 32))
        let now = Date()
        for index in 0..<3 {
            let text = "session-\(index)"
            _ = try await store.save(
                payload: .init(items: [
                    .init(representations: [.init(type: "public.text", data: Data(text.utf8))]),
                ]),
                kind: .text,
                preview: text,
                sourceBundleIdentifier: nil,
                createdAt: now.addingTimeInterval(Double(index)),
                retentionDays: 1,
                maximumItems: 2
            )
        }

        let summaries = try await store.loadSummaries(maximumItems: 2, now: now)
        #expect(summaries.map(\.preview) == ["session-2", "session-1"])
        #expect(try await store.loadSummaries(
            maximumItems: 2,
            now: now.addingTimeInterval(2 * 86_400)
        ).isEmpty)
    }

    @Test func inMemoryHistoryIsPrivateToEachStoreEvenWithTheSameKey() async throws {
        let key = Data(repeating: 63, count: 32)
        var original: ClipboardStore? = try ClipboardStore(inMemoryWithKeyData: key)
        let summary = try await original?.save(
            payload: .init(items: [
                .init(representations: [.init(type: "public.text", data: Data("private session".utf8))]),
            ]),
            kind: .text,
            preview: "private session",
            sourceBundleIdentifier: nil,
            retentionDays: 7,
            maximumItems: 100
        )
        let replacement = try ClipboardStore(inMemoryWithKeyData: key)
        let originalID = try #require(summary?.id)
        #expect(try await replacement.loadSummaries(maximumItems: 100).isEmpty)
        #expect(try await replacement.payload(id: originalID) == nil)

        original = nil
        let nextSession = try ClipboardStore(inMemoryWithKeyData: key)
        #expect(try await nextSession.loadSummaries(maximumItems: 100).isEmpty)
    }

    @Test func inMemoryHistoryRejectsInvalidEncryptionKeys() throws {
        #expect(throws: ClipboardPersistenceError.self) {
            try ClipboardStore(inMemoryWithKeyData: Data(repeating: 1, count: 16))
        }
    }

    @Test func maximumItemLimitAndOwnerOnlyPermissions() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliClipboardLimit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("history.sqlite3")
        let store = try ClipboardStore(databaseURL: databaseURL, keyData: Data(repeating: 21, count: 32))

        for index in 0..<3 {
            let text = "item-\(index)"
            let payload = ClipboardPayload(items: [
                .init(representations: [.init(type: "public.text", data: Data(text.utf8))]),
            ])
            _ = try await store.save(
                payload: payload,
                kind: .text,
                preview: text,
                sourceBundleIdentifier: nil,
                retentionDays: 7,
                maximumItems: 2
            )
        }
        #expect(try await store.loadSummaries(maximumItems: 2).count == 2)

        let fileManager = FileManager.default
        let directoryMode = try fileManager.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
        #expect(directoryMode?.intValue == 0o700)
        for path in [databaseURL.path, databaseURL.path + "-wal", databaseURL.path + "-shm"]
            where fileManager.fileExists(atPath: path) {
            let mode = try fileManager.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o600)
        }
    }

    @Test func keyLossDiscardsUnreadableRecordsWithoutCrashing() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliClipboardKeyLoss-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("history.sqlite3")
        var original: ClipboardStore? = try ClipboardStore(
            databaseURL: databaseURL,
            keyData: Data(repeating: 31, count: 32)
        )
        let payload = ClipboardPayload(items: [
            .init(representations: [.init(type: "public.text", data: Data("private".utf8))]),
        ])
        _ = try await original?.save(
            payload: payload,
            kind: .text,
            preview: "private",
            sourceBundleIdentifier: nil,
            retentionDays: 7,
            maximumItems: 100
        )
        original = nil

        let replacement = try ClipboardStore(
            databaseURL: databaseURL,
            keyData: Data(repeating: 32, count: 32)
        )
        #expect(try await replacement.loadSummaries(maximumItems: 100).isEmpty)
    }

    @Test func corruptDatabaseFailsClosed() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliClipboardCorrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("history.sqlite3")
        try Data("not a sqlite database".utf8).write(to: databaseURL)

        #expect(throws: ClipboardPersistenceError.self) {
            try ClipboardStore(databaseURL: databaseURL, keyData: Data(repeating: 41, count: 32))
        }
    }

    @Test func existingDatabaseSidecarsAreSecuredWithoutOpeningHistory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliClipboardMigration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("history.sqlite3")
        for path in [databaseURL.path, databaseURL.path + "-wal", databaseURL.path + "-shm"] {
            FileManager.default.createFile(atPath: path, contents: Data())
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        }

        ClipboardStore.secureExistingStorage(at: databaseURL)

        for path in [databaseURL.path, databaseURL.path + "-wal", databaseURL.path + "-shm"] {
            let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
            #expect(mode?.intValue == 0o600)
        }
    }

    @Test func corruptStorageCanBeDiscardedAndRecreated() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliClipboardRecovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let databaseURL = directory.appendingPathComponent("history.sqlite3")
        try Data("corrupt sqlite".utf8).write(to: databaseURL)

        ClipboardStore.discardStorage(at: databaseURL)
        _ = try ClipboardStore(
            databaseURL: databaseURL,
            keyData: Data(repeating: 51, count: 32)
        )
        #expect(FileManager.default.fileExists(atPath: databaseURL.path))
    }
}
