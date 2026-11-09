@preconcurrency import AppKit
import CryptoKit
import Foundation

/// Identifies one persisted bitmap.
///
/// The drawing context is part of the identity because artwork is materialized per
/// appearance, contrast, point size and display scale. `validityToken` carries the source's
/// own version — a bundle's modification date, or the running OS build for system-vended
/// content-type artwork — so an updated application or a macOS upgrade invalidates its
/// entries instead of pinning stale pixels.
/// `nativeAppearance` identifies the independent Icon & widget style generation.
struct NativeIconDiskCacheKey: Hashable, Sendable {
    let source: String
    let validityToken: String
    let appearance: String
    let increasesContrast: Bool
    let pointSize: CGFloat
    let backingScale: CGFloat
    let nativeAppearance: UUID

    var fileName: String {
        var components = [
            source,
            validityToken,
            NativeIconDiskCache.operatingSystemToken,
            appearance,
        ]
        // Explicit drawing contexts and startup before the first style sample can keep
        // their old cache. A witnessed native style never consumes those legacy pixels.
        if nativeAppearance != NativeIconAppearance.emptyIdentity {
            components.insert("native-style-v1", at: 0)
            components.append(nativeAppearance.uuidString)
        }
        components += [
            increasesContrast ? "contrast" : "standard",
            String(format: "%.2f", pointSize),
            String(format: "%.2f", backingScale),
        ]
        let descriptor = components.joined(separator: "|")
        let digest = SHA256.hash(data: Data(descriptor.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".png"
    }
}

/// Persists materialized native artwork between launches.
///
/// Icon Services is only slow the first time a process asks for a given application or
/// Settings pane; later requests in the same process are served from its own cache. That is
/// why the launcher felt slow at first launch and after a quit, then felt fine. Keeping the
/// finished bitmap on disk moves that first cost off the launch path entirely.
///
/// Only fully resolved artwork is written. A generic Icon Services placeholder must never be
/// persisted, or the wrong icon would survive every future launch.
final class NativeIconDiskCache: @unchecked Sendable {
    static let shared = NativeIconDiskCache()
    /// Roughly an installed application catalog across two appearances. Small enough that the
    /// directory stays a few megabytes of 80-pixel PNGs.
    static let entryLimit = 768

    static let operatingSystemToken: String = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }()

    private let directory: URL?
    private let lock = NSLock()
    private let maximumEntries: Int
    private let pruneInterval: Int
    private var writesUntilPrune = 0

    init(directory: URL? = NativeIconDiskCache.defaultDirectory(),
         entryLimit: Int = NativeIconDiskCache.entryLimit, pruneInterval: Int = 64) {
        self.directory = directory
        maximumEntries = max(1, entryLimit)
        self.pruneInterval = max(1, pruneInterval)
    }

    static func defaultDirectory(
        bundleIdentifier: String = AppIdentity.bundleIdentifier,
        baseDirectory: URL? = nil
    ) -> URL? {
        guard let base = baseDirectory ?? FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        ).first else { return nil }
        let directory = base
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("NativeIcons", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
        } catch {
            return nil
        }
        return directory
    }

    /// A bundle's modification date. Absent metadata yields `nil`, which disables persistence
    /// for that source rather than caching something we cannot invalidate.
    static func key(forFileAt url: URL, context: IconRenderContext) -> NativeIconDiskCacheKey? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        guard let modifiedAt = values?.contentModificationDate else { return nil }
        return NativeIconDiskCacheKey(
            source: url.standardizedFileURL.path,
            validityToken: String(Int(modifiedAt.timeIntervalSince1970)),
            appearance: context.nativeAppearance == NativeIconAppearance.emptyIdentity ? context.appearance.rawValue : "native",
            increasesContrast: context.increasesContrast,
            pointSize: context.pointSize,
            backingScale: context.backingScale,
            nativeAppearance: context.nativeAppearance
        )
    }

    static func key(
        forContentTypeIdentifier identifier: String,
        context: IconRenderContext
    ) -> NativeIconDiskCacheKey {
        NativeIconDiskCacheKey(
            source: "uti:" + identifier,
            validityToken: operatingSystemToken,
            appearance: context.nativeAppearance == NativeIconAppearance.emptyIdentity ? context.appearance.rawValue : "native",
            increasesContrast: context.increasesContrast,
            pointSize: context.pointSize,
            backingScale: context.backingScale,
            nativeAppearance: context.nativeAppearance
        )
    }

    func icon(for key: NativeIconDiskCacheKey, pointSize: CGFloat) -> MaterializedSystemSettingsIcon? {
        guard let url = directory?.appendingPathComponent(key.fileName) else { return nil }
        return autoreleasepool {
            guard let data = try? Data(contentsOf: url),
                  let stored = NSBitmapImageRep(data: data),
                  let decoded = stored.cgImage else { return nil }
            // Rebuild an unpacked bitmap so pixel geometry and cost are exactly what the
            // in-memory cache accounts for, independent of how the PNG was encoded.
            let pixels = max(1, stored.pixelsWide)
            guard let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixels,
                pixelsHigh: pixels,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bitmapFormat: [],
                bytesPerRow: 0,
                bitsPerPixel: 0
            ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
            let rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
            context.cgContext.clear(rect)
            context.cgContext.draw(decoded, in: rect)
            context.flushGraphics()
            bitmap.size = NSSize(width: pointSize, height: pointSize)

            let image = NSImage(size: bitmap.size)
            image.addRepresentation(bitmap)
            image.isTemplate = false
            return MaterializedSystemSettingsIcon(image: image, bitmap: bitmap)
        }
    }

    func store(_ icon: MaterializedSystemSettingsIcon, for key: NativeIconDiskCacheKey) {
        guard !icon.isProvisional, let directory else { return }
        autoreleasepool {
            guard let bitmap = icon.image.representations.first as? NSBitmapImageRep,
                  let data = bitmap.representation(using: .png, properties: [:]) else { return }
            try? data.write(to: directory.appendingPathComponent(key.fileName), options: .atomic)
        }
        pruneIfNeeded(in: directory)
    }

    /// Amortize sweeps across writes, including style generations created while the app
    /// stays running. Disk entries remain bounded by the limit plus one write interval.
    private func pruneIfNeeded(in directory: URL) {
        lock.lock()
        writesUntilPrune -= 1
        if writesUntilPrune > 0 {
            lock.unlock()
            return
        }
        writesUntilPrune = pruneInterval
        lock.unlock()

        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), entries.count > maximumEntries else { return }
        let dated = entries.map { url -> (URL, Date) in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            return (url, values?.contentModificationDate ?? .distantPast)
        }.sorted { $0.1 < $1.1 }
        for (url, _) in dated.prefix(dated.count - maximumEntries) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
