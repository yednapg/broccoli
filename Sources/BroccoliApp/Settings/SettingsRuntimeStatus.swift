import Combine

/// Current registration outcomes shared by the app lifecycle and Settings panes.
@MainActor
final class SettingsRuntimeStatus: ObservableObject {
    @Published var showsSpotlightShortcutSetup = false
    @Published var shortcutRegistrationError: String?
    @Published var windowShortcutRegistrationError: String?
    @Published var windowShortcutPauseReason: String?
}
