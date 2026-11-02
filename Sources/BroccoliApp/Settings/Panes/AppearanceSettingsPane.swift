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
                if preferences.appearance.design == .liquidGlass {
                    glassColourControls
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

    @ViewBuilder
    private var glassColourControls: some View {
        NativeSettingsRow(title: "Custom Glass Colour", subtitle: "Colour fades from the top into the glass below. Off restores the original appearance.") {
            Toggle("Custom Glass Colour", isOn: appearanceBinding(\.glassColour.enabled))
                .labelsHidden()
                .settingsToggleAccessibility("Custom Glass Colour", isOn: preferences.appearance.glassColour.enabled)
        }
        if preferences.appearance.glassColour.enabled {
            NativeSettingsRow(title: "Glass Colour", subtitle: "Accessibility settings take priority over custom colour.") {
                ColorPicker("Glass Colour", selection: glassColourBinding, supportsOpacity: false)
                    .labelsHidden()
            }
            NativeSettingsRow(title: "Tint Strength", subtitle: "Controls the colour at the top; the glass below stays translucent.") {
                HStack(spacing: 8) {
                    Slider(value: appearanceBinding(\.glassColour.strength), in: 0...1)
                        .accessibilityLabel("Tint Strength")
                        .accessibilityValue("\(Int(preferences.appearance.glassColour.strength * 100)) percent")
                    Text("\(Int(preferences.appearance.glassColour.strength * 100))%")
                        .monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
                .frame(width: 220)
            }
        }
    }

    private var glassColourBinding: Binding<Color> {
        Binding {
            let colour = preferences.appearance.glassColour
            return Color(.sRGB, red: colour.red, green: colour.green, blue: colour.blue, opacity: 1)
        } set: { value in
            guard let colour = NSColor(value).usingColorSpace(.sRGB) else { return }
            updateAppearance {
                $0.glassColour.red = colour.redComponent
                $0.glassColour.green = colour.greenComponent
                $0.glassColour.blue = colour.blueComponent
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
