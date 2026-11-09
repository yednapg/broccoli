import AppKit
import BroccoliCore
import ImageIO
import XCTest
@testable import BroccoliApp

@MainActor
final class ClipboardCaptureTests: XCTestCase {
    func testHTMLAndUnicodeRoundTripThroughEncryptedHistoryWithAllRichRepresentations() async throws {
        let emoji = "👩🏽‍💻 👨‍👩‍👧‍👦 🏳️‍🌈 🥦 café e\u{301}"
        let html = Data("<p><strong>\(emoji)</strong></p>".utf8)
        let originals: [ClipboardRepresentation] = [
            .init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(emoji.utf8)),
            .init(type: NSPasteboard.PasteboardType.html.rawValue, data: html),
            .init(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1 rich text}".utf8)),
            .init(type: NSPasteboard.PasteboardType.rtfd.rawValue, data: Data([1, 3, 5, 7])),
        ]
        let source = try pasteboard(representations: originals)
        let captured = try XCTUnwrap(ClipboardCaptureBuilder.capture(source, preferences: .init()))
        XCTAssertEqual(captured.kind, .text)
        XCTAssertEqual(captured.preview, emoji)
        XCTAssertEqual(captured.payload.items.first?.representations, originals)

        let (store, directory) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let summary = try await store.save(
            payload: captured.payload,
            kind: captured.kind,
            preview: captured.preview,
            sourceBundleIdentifier: "com.apple.TextEdit",
            retentionDays: 7,
            maximumItems: 100
        )
        let loaded = try await store.payload(id: summary.id)
        XCTAssertEqual(loaded, captured.payload)
        let summaries = try await store.loadSummaries(maximumItems: 100)
        XCTAssertEqual(summaries.first?.sourceBundleIdentifier, "com.apple.TextEdit")
        XCTAssertEqual(summaries.first?.preview, emoji)
        let restored = try pasteboard()
        XCTAssertTrue(ClipboardPasteboardWriter.write(try XCTUnwrap(loaded), to: restored))
        XCTAssertEqual(restored.string(forType: .string), emoji)
        for representation in originals {
            XCTAssertEqual(restored.data(forType: .init(representation.type)), representation.data)
        }
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let bytes = try Data(contentsOf: file)
            XCTAssertNil(bytes.range(of: html), "HTML must remain encrypted on disk")
            XCTAssertNil(bytes.range(of: Data(emoji.utf8)), "Preview must remain encrypted on disk")
        }
    }

    func testAnimatedGIFRetainsOriginalBytesAndStillImageAlternativeThroughEncryptedHistory() async throws {
        let gif = Self.animatedGIF
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithData(gif as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(imageSource), 2)
        let original: [ClipboardRepresentation] = [
            .init(type: NSPasteboard.PasteboardType.png.rawValue, data: Data([2, 4, 6, 8])),
            .init(type: ClipboardCaptureBuilder.gifType.rawValue, data: gif),
        ]
        let source = try pasteboard(representations: original)
        let captured = try XCTUnwrap(ClipboardCaptureBuilder.capture(source, preferences: .init()))
        XCTAssertEqual(captured.kind, .image)
        XCTAssertEqual(captured.preview, "Image")
        XCTAssertEqual(captured.payload.items.first?.representations, original)

        let (store, directory) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let summary = try await store.save(
            payload: captured.payload,
            kind: captured.kind,
            preview: captured.preview,
            sourceBundleIdentifier: nil,
            retentionDays: 7,
            maximumItems: 100
        )
        var preferences = ClipboardPreferences()
        preferences.enabled = true
        let monitor = ClipboardMonitor(store: store, preferences: preferences)
        let representation = await monitor.imageRepresentation(id: summary.id)
        XCTAssertEqual(representation, original[1], "Thumbnail reads must prefer the original GIF")
        let loaded = try await store.payload(id: summary.id)
        let payload = try XCTUnwrap(loaded)
        let destination = try pasteboard()
        XCTAssertTrue(ClipboardPasteboardWriter.write(payload, to: destination))
        XCTAssertEqual(destination.data(forType: ClipboardCaptureBuilder.gifType), gif)
        XCTAssertEqual(destination.data(forType: .png), original[0].data)

        preferences.capturesImages = false
        let imageDisabledMonitor = ClipboardMonitor(store: store, preferences: preferences)
        let disabledImage = await imageDisabledMonitor.imageRepresentation(id: summary.id)
        XCTAssertNil(disabledImage)
        preferences.enabled = false
        preferences.capturesImages = true
        let historyDisabledMonitor = ClipboardMonitor(store: store, preferences: preferences)
        let disabledHistory = await historyDisabledMonitor.imageRepresentation(id: summary.id)
        XCTAssertNil(disabledHistory)
        preferences.enabled = true
        preferences.maximumItemBytes = gif.count - 1
        let boundedMonitor = ClipboardMonitor(store: store, preferences: preferences)
        let oversize = await boundedMonitor.imageRepresentation(id: summary.id)
        XCTAssertNil(oversize)
        let missing = await monitor.imageRepresentation(id: "missing-item")
        XCTAssertNil(missing)
    }

    func testHTMLOnlyIsCapturedWithoutRenderingOrFetchingExternalResources() throws {
        let html = Data("<img src='https://example.invalid/private.png'><b>Rich text</b>".utf8)
        let source = try pasteboard(representations: [.init(type: NSPasteboard.PasteboardType.html.rawValue, data: html)])
        let captured = try XCTUnwrap(ClipboardCaptureBuilder.capture(source, preferences: .init()))
        XCTAssertEqual(captured.kind, .text)
        XCTAssertEqual(captured.preview, "Clipboard item")
        XCTAssertEqual(captured.payload.items[0].representations[0].data, html)
        var preferences = ClipboardPreferences()
        preferences.capturesText = false
        XCTAssertNil(ClipboardCaptureBuilder.capture(source, preferences: preferences))
    }

    func testDisabledTextURLAndFileRepresentationsCannotLeakIntoImagePreview() throws {
        for disabledType: NSPasteboard.PasteboardType in [.string, .URL, .fileURL, .html] {
            var preferences = ClipboardPreferences()
            if disabledType == .string || disabledType == .html { preferences.capturesText = false }
            if disabledType == .URL { preferences.capturesURLs = false }
            if disabledType == .fileURL { preferences.capturesFiles = false }
            let source = try pasteboard(representations: [
                .init(type: disabledType.rawValue, data: Data("file:///private/secret.txt".utf8)),
                .init(type: ClipboardCaptureBuilder.gifType.rawValue, data: Self.animatedGIF),
            ])
            let captured = try XCTUnwrap(ClipboardCaptureBuilder.capture(source, preferences: preferences))
            XCTAssertEqual(captured.preview, "Image", disabledType.rawValue)
            XCTAssertEqual(captured.kind, .image)
            XCTAssertEqual(captured.payload.items[0].representations.map(\.type), [ClipboardCaptureBuilder.gifType.rawValue])
        }
    }

    func testDisabledGIFIsExcludedWhileTextRemainsAvailable() throws {
        var preferences = ClipboardPreferences()
        preferences.capturesImages = false
        let source = try pasteboard(representations: [
            .init(type: ClipboardCaptureBuilder.gifType.rawValue, data: Self.animatedGIF),
            .init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("image description".utf8)),
        ])
        let captured = try XCTUnwrap(ClipboardCaptureBuilder.capture(source, preferences: preferences))
        XCTAssertEqual(captured.kind, .text)
        XCTAssertEqual(captured.preview, "image description")
        XCTAssertEqual(captured.payload.items[0].representations.map(\.type), [NSPasteboard.PasteboardType.string.rawValue])
    }

    func testGIFAndHTMLShareTheExistingTotalByteLimit() throws {
        let gif = Self.animatedGIF
        let html = Data("<p>text</p>".utf8)
        let source = try pasteboard(representations: [
            .init(type: ClipboardCaptureBuilder.gifType.rawValue, data: gif),
            .init(type: NSPasteboard.PasteboardType.html.rawValue, data: html),
        ])
        var preferences = ClipboardPreferences()
        XCTAssertEqual(preferences.maximumItemBytes, 10 * 1_024 * 1_024)
        preferences.maximumItemBytes = gif.count + html.count
        XCTAssertNotNil(ClipboardCaptureBuilder.capture(source, preferences: preferences))
        preferences.maximumItemBytes -= 1
        XCTAssertNil(ClipboardCaptureBuilder.capture(source, preferences: preferences))
        preferences.capturesText = false
        preferences.maximumItemBytes = gif.count
        XCTAssertNotNil(ClipboardCaptureBuilder.capture(source, preferences: preferences))
    }

    func testGIFAndHTMLDoNotChangeSensitiveMarkerOrIgnoredSourcePolicies() throws {
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "example.password"] {
            let source = try pasteboard(representations: [
                .init(type: ClipboardCaptureBuilder.gifType.rawValue, data: Self.animatedGIF),
                .init(type: NSPasteboard.PasteboardType.html.rawValue, data: Data("<b>secret</b>".utf8)),
                .init(type: marker, data: Data()),
            ])
            XCTAssertTrue(ClipboardCaptureBuilder.containsSensitiveMarker(source))
        }
        var preferences = ClipboardPreferences()
        for source in ClipboardPreferences.defaultIgnoredBundleIdentifiers {
            XCTAssertTrue(ClipboardCaptureBuilder.shouldIgnoreSource(source, preferences: preferences))
        }
        preferences.ignoredBundleIdentifiers.insert("example.ignored")
        XCTAssertTrue(ClipboardCaptureBuilder.shouldIgnoreSource("example.ignored", preferences: preferences))
        XCTAssertTrue(ClipboardCaptureBuilder.shouldIgnoreSource("dev.gauravpandey.broccoli", preferences: preferences))
        for sourceDistribution in AppDistribution.allCases {
            for runningDistribution in AppDistribution.allCases {
                XCTAssertTrue(ClipboardCaptureBuilder.shouldIgnoreSource(
                    sourceDistribution.bundleIdentifier, preferences: preferences,
                    broccoliBundleIdentifier: runningDistribution.bundleIdentifier))
            }
        }
        XCTAssertFalse(ClipboardCaptureBuilder.shouldIgnoreSource(nil, preferences: preferences))
    }

    func testDisablingHistoryRejectsAnAlreadyQueuedSummaryReload() async throws {
        let (store, directory) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await seedHistory(store)
        var preferences = ClipboardPreferences()
        preferences.enabled = true
        let monitor = ClipboardMonitor(store: store, preferences: preferences, pasteboard: try pasteboard())
        defer { monitor.stop() }
        let republished = expectation(description: "Disabled history never republishes an older reload")
        republished.isInverted = true
        monitor.onChange = { if !$0.isEmpty { republished.fulfill() } }

        // Both calls are synchronous on the main actor. The reload task queued by start
        // cannot publish until after disabling has invalidated its generation.
        monitor.start()
        preferences.enabled = false
        monitor.update(preferences: preferences)
        XCTAssertTrue(monitor.summaries.isEmpty)
        await fulfillment(of: [republished], timeout: 0.15)
        XCTAssertTrue(monitor.summaries.isEmpty)
        XCTAssertTrue(monitor.filteredSummaries(query: "private").isEmpty)
        let stored = try await store.loadSummaries(maximumItems: 100)
        XCTAssertEqual(stored.count, 1, "Disabling capture preserves encrypted history")
    }

    func testClearingHistoryImmediatelyPurgesSummariesAndRejectsQueuedReloads() async throws {
        let (store, directory) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try await seedHistory(store)
        var preferences = ClipboardPreferences()
        preferences.enabled = true
        let monitor = ClipboardMonitor(store: store, preferences: preferences, pasteboard: try pasteboard())
        defer { monitor.stop() }
        let initialLoad = expectation(description: "Existing history is initially visible")
        monitor.onChange = { if !$0.isEmpty { initialLoad.fulfill() } }
        monitor.start()
        await fulfillment(of: [initialLoad], timeout: 2)
        XCTAssertEqual(monitor.summaries.count, 1)
        let completed = expectation(description: "Cleared history reload completes")
        var clearReturned = false
        monitor.onChange = { items in
            XCTAssertTrue(items.isEmpty, "A pre-clear reload must not restore deleted summaries")
            if clearReturned { completed.fulfill() }
        }

        monitor.start()
        monitor.clear()
        clearReturned = true
        XCTAssertTrue(monitor.summaries.isEmpty)
        await fulfillment(of: [completed], timeout: 2)
        XCTAssertTrue(monitor.filteredSummaries(query: "").isEmpty)
        let stored = try await store.loadSummaries(maximumItems: 100)
        XCTAssertTrue(stored.isEmpty)
    }

    private func seedHistory(_ store: ClipboardStore) async throws {
        _ = try await store.save(
            payload: .init(items: [.init(representations: [
                .init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("private fixture".utf8)),
            ])]),
            kind: .text,
            preview: "private fixture",
            sourceBundleIdentifier: nil,
            retentionDays: 7,
            maximumItems: 100
        )
    }

    private func pasteboard(representations: [ClipboardRepresentation] = []) throws -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("BroccoliClipboardCaptureTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        if !representations.isEmpty {
            let item = NSPasteboardItem()
            for representation in representations {
                XCTAssertTrue(item.setData(representation.data, forType: .init(representation.type)))
            }
            XCTAssertTrue(pasteboard.writeObjects([item]))
        }
        let name = pasteboard.name.rawValue
        addTeardownBlock {
            await MainActor.run { NSPasteboard(name: .init(name)).releaseGlobally() }
        }
        return pasteboard
    }

    private func temporaryStore() throws -> (ClipboardStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliClipboardFormats-\(UUID().uuidString)", isDirectory: true)
        return (
            try ClipboardStore(databaseURL: directory.appendingPathComponent("history.sqlite3"), keyData: Data(repeating: 83, count: 32)),
            directory
        )
    }

    private static var animatedGIF: Data {
        // Two one-pixel frames, with a shared palette and a looping animation extension.
        var bytes = Array("GIF89a".utf8)
        bytes += [1, 0, 1, 0, 0x80, 0, 0, 0, 0, 0, 255, 255, 255]
        bytes += [0x21, 0xff, 0x0b] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]
        for pixel: UInt8 in [0x44, 0x4c] {
            bytes += [0x21, 0xf9, 4, 0, 10, 0, 0, 0]
            bytes += [0x2c, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, pixel, 1, 0]
        }
        bytes.append(0x3b)
        return Data(bytes)
    }
}
