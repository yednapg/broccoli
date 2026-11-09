import Foundation
import ImageIO

/// Downsamples the reference still off the main actor and keeps decoded pixels ready
/// for drawing. The preview never queries the user's selected desktop wallpaper.
enum LauncherPreviewWallpaperLoader {
    static let maximumPixelSize = 1_600
    static let previewURL = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")

    struct Thumbnail: Sendable {
        let image: CGImage
        let sourceSize: CGSize
    }

    nonisolated static func thumbnail(
        at url: URL,
        maxPixelSize: Int = maximumPixelSize
    ) async -> Thumbnail? {
        guard url.isFileURL, maxPixelSize > 0, !Task.isCancelled else { return nil }
        let pixelLimit = min(maxPixelSize, maximumPixelSize)
        let work = Task.detached(priority: .utility) {
            autoreleasepool {
                makeThumbnail(at: url, maxPixelSize: pixelLimit)
            }
        }
        return await withTaskCancellationHandler {
            let thumbnail = await work.value
            return Task.isCancelled ? nil : thumbnail
        } onCancel: {
            work.cancel()
        }
    }

    nonisolated private static func makeThumbnail(at url: URL, maxPixelSize: Int) -> Thumbnail? {
        // macOS supplies its default still through a symbolic link.
        let sourceURL = url.resolvingSymlinksInPath()
        guard !Task.isCancelled,
              (try? sourceURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let source = CGImageSourceCreateWithURL(sourceURL as CFURL, [
                kCGImageSourceShouldCache: false,
              ] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let sourceWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let sourceHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              sourceWidth.isFinite, sourceHeight.isFinite, sourceWidth > 0, sourceHeight > 0,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary),
              !Task.isCancelled else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let swapsAxes = (5...8).contains(orientation)
        return Thumbnail(
            image: thumbnail,
            sourceSize: CGSize(
                width: swapsAxes ? sourceHeight : sourceWidth,
                height: swapsAxes ? sourceWidth : sourceHeight
            )
        )
    }
}

/// One bounded, shared decode per app process. Canceling a scene's request cannot cancel
/// the load another scene is awaiting. A missing reference still also resolves only once.
@MainActor
final class LauncherPreviewWallpaperProvider {
    typealias Load = @MainActor () async -> LauncherPreviewWallpaperLoader.Thumbnail?
    static let shared = LauncherPreviewWallpaperProvider()

    private let load: Load
    private var task: Task<LauncherPreviewWallpaperLoader.Thumbnail?, Never>?
    private(set) var cachedThumbnail: LauncherPreviewWallpaperLoader.Thumbnail?

    init(load: @escaping Load = {
        await LauncherPreviewWallpaperLoader.thumbnail(at: LauncherPreviewWallpaperLoader.previewURL)
    }) {
        self.load = load
    }

    func preload() {
        guard task == nil else { return }
        let load = load
        task = Task { @MainActor [weak self] in
            let thumbnail = await load()
            self?.cachedThumbnail = thumbnail
            return thumbnail
        }
    }

    func thumbnail() async -> LauncherPreviewWallpaperLoader.Thumbnail? {
        guard !Task.isCancelled else { return nil }
        preload()
        guard let task else { return nil }
        let thumbnail = await task.value
        return Task.isCancelled ? nil : thumbnail
    }

    deinit { task?.cancel() }
}
