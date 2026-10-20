@preconcurrency import AppKit
import BroccoliCore
import ImageIO
import UniformTypeIdentifiers

/// Presentation metadata stays in memory alongside the encrypted history's summaries.
/// Thumbnail bytes are decrypted only for requested rows and never written to disk.
@MainActor
final class ClipboardArtworkProvider {
    typealias ImageLoader = @MainActor (String) async -> ClipboardRepresentation?
    private let imageLoader: ImageLoader
    private let applicationURL: (String) -> URL?
    private var summaries: [String: ClipboardItemSummary] = [:]
    private var applications: [String: SearchEntry] = [:]
    private var resolvedBundles: Set<String> = []
    private let thumbnails = NSCache<NSString, NSImage>()
    private let composites = NSCache<NSString, NSImage>()
    private var tasks: [IconCacheKey: Task<Void, Never>] = [:]
    private struct Request {
        let id: String
        let iconKey: String
        let key: IconCacheKey
        let context: IconRenderContext
    }
    private var queued: [Request] = []
    private var keysByID: [String: Set<IconCacheKey>] = [:]
    private var failed: Set<IconCacheKey> = []
    var onImageLoaded: ((String) -> Void)?

    init(
        applicationURL: @escaping (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        imageLoader: @escaping ImageLoader
    ) {
        self.applicationURL = applicationURL
        self.imageLoader = imageLoader
        thumbnails.totalCostLimit = 8 * 1_024 * 1_024
        thumbnails.countLimit = 128
        composites.countLimit = 128
        composites.totalCostLimit = 8 * 1_024 * 1_024
    }

    static func entry(for summary: ClipboardItemSummary) -> SearchEntry {
        SearchEntry(
            id: "clipboard:\(summary.id)", kind: .clipboard, title: summary.preview,
            subtitle: "\(summary.kind.rawValue.capitalized) · \(summary.createdAt.formatted(date: .abbreviated, time: .shortened))",
            iconKey: "clipboard:item:\(summary.id)", target: .clipboardItem(id: summary.id))
    }

    func update(_ items: [ClipboardItemSummary]) {
        let next = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        if summaries.keys.contains(where: { next[$0] == nil }) { composites.removeAllObjects() }
        for id in summaries.keys where next[id] == nil {
            for key in keysByID.removeValue(forKey: id) ?? [] {
                tasks[key]?.cancel()
                thumbnails.removeObject(forKey: key.thumbnailKey)
                failed.remove(key)
            }
        }
        summaries = next
        queued.removeAll { next[$0.id] == nil }
        startQueuedThumbnails()
        let bundles = Set(items.compactMap(\.sourceBundleIdentifier))
        applications = applications.filter { bundles.contains($0.key) }
        resolvedBundles.formIntersection(bundles)
        for bundle in bundles where !resolvedBundles.contains(bundle) {
            resolvedBundles.insert(bundle)
            guard let url = applicationURL(bundle) else { continue }
            applications[bundle] = SearchEntry(
                id: url.path, kind: .application, title: url.deletingPathExtension().lastPathComponent,
                iconKey: url.path, target: .application(path: url.path, bundleIdentifier: bundle))
        }
    }

    func sourceApplication(for entry: SearchEntry) -> SearchEntry? {
        guard case .clipboardItem(let id) = entry.target,
              let bundle = summaries[id]?.sourceBundleIdentifier else { return nil }
        return applications[bundle]
    }

    func iconKeys(dependingOn applicationPath: String) -> [String] {
        summaries.values.compactMap { item in
            guard let bundle = item.sourceBundleIdentifier,
                  applications[bundle]?.iconKey == applicationPath else { return nil }
            return "clipboard:item:\(item.id)"
        }
    }

    func image(for entry: SearchEntry, context: IconRenderContext, sourceIcon: NSImage?) -> NSImage? {
        guard let thumbnail = thumbnail(for: entry, context: context) else { return nil }
        let identity = sourceIcon.map { String(describing: ObjectIdentifier($0)) } ?? "none"
        let key = "\(context.cacheKey(for: entry.iconKey).thumbnailKey):\(ObjectIdentifier(thumbnail)):\(identity)" as NSString
        if let cached = composites.object(forKey: key) { return cached }
        let image = Self.image(thumbnail, sourceIcon: sourceIcon, context: context)
        let pixels = Int(ceil(context.pointSize * context.backingScale))
        composites.setObject(image, forKey: key, cost: pixels * pixels * 4)
        return image
    }

    func thumbnail(for entry: SearchEntry, context: IconRenderContext) -> NSImage? {
        guard case .clipboardItem(let id) = entry.target, summaries[id]?.kind == .image else { return nil }
        let key = context.cacheKey(for: entry.iconKey)
        if let image = thumbnails.object(forKey: key.thumbnailKey) { return image }
        guard !failed.contains(key), tasks[key] == nil || tasks[key]?.isCancelled == true,
              !queued.contains(where: { $0.key == key }) else { return nil }
        // Only requested rows receive decoded pixels. Extra appearance contexts are bounded.
        if keysByID[id, default: []].count >= 8 {
            for old in keysByID.removeValue(forKey: id) ?? [] {
                tasks[old]?.cancel()
                thumbnails.removeObject(forKey: old.thumbnailKey)
                failed.remove(old)
            }
            queued.removeAll { $0.id == id }
        }
        keysByID[id, default: []].insert(key)
        queued.append(Request(id: id, iconKey: entry.iconKey, key: key, context: context))
        startQueuedThumbnails()
        return nil
    }

    private func startQueuedThumbnails() {
        while tasks.count < 2, let index = queued.firstIndex(where: { tasks[$0.key] == nil }) {
            let request = queued.remove(at: index)
            let (id, key, context) = (request.id, request.key, request.context)
            guard summaries[id] != nil else { continue }
            tasks[key] = Task { [weak self] in
                guard let self else { return }
                defer {
                    tasks.removeValue(forKey: key)
                    startQueuedThumbnails()
                }
                let representation = await imageLoader(id)
                guard !Task.isCancelled else { return }
                let png = await Task.detached(priority: .utility) {
                    representation.flatMap { Self.downsample($0.data, maximumPixels: Int(ceil(context.pointSize * context.backingScale))) }
                }.value
                guard !Task.isCancelled, summaries[id] != nil else { return }
                if let png, let image = NSImage(data: png) {
                    image.isTemplate = false
                    let pixels = min(512, Int(ceil(context.pointSize * context.backingScale)))
                    thumbnails.setObject(image, forKey: key.thumbnailKey, cost: pixels * pixels * 4)
                } else {
                    failed.insert(key)
                }
                onImageLoaded?(request.iconKey)
            }
        }
    }

    /// A row can use the original source app while a thumbnail is loading. Once decoded,
    /// keep the thumbnail's aspect ratio and identify its source with the native app badge.
    static func image(_ thumbnail: NSImage, sourceIcon: NSImage?, context: IconRenderContext) -> NSImage {
        let side = context.pointSize
        let liquid = side == LauncherLiquidGlassMetrics.resultIconSize
        let body = liquid ? LauncherLiquidGlassMetrics.resultIconBody : side
        let badgeSide = liquid ? LauncherLiquidGlassMetrics.resultSettingsBadgeSize : LauncherMinimalMetrics.resultSettingsBadgeSize
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let fit = min(body / max(1, thumbnail.size.width), body / max(1, thumbnail.size.height))
            let size = NSSize(width: thumbnail.size.width * fit, height: thumbnail.size.height * fit)
            thumbnail.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
            sourceIcon?.draw(in: NSRect(x: (side + body) / 2 - badgeSide, y: (side - body) / 2,
                                       width: badgeSide, height: badgeSide))
            return true
        }
        image.isTemplate = false
        return image
    }

    nonisolated private static func downsample(_ data: Data, maximumPixels: Int) -> Data? {
        guard !data.isEmpty, data.count <= 10 * 1_024 * 1_024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(512, max(1, maximumPixels)),
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
