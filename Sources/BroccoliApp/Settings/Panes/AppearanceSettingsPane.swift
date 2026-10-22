import SwiftUI

struct AppearanceSettingsPane: View {
    let destination: SettingsDestination
    @ObservedObject var preferences: AppPreferences
    let previewRenderer: LauncherPreviewRenderer
    let onNavigate: (SettingsDestination) -> Void

    @ViewBuilder
    var body: some View {
        if destination == .launcherPreview {
            launcherPreviewDestination
        } else {
            appearance
        }
    }

    private var appearance: some View {
        Group {
            NativeSettingsCard("Appearance") {
                LauncherDesignChooserRow(selection: appearanceBinding(\.design))
                NativeSettingsRow(title: "Color Mode") {
                    Picker("Color Mode", selection: appearanceBinding(\.mode)) {
                        ForEach(LauncherAppearanceMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 230)
                }
                NativeSettingsRow(
                    title: "Visible Results",
                    subtitle: "Rows shown before the list scrolls"
                ) {
                    Stepper(
                        value: appearanceBinding(\.visibleResultCount),
                        in: 3...10
                    ) { Text("\(preferences.appearance.visibleResultCount)").monospacedDigit() }
                        .frame(width: 82)
                        .accessibilityLabel("Visible Results")
                        .accessibilityValue("\(preferences.appearance.visibleResultCount)")
                }
                NativeSettingsRow(title: "Display") {
                    Picker("Display", selection: appearanceBinding(\.screen)) {
                        ForEach(LauncherScreenPreference.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                }
            }
            NativeSettingsCard("Result Details") {
                NativeSettingsRow(title: "Show Subtitles") {
                    Toggle("", isOn: appearanceBinding(\.showsSubtitles))
                        .labelsHidden()
                        .settingsToggleAccessibility(
                            "Show Result Subtitles",
                            isOn: preferences.appearance.showsSubtitles
                        )
                }
                NativeSettingsRow(title: "Show Keyboard Shortcuts") {
                    Toggle("", isOn: appearanceBinding(\.showsShortcuts))
                        .labelsHidden()
                        .settingsToggleAccessibility(
                            "Show Result Keyboard Shortcuts",
                            isOn: preferences.appearance.showsShortcuts
                        )
                }
            }
            NativeSettingsCard {
                SettingsNavigationRow(
                    symbol: "rectangle.on.rectangle",
                    title: "Preview Launcher",
                    subtitle: "Try the production launcher with safe fixture results"
                ) {
                    onNavigate(.launcherPreview)
                }
            }
        }
    }

    private var launcherPreviewDestination: some View {
        Group {
            SettingsDestinationIntro(
                "Try the production launcher surface with safe, deterministic fixture results."
            )
            NativeSettingsCard("Interactive Fixture") {
                VStack(alignment: .leading, spacing: 10) {
                    LauncherInteractivePreview(
                        preferences: preferences.appearance,
                        renderer: previewRenderer
                    )
                    Text("Uses production launcher components. Click to edit and use ↑ and ↓ to move selection; Return is disabled. Desktop backgrounds can change how glass looks.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 12)
            }
            NativeSettingsCard("Preview Settings") {
                NativeSettingsRow(symbol: "paintbrush", title: "Launcher Design") {
                    SettingsStatusAccessory(title: preferences.appearance.design.title)
                }
                NativeSettingsRow(symbol: "circle.lefthalf.filled", title: "Color Mode") {
                    SettingsStatusAccessory(title: preferences.appearance.mode.title)
                }
                NativeSettingsRow(symbol: "shield", title: "Safe Preview", subtitle: "Cannot execute actions or update learned usage") {
                    SettingsStatusAccessory(title: "Read Only", color: .green, showsIndicator: true)
                }
            }
        }
    }

    private func updateAppearance(_ mutate: (inout LauncherAppearancePreferences) -> Void) {
        var value = preferences.appearance
        mutate(&value)
        value.sanitize()
        preferences.appearance = value
    }

    private func appearanceBinding<Value>(_ keyPath: WritableKeyPath<LauncherAppearancePreferences, Value>) -> Binding<Value> {
        Binding(get: { preferences.appearance[keyPath: keyPath] }) { newValue in
            updateAppearance { $0[keyPath: keyPath] = newValue }
        }
    }


}
