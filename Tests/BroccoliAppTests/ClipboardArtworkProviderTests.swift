import AppKit
import BroccoliCore
import Synchronization
import XCTest
@testable import BroccoliApp

@MainActor
final class ClipboardArtworkProviderTests: XCTestCase {
    func testSourceApplicationUsesStoredBundleAndFallsBackWhenUnknown() throws {
        let provider = ClipboardArtworkProvider(applicationURL: {
            $0 == "test.source" ? URL(fileURLWithPath: "/Applications/Source.app") : nil
        }, imageLoader: { _ in XCTFail("Text must not decrypt an image payload"); return nil })
        let text = summary("text", source: "test.source")
        let unknown = summary("unknown", source: "test.removed")
        provider.update([text, unknown])
        let entry = ClipboardArtworkProvider.entry(for: text)
        XCTAssertEqual(provider.sourceApplication(for: entry)?.iconKey, "/Applications/Source.app")
        XCTAssertNil(provider.sourceApplication(for: ClipboardArtworkProvider.entry(for: unknown)))
        XCTAssertEqual(provider.iconKeys(dependingOn: "/Applications/Source.app"), [entry.iconKey])
        XCTAssertEqual(entry.kind, .clipboard)
        XCTAssertEqual(entry.target, .clipboardItem(id: text.id))
        XCTAssertNil(provider.thumbnail(for: entry, context: .init(appearance: .dark)))
        let command = SearchEntry(id: "command:clipboard", kind: .clipboard, title: "Clipboard History", target: .clipboardCommand)
        XCTAssertNil(provider.sourceApplication(for: command))
        provider.update([])
        XCTAssertNil(provider.sourceApplication(for: entry))
    }

    func testNativeSourceIconUsesTheExistingCacheAndRefreshesClipboardRows() async throws {
        let icon = try nativeIcon()
        let calls = Mutex(0)
        let provider = ClipboardArtworkProvider(applicationURL: { _ in URL(fileURLWithPath: "/Applications/Source.app") }, imageLoader: { _ in nil })
        let item = summary("text", source: "test.source")
        provider.update([item])
        let entry = ClipboardArtworkProvider.entry(for: item)
        let cache = IconCache(startsNativeIconResolution: false, applicationIconOperation: { _, _ in
            calls.withLock { $0 += 1 }
            return icon
        })
        cache.clipboardArtworkProvider = provider
        var loaded: [String] = []
        cache.onIconLoaded = { loaded.append($0) }
        let context = IconRenderContext(appearance: .dark, pointSize: 45, backingScale: 2)
        _ = cache.image(for: entry, context: context)
        try await waitFor { loaded.contains(entry.iconKey) }
        let first = cache.image(for: entry, context: context)
        XCTAssertTrue(first === icon.image)
        XCTAssertFalse(first.isTemplate)
        for _ in 0..<20 { XCTAssertTrue(cache.image(for: entry, context: context) === first) }
        XCTAssertEqual(calls.withLock { $0 }, 1)
    }

    func testThumbnailLoadsOnlyOnDemandAndClearingHistoryDiscardsIt() async throws {
        let data = try imageData()
        var requests = 0
        let provider = ClipboardArtworkProvider(applicationURL: { _ in nil }, imageLoader: { _ in
            requests += 1
            return ClipboardRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: data)
        })
        let item = summary("image", source: nil, kind: .image)
        provider.update([item])
        let entry = ClipboardArtworkProvider.entry(for: item)
        let context = IconRenderContext(appearance: .light, pointSize: 45, backingScale: 2)
        XCTAssertEqual(requests, 0)
        var loaded = false
        provider.onImageLoaded = { _ in loaded = true }
        XCTAssertNil(provider.thumbnail(for: entry, context: context))
        try await waitFor { loaded }
        let first = try XCTUnwrap(provider.thumbnail(for: entry, context: context))
        XCTAssertLessThanOrEqual(first.representations.map(\.pixelsWide).max() ?? 0, 90)
        XCTAssertTrue(provider.thumbnail(for: entry, context: context) === first)
        XCTAssertEqual(requests, 1)
        provider.update([])
        XCTAssertNil(provider.thumbnail(for: entry, context: context))
        provider.update([item])
        loaded = false
        XCTAssertNil(provider.thumbnail(for: entry, context: context))
        try await waitFor { loaded }
        XCTAssertEqual(requests, 2)
    }

    func testCorruptImageKeepsSourceIconAndDoesNotRepeatedlyDecrypt() async throws {
        var requests = 0
        let provider = ClipboardArtworkProvider(applicationURL: { _ in nil }, imageLoader: { _ in
            requests += 1
            return ClipboardRepresentation(type: "com.compuserve.gif", data: Data([1, 2, 3]))
        })
        let item = summary("broken", source: nil, kind: .image)
        provider.update([item])
        let entry = ClipboardArtworkProvider.entry(for: item)
        let context = IconRenderContext(appearance: .dark)
        var finished = false
        provider.onImageLoaded = { _ in finished = true }
        XCTAssertNil(provider.thumbnail(for: entry, context: context))
        try await waitFor { finished }
        for _ in 0..<10 { XCTAssertNil(provider.thumbnail(for: entry, context: context)) }
        XCTAssertEqual(requests, 1)
    }

    func testThumbnailPayloadsHaveAtMostTwoConcurrentRequests() async throws {
        let data = try imageData()
        var active = 0
        var peak = 0
        var completed = 0
        let provider = ClipboardArtworkProvider(applicationURL: { _ in nil }, imageLoader: { _ in
            active += 1
            peak = max(peak, active)
            try? await Task.sleep(for: .milliseconds(20))
            active -= 1
            return ClipboardRepresentation(type: NSPasteboard.PasteboardType.png.rawValue, data: data)
        })
        let items = (0..<6).map { summary("image:\($0)", source: nil, kind: .image) }
        provider.update(items)
        provider.onImageLoaded = { _ in completed += 1 }
        for item in items {
            _ = provider.thumbnail(for: ClipboardArtworkProvider.entry(for: item), context: .init(appearance: .dark))
        }
        try await waitFor { completed == 6 }
        XCTAssertEqual(peak, 2)
    }

    func testDeletedClipboardRowsDiscardArtworkAndPrivateText() throws {
        let icon = try nativeIcon().image
        for design in [LauncherDesign.liquidGlass, .minimal] {
            let row = ResultRowView()
            let item = summary("private", source: nil)
            let entry = ClipboardArtworkProvider.entry(for: item)
            row.configure(result: .init(entry: entry, score: 1), icon: icon, confirmation: false,
                          row: 0, selected: false, theme: LauncherThemeController().descriptor(for: .defaults(design: design)))
            row.discardClipboardContent(except: [item.id])
            XCTAssertEqual(row.clipboardItemID, item.id)
            row.discardClipboardContent(except: [])
            XCTAssertNil(row.clipboardItemID)
            XCTAssertTrue(row.subviews.compactMap { $0 as? NSTextField }.allSatisfy { $0.stringValue.isEmpty })
            XCTAssertTrue(row.subviews.compactMap { $0 as? NSImageView }.allSatisfy { $0.image == nil })
        }
    }

    func testHiddenLauncherDoesNotRetainDeletedClipboardModels() {
        _ = NSApplication.shared
        let panel = LauncherPanelController(expansionAnimationDuration: { 0 })
        panel.showForAutomatedTests()
        panel.setMode(.clipboard(query: ""))
        let entry = ClipboardArtworkProvider.entry(for: summary("private", source: nil))
        panel.apply([RankedResult(entry: entry, score: 1)])
        XCTAssertEqual(panel.listedResultIDs, [entry.id])
        panel.dismiss(notify: false)
        panel.discardClipboardContent(except: [])
        XCTAssertTrue(panel.listedResultIDs.isEmpty)
    }

    private func summary(_ id: String, source: String?, kind: ClipboardContentKind = .text) -> ClipboardItemSummary {
        ClipboardItemSummary(id: id, kind: kind, preview: "Fixture", sourceBundleIdentifier: source, createdAt: Date(), byteCount: 16)
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    private func imageData() throws -> Data {
        let image = NSImage(size: NSSize(width: 240, height: 120))
        image.lockFocus()
        NSColor.systemRed.setFill()
        NSRect(x: 0, y: 0, width: 240, height: 120).fill()
        image.unlockFocus()
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        return try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
    }

    private func nativeIcon() throws -> MaterializedSystemSettingsIcon {
        let image = try XCTUnwrap(NSImage(data: imageData()))
        return try XCTUnwrap(SystemSettingsNativeIconResolver.materializeImage(image, pointSize: 45, backingScale: 2))
    }
}
