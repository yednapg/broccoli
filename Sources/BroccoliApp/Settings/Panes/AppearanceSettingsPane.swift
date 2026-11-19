import SwiftUI

struct AppearanceSettingsPane: View {
    @ObservedObject var preferences: AppPreferences
    let previewRenderer: LauncherPreviewRenderer

    var body: some View {
        appearance
    }

    private var appearance: some View {
        Group {
            LauncherInteractivePreview(
                preferences: preferences.appearance,
                renderer: previewRenderer
            )
            .id("Launcher Preview")
            .accessibilityLabel("Launcher Preview")
            .accessibilityHint("Type to try sample results. Actions cannot run from this preview.")

            NativeSettingsCard {
                LauncherDesignChooserRow(selection: appearanceBinding(\.design))
                    .id("Launcher Design")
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
                } else {
                    NativeSettingsRow(
                        title: "Custom Glass Color",
                        subtitle: "Choose Liquid Glass above to customize its color. Your saved color is kept."
                    ) {
                        SettingsStatusAccessory(title: "Liquid Glass Only")
                    }
                }
                NativeSettingsRow(
                    title: "Visible Results",
                    subtitle: preferences.appearance.design == .liquidGlass
                        ? "Show 3–7 rows before the list scrolls"
                        : "Show 3–10 rows before the list scrolls"
                ) {
                    Stepper(
                        value: visibleResultCountBinding,
                        in: visibleResultRange
                    ) { Text("\(visibleResultCountBinding.wrappedValue)").monospacedDigit() }
                        .frame(width: 82)
                        .accessibilityLabel("Visible Results")
                        .accessibilityValue("\(visibleResultCountBinding.wrappedValue)")
                }
                NativeSettingsRow(title: "Display") {
                    Picker("Display", selection: appearanceBinding(\.screen)) {
                        ForEach(LauncherScreenPreference.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                }
            }
            NativeSettingsCard("Main Search Results") {
                resultToggle("Apps", isOn: $preferences.applicationsEnabled)
                resultToggle("System Settings", isOn: $preferences.settingsEnabled)
                resultToggle("Files and Folders", isOn: appearanceBinding(\.includesFilesInMainSearch))
                resultToggle("Clipboard Items", isOn: appearanceBinding(\.includesClipboardInMainSearch))
            }
            NativeSettingsCard("Result Details") {
                NativeSettingsRow(title: "Show Subtitles For") {
                    let summary = LauncherSubtitleKind.selectionSummary(for: preferences.appearance.subtitleKinds)
                    Menu(summary) {
                        ForEach(LauncherSubtitleKind.allCases) { kind in
                            Toggle(kind.menuTitle, isOn: subtitleBinding(kind))
                        }
                    }
                    .menuOrder(.fixed)
                    .accessibilityLabel("Show Subtitles For")
                    .accessibilityValue(summary)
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

        }
    }

    private func resultToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        NativeSettingsRow(title: title) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .settingsToggleAccessibility(title, isOn: isOn.wrappedValue)
        }
    }

    private func subtitleBinding(_ kind: LauncherSubtitleKind) -> Binding<Bool> {
        Binding {
            preferences.appearance.subtitleKinds.contains(kind)
        } set: { showsSubtitle in
            updateAppearance { appearance in
                if showsSubtitle {
                    appearance.subtitleKinds.insert(kind)
                } else {
                    appearance.subtitleKinds.remove(kind)
                }
            }
        }
    }

    @ViewBuilder
    private var glassColourControls: some View {
        NativeSettingsRow(title: "Custom Glass Color", subtitle: "Color fades from the top into the glass below. Off restores the original appearance.") {
            Toggle("Custom Glass Color", isOn: appearanceBinding(\.glassColour.enabled))
                .labelsHidden()
                .settingsToggleAccessibility("Custom Glass Color", isOn: preferences.appearance.glassColour.enabled)
        }
        if preferences.appearance.glassColour.enabled {
            NativeSettingsRow(title: "Glass Color", subtitle: "Accessibility settings take priority over custom color.") {
                ColorPicker("Glass Color", selection: glassColourBinding, supportsOpacity: false)
                    .labelsHidden()
            }
            NativeSettingsRow(title: "Tint Strength", subtitle: "Controls the color at the top; the glass below stays translucent.") {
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

    private var visibleResultRange: ClosedRange<Int> {
        3...LauncherThemeDescriptor.visibleResultCount(for: preferences.appearance.design, preference: 10)
    }

    private var visibleResultCountBinding: Binding<Int> {
        Binding(
            get: { LauncherThemeDescriptor.visibleResultCount(
                for: preferences.appearance.design,
                preference: preferences.appearance.visibleResultCount
            ) },
            set: { value in updateAppearance { $0.visibleResultCount = value } }
        )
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
