import SwiftUI

/// Routes native Settings destinations to focused feature panes.
///
/// Each pane owns only the transient state and preference observation it needs. Keeping this
/// router state-free prevents a change in one feature from invalidating every Settings page.
struct SettingsDetailView: View {
    let destination: SettingsDestination
    var revealTarget: String? = nil
    let context: BroccoliSettingsContext
    let onNavigate: (SettingsDestination) -> Void

    var body: some View {
        NativeSettingsPane(
            title: destination.title,
            revealTarget: revealTarget
        ) {
            pageContent
        }
        .id(destination)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch destination.section {
        case .general:
            GeneralSettingsPane(
                destination: destination,
                preferences: context.preferences,
                initialShortcutError: context.initialShortcutError,
                runtimeStatus: context.runtimeStatus,
                onShortcutChanged: context.onShortcutChanged,
                onNavigate: onNavigate
            )
        case .appearance:
            AppearanceSettingsPane(
                preferences: context.preferences,
                previewRenderer: context.previewRenderer
            )
        case .search:
            SearchSettingsPane(preferences: context.preferences)
        case .files:
            FilesSettingsPane(
                destination: destination,
                preferences: context.preferences,
                onNavigate: onNavigate
            )
        case .calculator:
            CalculatorSettingsPane(preferences: context.preferences, currencyRates: context.currencyRates)
        case .clipboard:
            ClipboardSettingsPane(
                destination: destination,
                preferences: context.preferences,
                onClearClipboard: context.onClearClipboard,
                onNavigate: onNavigate,
                clipboardAccess: context.clipboardAccess,
                onRetryClipboard: context.onRetryClipboard
            )
        case .windows:
            WindowManagementSettingsPane(
                preferences: context.preferences,
                initialWindowShortcutError: context.initialWindowShortcutError,
                runtimeStatus: context.runtimeStatus,
                onWindowShortcutChanged: context.onWindowShortcutChanged,
                onWindowShortcutsEnabledChanged: context.onWindowShortcutsEnabledChanged,
                onResetWindowShortcutsToDefaults: context.onResetWindowShortcutsToDefaults,
                onCaptureWorkspace: context.onCaptureWorkspace
            )
        case .actions:
            ActionsSettingsPane(preferences: context.preferences)
        case .privacy:
            PermissionsSettingsPane(
                destination: destination,
                onExportDiagnostics: context.onExportDiagnostics,
                onNavigate: onNavigate
            )
        case .about:
            AboutSettingsPane(
                onExportDiagnostics: context.onExportDiagnostics
            )
        }
    }
}
