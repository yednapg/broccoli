import SwiftUI

struct ActionsSettingsPane: View {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        actions
    }

    private var actions: some View {
        Group {
            if !preferences.actionsEnabled {
                SettingsInfoBanner(
                    symbol: "info.circle",
                    message: "System Actions are off in Search. Turn them on there to use the commands below. Your choices are saved."
                )
            }
            ActionGroupCard(title: "Appearance & Audio", definitions: actionDefinitions(prefixes: ["appearance.", "audio."]), preferences: preferences)
                .disabled(!preferences.actionsEnabled)
            ActionGroupCard(title: "System", definitions: actionDefinitions(prefixes: ["screensaver.", "catalog."]), preferences: preferences)
                .disabled(!preferences.actionsEnabled)
            NativeSettingsCard("Recovery") {
                ForEach(recoveryActionDefinitions, id: \.id) { definition in
                    NativeSettingsRow(
                        symbol: SettingsActionIconSource.symbolName(for: definition),
                        title: definition.id == "broccoli.preferences"
                            ? "Open \(AppIdentity.displayName) Settings"
                            : definition.title,
                        subtitle: definition.id == "broccoli.preferences"
                            ? "Open this Settings window from launcher search"
                            : "Quit the background launcher"
                    ) {}
                }
            }
            SettingsFootnote(
                symbol: "info.circle",
                text: "Recovery commands stay available even when System Actions are off."
            )
            ActionGroupCard(title: "Power", definitions: actionDefinitions(prefixes: ["power."]), preferences: preferences)
                .disabled(!preferences.actionsEnabled)
        }
    }

    private var recoveryActionDefinitions: [ActionDefinition] {
        ActionRegistry.definitions.filter { ActionRegistry.recoveryActionIDs.contains($0.id) }
    }

    private func actionDefinitions(prefixes: [String]) -> [ActionDefinition] {
        ActionRegistry.configurableDefinitions.filter { definition in
            prefixes.contains { definition.id.hasPrefix($0) }
        }
    }


}
