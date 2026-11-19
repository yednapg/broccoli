import BroccoliCore
import SwiftUI

struct SearchSettingsPane: View {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        search
    }

    private var search: some View {
        Group {
            NativeSettingsCard("Result Sources") {
                NativeSettingsRow(symbol: "app", title: "Applications", subtitle: "Find applications installed on this Mac") {
                    Toggle("", isOn: $preferences.applicationsEnabled)
                        .labelsHidden()
                        .settingsToggleAccessibility("Include Applications", isOn: preferences.applicationsEnabled)
                }
                NativeSettingsRow(symbol: "gearshape", title: "System Settings", subtitle: "Settings panes and common destinations") {
                    Toggle("", isOn: $preferences.settingsEnabled)
                        .labelsHidden()
                        .settingsToggleAccessibility("Include System Settings", isOn: preferences.settingsEnabled)
                }
                NativeSettingsRow(symbol: "bolt", title: "System Actions", subtitle: "Commands for your Mac, such as volume and appearance") {
                    Toggle("", isOn: $preferences.actionsEnabled)
                        .labelsHidden()
                        .settingsToggleAccessibility("Include System Actions", isOn: preferences.actionsEnabled)
                }
            }
            AppSearchSettingsSection(preferences: preferences)
            NativeSettingsCard("Suggestions") {
                NativeSettingsRow(title: "Recent Selections", subtitle: "Show recent items when the search field is empty") {
                    Toggle("", isOn: $preferences.recentItemsEnabled)
                        .labelsHidden()
                        .settingsToggleAccessibility("Show Recent Selections", isOn: preferences.recentItemsEnabled)
                }
                NativeSettingsRow(title: "Adaptive Ranking", subtitle: "Improve result ordering based on your selections") {
                    Toggle("", isOn: $preferences.adaptiveRankingEnabled)
                        .labelsHidden()
                        .settingsToggleAccessibility("Use Adaptive Ranking", isOn: preferences.adaptiveRankingEnabled)
                }
                NativeSettingsRow(title: "Web Search", subtitle: "When nothing on this Mac matches, or a calculation cannot be solved. A number you are still typing waits.") {
                    Picker("Web Search", selection: $preferences.webSearchEngine) {
                        ForEach(WebSearchEngine.allCases) { engine in
                            Text(engine.title).tag(engine)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                    .accessibilityLabel("Web Search")
                }
            }
        }
    }


}

