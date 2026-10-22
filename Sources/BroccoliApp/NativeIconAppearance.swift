@preconcurrency import AppKit
import CryptoKit
import ObjectiveC

/// Icon & widget style is independent of Aqua/Dark Aqua. Ask the native icon service
/// for a representative rendition instead of interpreting private preference keys.
/// Only a digest crosses queues. A fixed-size generation identifies cached artwork;
/// no artwork is mutated.
@MainActor
final class NativeIconAppearance {
    typealias Sample = @Sendable (LauncherPreviewResolvedAppearance) -> String?
    nonisolated static let emptyIdentity = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    static let didChangeNotification = Notification.Name("dev.gauravpandey.broccoli.native-icon-appearance-changed")
    // AppKit's native icon-style event, observed in Apple's Appearance extension on macOS 27.
    // It is undocumented; registering the name is harmless on older systems, where
    // presentation and application activation remain the fallback refresh triggers.
    static let workspaceAppearanceDidChangeNotification = Notification.Name(
        "NSWorkspaceIconAppearanceConfigurationDidChangeNotification")
    static let shared: NativeIconAppearance = {
        let defaults = UserDefaults.standard
        let key = "cache.nativeIconAppearance"
        let saved = defaults.string(forKey: key) ?? ""
        let parts = saved.split(separator: "|", maxSplits: 1)
        let valid = parts.count == 2 && parts[0].count == 64
            && parts[0].allSatisfy(\.isHexDigit) && UUID(uuidString: String(parts[1])) != nil
        let monitor = NativeIconAppearance(token: valid ? saved : "unresolved", sample: sampleSystem) { token in
            defaults.set(token, forKey: key)
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
        monitor.observeWorkspaceChanges(in: NSWorkspace.shared.notificationCenter)
        enableWorkspaceAppearanceNotifications()
        return monitor
    }()

    private(set) var token: String
    private(set) var identity: UUID
    private var fingerprint: String
    private let sample: Sample
    private let didChange: (String) -> Void
    private var task: Task<Void, Never>?
    private var needsRefresh = false
    private var workspaceNotificationCenter: NotificationCenter?
    private var workspaceObserver: NSObjectProtocol?

    init(token: String, sample: @escaping Sample, didChange: @escaping (String) -> Void = { _ in }) {
        self.token = token
        identity = token.split(separator: "|", maxSplits: 1).last
            .flatMap { UUID(uuidString: String($0)) } ?? Self.emptyIdentity
        fingerprint = String(token.split(separator: "|", maxSplits: 1).first ?? "")
        self.sample = sample
        self.didChange = didChange
    }

    isolated deinit {
        if let workspaceObserver { workspaceNotificationCenter?.removeObserver(workspaceObserver) }
    }

    func observeWorkspaceChanges(in center: NotificationCenter) {
        guard workspaceNotificationCenter !== center else { return }
        if let workspaceObserver { workspaceNotificationCenter?.removeObserver(workspaceObserver) }
        workspaceNotificationCenter = center
        workspaceObserver = center.addObserver(
            forName: Self.workspaceAppearanceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private static func enableWorkspaceAppearanceNotifications() {
        // AppKit installs its native style-change bridge lazily on this getter's first
        // use. Merely observing its workspace notification does not activate the bridge.
        // Do not retain or interpret the configuration; artwork remains the source of truth.
        let workspace = NSWorkspace.shared
        let selector = NSSelectorFromString("currentIconAppearanceConfiguration")
        guard let method = class_getInstanceMethod(type(of: workspace), selector),
              method_getNumberOfArguments(method) == 2 else { return }
        let returnType = method_copyReturnType(method)
        defer { free(returnType) }
        guard String(cString: returnType) == "@" else { return }
        _ = workspace.perform(selector)?.takeUnretainedValue()
    }

    var isRefreshing: Bool { task != nil }

    /// Event-driven and coalesced. Presentation never waits for Icon Services, and idle
    /// Broccoli does no polling. A change during a sample retargets it before publishing.
    func refresh() {
        needsRefresh = true
        guard task == nil else { return }
        task = Task { [weak self] in
            guard let self else { return }
            repeat {
                needsRefresh = false
                let appearance: LauncherPreviewResolvedAppearance =
                    NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
                let operation = sample
                let next = await Task.detached(priority: .utility) { operation(appearance) }.value
                // A newer request may reflect a newer system setting. Never publish that
                // older sample into a cache generation the launcher is about to use.
                if !needsRefresh, let next, next != fingerprint {
                    fingerprint = next
                    // Returning to an earlier style gets a fresh generation too: a native
                    // request started before that transition may finish after it and must
                    // never poison the cache generation that becomes current again.
                    identity = UUID()
                    token = next + "|" + identity.uuidString
                    didChange(token)
                }
            } while needsRefresh
            task = nil
        }
    }

    nonisolated static func sampleSystem(_ appearance: LauncherPreviewResolvedAppearance) -> String? {
        let context = IconRenderContext(appearance: appearance, pointSize: 40, backingScale: 1)
        var token: String?
        context.drawingAppearance.performAsCurrentDrawingAppearance {
            // Finder has native Default, Dark, Clear and Tinted renditions, without
            // Calendar's changing date. This overload deliberately bypasses our disk cache.
            guard let icon = SystemSettingsNativeIconResolver.materializeIcon(
                at: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), pointSize: 40, backingScale: 1),
                  !icon.isProvisional,
                  let bitmap = icon.image.representations.first as? NSBitmapImageRep,
                  let bytes = bitmap.bitmapData else { return }
            let pixels = Data(bytes: bytes, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            token = SHA256.hash(data: pixels).map { String(format: "%02x", $0) }.joined()
        }
        return token
    }
}
