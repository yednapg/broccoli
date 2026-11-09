import SwiftUI

enum LauncherDesignChooserLayout {
    static let designs: [LauncherDesign] = [.liquidGlass, .minimal]
    static let accessibilityLabel = "Launcher Design"
}

/// The live preview above this row demonstrates each design; the native picker selects it.
struct LauncherDesignChooserRow: View {
    @Binding var selection: LauncherDesign

    var body: some View {
        NativeSettingsRow(title: LauncherDesignChooserLayout.accessibilityLabel) {
            Picker(LauncherDesignChooserLayout.accessibilityLabel, selection: $selection) {
                ForEach(LauncherDesignChooserLayout.designs) { design in
                    Text(design.title).tag(design)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 230)
            .accessibilityLabel(LauncherDesignChooserLayout.accessibilityLabel)
        }
    }
}
