@preconcurrency import AppKit
import SwiftUI

struct PermissionsSettingsPane: View {
    let destination: SettingsDestination
    let onExportDiagnostics: () -> Void
    let onNavigate: (SettingsDestination) -> Void

    @State private var automationPermission: AutomationPermissionState = .checking
    @State private var accessibilityTrusted = AccessibilityPermissionChecker.isTrusted
    @State private var permissionRefresh = 0

    @ViewBuilder
    var body: some View {
        Group {
            if destination == .automation {
                automationDestination
            } else {
                privacy
            }
        }
        .task(id: permissionRefresh) {
            automationPermission = .checking
            let state = await AutomationPermissionChecker.current()
            guard !Task.isCancelled else { return }
            automationPermission = state
            accessibilityTrusted = AccessibilityPermissionChecker.isTrusted
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = AccessibilityPermissionChecker.isTrusted
            permissionRefresh += 1
        }
    }

    private var privacy: some View {
        Group {
            NativeSettingsCard() {
                Button { onNavigate(.automation) } label: {
                    NativeSettingsRow(symbol: "gearshape.2", title: "Automation", subtitle: "Required for app search, opening app results, appearance, and confirmed power actions") {
                        HStack(spacing: 6) {
                            SettingsStatusAccessory(
                                title: automationPermission.shortTitle,
                                color: automationPermission.statusColor,
                                showsIndicator: true
                            )
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
                Button { onNavigate(.section(.windows)) } label: {
                    NativeSettingsRow(
                        symbol: "accessibility",
                        title: "Window Control",
                        subtitle: "Review access in \(WindowManagementPermissionPresentation.settingsName)"
                    ) {
                        HStack(spacing: 8) {
                            SettingsStatusAccessory(
                                title: accessibilityTrusted ? "Active" : "Access Not Active",
                                color: accessibilityTrusted ? .green : .secondary,
                                showsIndicator: true
                            )
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                SettingsNavigationRow(
                    title: "Files & Folders",
                    subtitle: "Access and the system index are checked when a file search starts"
                ) { onNavigate(.section(.files)) }

            }
            NativeSettingsCard("App Search") {
                SettingsNavigationRow(title: "App Search Access", subtitle: "Enable sources in Search. Contacts, Calendar, and Reminders use separate system permissions; Mail and Notes use Automation.") {
                    onNavigate(.section(.search))
                }
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    NativeSettingsRow(title: "Open Privacy & Security", subtitle: "Review Broccoli’s app search permissions") {
                        Image(systemName: "arrow.up.right")
                    }
                }.buttonStyle(.plain)
            }
            NativeSettingsCard("Diagnostics") {
                Button(action: onExportDiagnostics) {
                    NativeSettingsRow(
                        symbol: "square.and.arrow.up",
                        title: "Export Diagnostics",
                        subtitle: "JSON without queries, titles, paths, or clipboard data"
                    ) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var automationDestination: some View {
        AutomationSettingsContent(
            state: automationPermission,
            onRefresh: refreshAutomationPermission,
            onOpenSettings: openAutomationSettings
        )
    }

    private func refreshAutomationPermission() {
        permissionRefresh += 1
    }

    private func openAutomationSettings() {
        if let route = URL(
            string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation"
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

struct AutomationSettingsContent: View {
    let state: AutomationPermissionState
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        NativeSettingsCard("System Events") {
            AutomationStatusRow(state: state, onRefresh: onRefresh)
            NativeSettingsRow(
                title: "Automation Settings",
                subtitle: "Manage Broccoli’s access to System Events"
            ) {
                Button("Open Settings…", action: onOpenSettings)
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Open Automation Settings")
            }
        }
    }
}

