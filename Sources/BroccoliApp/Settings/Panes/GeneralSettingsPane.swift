@preconcurrency import AppKit
import ServiceManagement
import SwiftUI

struct GeneralSettingsPane: View {
    let destination: SettingsDestination
    @ObservedObject var preferences: AppPreferences
    let initialShortcutError: String?
    @ObservedObject var runtimeStatus: SettingsRuntimeStatus = .init()
    let onShortcutChanged: (HotKeyConfiguration) -> String?
    let onNavigate: (SettingsDestination) -> Void

    @State private var shortcutStatus = ""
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
                        // Explicit closure avoids a Swift 6.3 IRGen crash when
                        // converting this actor-isolated method to a callback.
                        onChange: { value in applyShortcutChange(value) }
                    )
                    .frame(width: 132, height: 30)
                    .accessibilityLabel("Global Shortcut")
                    .accessibilityValue(preferences.hotKey.displayName)
                }
            }
            if GeneralShortcutPresentation.showsTroubleshooting(status: shortcutStatus) {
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
        if let error = onShortcutChanged(value) {
            shortcutStatus = error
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
                    title: "Turn Off the System Search Shortcut",
                    subtitle: "If you use Command-Space for Broccoli, turn off the matching Spotlight shortcut."
                )
                NativeSettingsRow(
                    symbol: "3.circle",
                    title: "Return Here and Retry",
                    subtitle: "The launcher needs no permission; only window actions use \(WindowManagementPermissionPresentation.settingsName)."
                )
            }
            SettingsFootnote(
                symbol: "hand.raised",
                text: "Changing this setting only opens System Settings; Broccoli never edits macOS shortcuts automatically."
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
}
