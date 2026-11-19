@preconcurrency import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsPane: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.settingsSearchTarget) private var searchTarget
    let destination: SettingsDestination
    @ObservedObject var preferences: AppPreferences
    let initialShortcutError: String?
    @ObservedObject var runtimeStatus: SettingsRuntimeStatus = .init()
    let onShortcutChanged: (HotKeyConfiguration) -> String?
    let onNavigate: (SettingsDestination) -> Void

    @State private var shortcutStatus = ""
    @State private var commandSpaceOwner: String?
    @State private var spotlightShortcutError: String?
    @State private var emphasizesGlobalShortcut = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginMessage = ""
    @State private var launchAtLoginMessageStyle: LaunchAtLoginMessageStyle = .none
    @State private var launchAtLoginAvailable = SMAppService.mainApp.status != .notFound
    @State private var launchAtLoginRequiresApproval = false

    @ViewBuilder
    var body: some View {
        Group {
            if destination == .shortcutTroubleshooting {
                shortcutTroubleshooting
            } else {
                general
            }
        }
        .onAppear {
            if shortcutStatus.isEmpty {
                shortcutStatus = runtimeStatus.shortcutRegistrationError ?? GeneralShortcutPresentation.registeredStatus
            }
            refreshLaunchAtLoginStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLaunchAtLoginStatus()
            shortcutStatus = runtimeStatus.shortcutRegistrationError ?? GeneralShortcutPresentation.registeredStatus
            if runtimeStatus.showsSpotlightShortcutSetup {
                refreshSpotlightShortcut()
            }
        }
        .onChange(of: runtimeStatus.shortcutRegistrationError) { _, error in
            shortcutStatus = error ?? GeneralShortcutPresentation.registeredStatus
        }
    }

    private var general: some View {
        Group {
            generalShortcutCard
            generalStartupCard
            generalLaunchAtLoginBanner
        }
    }

    private var generalShortcutCard: some View {
        Group {
            NativeSettingsCard {
                NativeSettingsRow(
                    symbol: "command",
                    title: "Global Shortcut",
                    subtitle: GeneralShortcutPresentation.rowSubtitle(status: shortcutStatus)
                ) {
                    ShortcutRecorderRepresentable(
                        configuration: preferences.hotKey,
                        onChange: applyShortcutChange
                    )
                    .frame(width: 132, height: 30)
                    .accessibilityLabel("Global Shortcut")
                    .accessibilityValue(preferences.hotKey.displayName)
                }
                .background(Color.accentColor.opacity(emphasizesGlobalShortcut && !reduceMotion ? 0.16 : 0))
                if runtimeStatus.showsSpotlightShortcutSetup {
                    spotlightShortcutSetup
                } else {
                    Button {
                        runtimeStatus.showsSpotlightShortcutSetup = true
                    } label: {
                        Text(GeneralShortcutPresentation.spotlightSetupTitle + "…")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
                    .padding(.vertical, SettingsShellLayout.rowVerticalPadding)
                    .background {
                        if searchTarget == GeneralShortcutPresentation.spotlightSetupTitle {
                            Color.accentColor.opacity(0.12)
                        }
                    }
                    .id(GeneralShortcutPresentation.spotlightSetupTitle)
                }
            }
            if !runtimeStatus.showsSpotlightShortcutSetup,
               GeneralShortcutPresentation.showsTroubleshooting(status: shortcutStatus) {
                SettingsInfoBanner(
                    symbol: "exclamationmark.triangle.fill",
                    message: GeneralShortcutPresentation.troubleshootingMessage,
                    color: .red,
                    actionTitle: GeneralShortcutPresentation.troubleshootingActionTitle,
                    action: { onNavigate(.shortcutTroubleshooting) }
                )
            }
        }
    }

    private var spotlightShortcutSetup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Use ⌘Space for Broccoli")
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let spotlightShortcutError {
                Label(spotlightShortcutError, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(GeneralShortcutPresentation.spotlightInstructions(owner: commandSpaceOwner))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Not Now") { runtimeStatus.showsSpotlightShortcutSetup = false }
                Spacer()
                if commandSpaceOwner != nil {
                    Button("Check Again", action: refreshSpotlightShortcut)
                    Button("Open Keyboard Shortcuts…", action: openKeyboardShortcuts)
                } else {
                    Button("Use ⌘Space", action: useCommandSpace)
                        .accessibilityLabel("Use Command-Space for Broccoli")
                }
            }
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
        .padding(.vertical, SettingsShellLayout.rowVerticalPadding)
        .id(GeneralShortcutPresentation.spotlightSetupTitle)
        .onAppear {
            preferences.markSpotlightShortcutSetupPresented()
            spotlightShortcutError = nil
            refreshSpotlightShortcut()
        }
        .task {
            guard !reduceMotion else { return }
            withAnimation(.easeIn(duration: 0.12)) { emphasizesGlobalShortcut = true }
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            withAnimation(.easeOut(duration: 0.35)) { emphasizesGlobalShortcut = false }
        }
        .onDisappear { emphasizesGlobalShortcut = false }
    }

    private func refreshSpotlightShortcut() {
        let owner = MacOSReservedShortcuts.current.owner(of: .commandSpace)
        if owner != commandSpaceOwner {
            spotlightShortcutError = nil
            commandSpaceOwner = owner
        }
    }

    private func useCommandSpace() {
        spotlightShortcutError = nil
        refreshSpotlightShortcut()
        guard commandSpaceOwner == nil else { return }
        if applyShortcutChange(.commandSpace, onFailure: { spotlightShortcutError = $0 }) {
            runtimeStatus.showsSpotlightShortcutSetup = false
        }
    }

    private var generalStartupCard: some View {
        NativeSettingsCard {
            NativeSettingsRow(
                symbol: "power",
                title: "Launch at Login",
                subtitle: launchAtLoginAvailable
                    ? "Start Broccoli automatically when you sign in"
                    : "Unavailable in this development build"
            ) {
                Toggle("", isOn: Binding(
                    get: { launchAtLogin },
                    set: updateLaunchAtLogin
                ))
                .labelsHidden()
                .disabled(!launchAtLoginAvailable)
                .settingsToggleAccessibility("Launch Broccoli at Login", isOn: launchAtLogin)
                .accessibilityHint(
                    launchAtLoginAvailable
                        ? "Starts Broccoli after you sign in."
                        : "Unavailable in this build."
                )
            }
        }
    }

    @ViewBuilder private var generalLaunchAtLoginBanner: some View {
        if shouldShowLaunchAtLoginBanner {
            if launchAtLoginRequiresApproval {
                SettingsInfoBanner(
                    symbol: launchAtLoginMessageStyle.symbol,
                    message: launchAtLoginMessage,
                    color: launchAtLoginMessageStyle.color,
                    actionTitle: "Open Login Items…",
                    action: openLoginItemsSettings
                )
            } else {
                SettingsInfoBanner(
                    symbol: launchAtLoginMessageStyle.symbol,
                    message: launchAtLoginMessage,
                    color: launchAtLoginMessageStyle.color
                )
            }
        }
    }

    private var shouldShowLaunchAtLoginBanner: Bool {
        !launchAtLoginMessage.isEmpty
            && (launchAtLoginAvailable || launchAtLoginMessageStyle == .error)
    }

    private func applyShortcutChange(_ value: HotKeyConfiguration) -> Bool {
        applyShortcutChange(value) { shortcutStatus = $0 }
    }

    private func applyShortcutChange(_ value: HotKeyConfiguration, onFailure: (String) -> Void) -> Bool {
        if let error = onShortcutChanged(value) {
            onFailure(error)
            return false
        }
        preferences.hotKey = value
        shortcutStatus = GeneralShortcutPresentation.registeredStatus
        return true
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refreshLaunchAtLoginStatus()
        } catch {
            refreshLaunchAtLoginStatus()
            launchAtLoginMessage = "Couldn’t change Launch at Login: \(error.localizedDescription)"
            launchAtLoginMessageStyle = .error
        }
    }

    private var shortcutTroubleshooting: some View {
        Group {
            SettingsDestinationIntro("Resolve a conflicting or unavailable global shortcut.")
            NativeSettingsCard("Current Shortcut") {
                NativeSettingsRow(symbol: "keyboard", title: preferences.hotKey.displayName, subtitle: shortcutStatus) {
                    Button("Retry") {
                        if let error = onShortcutChanged(preferences.hotKey) {
                            shortcutStatus = error
                        } else {
                            shortcutStatus = GeneralShortcutPresentation.registeredStatus
                        }
                    }
                }
            }
            NativeSettingsCard("System Search Conflict") {
                Button(action: openKeyboardShortcuts) {
                    NativeSettingsRow(
                        symbol: "1.circle",
                        title: "Open Keyboard Shortcuts",
                        subtitle: "Review the Spotlight shortcuts that may conflict with Broccoli."
                    ) {
                        Image(systemName: "arrow.up.forward.square")
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                NativeSettingsRow(
                    symbol: "2.circle",
                    title: "Change the Spotlight Shortcut",
                    subtitle: "Set Show Spotlight search to ⌥Space or another available shortcut to free ⌘Space for Broccoli."
                )
                NativeSettingsRow(
                    symbol: "3.circle",
                    title: "Return Here and Retry",
                    subtitle: "The launcher needs no permission; only window actions use \(WindowManagementPermissionPresentation.settingsName)."
                )
            }
            SettingsFootnote(
                symbol: "hand.raised",
                text: "Make Spotlight shortcut changes in System Settings."
            )
        }
    }

    private func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        launchAtLoginAvailable = status != .notFound
        launchAtLoginRequiresApproval = status == .requiresApproval
        switch status {
        case .enabled, .notRegistered:
            launchAtLoginMessage = ""
            launchAtLoginMessageStyle = .none
        case .requiresApproval:
            launchAtLoginMessage = "Approval is required in System Settings → General → Login Items."
            launchAtLoginMessageStyle = .information
        case .notFound:
            launchAtLoginMessage = "Launch at Login is unavailable in this build."
            launchAtLoginMessageStyle = .information
        @unknown default:
            launchAtLoginAvailable = false
            launchAtLoginMessage = "macOS returned an unknown Launch at Login status."
            launchAtLoginMessageStyle = .error
        }
    }

    private func openKeyboardShortcuts() {
        if let route = URL(
            string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts"
        ), NSWorkspace.shared.open(route) {
            return
        }
        openSystemSettingsHome()
    }

    private func openLoginItemsSettings() {
        if let route = URL(
            string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        ), NSWorkspace.shared.open(route) {
            return
        }
        openSystemSettingsHome()
    }

    private func openSystemSettingsHome() {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/System Settings.app"),
            configuration: .init()
        )
    }


}

enum GeneralShortcutPresentation {
    static let registeredStatus = "Shortcut registered"
    static let spotlightSetupTitle = "Spotlight Shortcut Setup"
    static let troubleshootingMessage = "Resolve a system search conflict or recover this shortcut."
    static let troubleshootingActionTitle = "Troubleshoot…"

    static func rowSubtitle(status: String) -> String {
        if status.isEmpty {
            return "Checking the current shortcut"
        }
        return status
    }

    static func showsTroubleshooting(status: String) -> Bool {
        !status.isEmpty && status != registeredStatus
    }

    static func spotlightInstructions(owner: String?) -> String {
        switch owner {
        case .some("System Search"):
            "In Keyboard Shortcuts → Spotlight, change Show Spotlight search to ⌥Space. If ⌥Space is in use, choose another shortcut. Then return here."
        case .some(let owner):
            "macOS uses ⌘Space for \(owner). Choose a different shortcut for it in Keyboard Shortcuts, then return here."
        case nil:
            "⌘Space is available. You can keep Spotlight on another shortcut."
        }
    }
}
