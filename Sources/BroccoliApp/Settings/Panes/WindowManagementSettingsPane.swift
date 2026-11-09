@preconcurrency import AppKit
import SwiftUI

struct WindowManagementSettingsPane: View {
    @ObservedObject var preferences: AppPreferences
    let initialWindowShortcutError: String?
    @ObservedObject var runtimeStatus: SettingsRuntimeStatus = .init()
    let onWindowShortcutChanged: (WindowShortcutTarget, HotKeyConfiguration?) -> WindowShortcutChangeResult
    let onWindowShortcutsEnabledChanged: (Bool) -> String?
    let onResetWindowShortcutsToDefaults: () -> String?
    let onCaptureWorkspace: (String) async -> String?
    var macOSTilingState: () -> Bool = { MacOSWindowTiling.tilesDraggedWindows }

    @State private var windowShortcutStatus = ""
    @State private var accessibilityTrusted = AccessibilityPermissionChecker.isTrusted
    @State private var macOSTilesDraggedWindows = MacOSWindowTiling.tilesDraggedWindows
    @State private var tilingPrompt: MacOSTilingPrompt?
    @State private var confirmsShortcutReset = false
    @State private var editingLayout: EditingLayout?
    @State private var isSavingWorkspace = false
    @State private var ignoredAppsMessage: String?
    @State private var tilingRestorationFailed = false

    private struct EditingLayout: Identifiable {
        let layout: CustomWindowLayout
        let isNew: Bool
        var id: UUID { layout.id }
    }

    /// macOS also snaps dragged windows unless its own setting is off, so turning on Snap by
    /// Dragging offers to turn that off, and turning Snap by Dragging off offers to undo it.
    private enum MacOSTilingPrompt {
        case turnOff
        case turnBackOn
    }

    var body: some View {
        windows
            .onAppear {
                if windowShortcutStatus.isEmpty {
                    windowShortcutStatus = runtimeStatus.windowShortcutRegistrationError ?? "Shortcuts ready"
                }
                accessibilityTrusted = AccessibilityPermissionChecker.isTrusted
                macOSTilesDraggedWindows = MacOSWindowTiling.tilesDraggedWindows
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                accessibilityTrusted = AccessibilityPermissionChecker.isTrusted
                macOSTilesDraggedWindows = MacOSWindowTiling.tilesDraggedWindows
                windowShortcutStatus = runtimeStatus.windowShortcutRegistrationError ?? "Shortcuts ready"
                if macOSTilesDraggedWindows { tilingRestorationFailed = false }
            }
            .onChange(of: runtimeStatus.windowShortcutRegistrationError) { _, error in
                windowShortcutStatus = error ?? "Shortcuts ready"
            }
            .alert(
                tilingPrompt == .turnBackOn ? "Turn macOS Window Tiling Back On?" : "Turn Off macOS Window Tiling?",
                isPresented: Binding(get: { tilingPrompt != nil }, set: { if !$0 { tilingPrompt = nil } }),
                presenting: tilingPrompt
            ) { prompt in
                switch prompt {
                case .turnOff:
                    Button("Turn Off macOS Tiling") { turnOffMacOSTiling() }
                    Button("Keep macOS Tiling", role: .cancel) { setDragToSnap(false) }
                case .turnBackOn:
                    Button("Turn On") { restoreMacOSTiling(turnOn: true) }
                    Button("Leave Off", role: .cancel) { restoreMacOSTiling(turnOn: false) }
                }
            } message: { prompt in
                switch prompt {
                case .turnOff:
                    Text("macOS also snaps windows you drag to a screen edge or the menu bar, so a window could snap twice. Broccoli can turn that off in Desktop & Dock settings, where you can turn it back on at any time.")
                case .turnBackOn:
                    Text("Broccoli turned off macOS's tiling of dragged windows when you turned on Snap by Dragging.")
                }
            }
            .alert("Reset Shortcuts to Defaults?", isPresented: $confirmsShortcutReset) {
                Button("Reset Shortcuts") {
                    windowShortcutStatus = onResetWindowShortcutsToDefaults() ?? "Shortcuts ready"
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This restores Broccoli’s default window shortcuts and removes shortcuts assigned to custom layouts and workspaces. Your layouts, workspaces, and other window settings are kept.")
            }
            .sheet(item: $editingLayout) { editing in
                CustomWindowLayoutEditor(
                    layout: editing.layout,
                    isNew: editing.isNew,
                    onSave: { saveLayout($0) },
                    onCancel: { editingLayout = nil }
                )
            }
            .sheet(isPresented: $isSavingWorkspace) {
                WindowWorkspaceSaveSheet(onSave: onCaptureWorkspace) {
                    isSavingWorkspace = false
                }
            }
    }

    private var windows: some View {
        Group {
            NativeSettingsCard("Permission") {
                NativeSettingsRow(
                    symbol: "accessibility",
                    title: "Window Control",
                    subtitle: accessibilityTrusted
                        ? "Broccoli can move and resize the focused window"
                        : "macOS is not granting window control to this build"
                ) {
                    Group {
                        if accessibilityTrusted {
                            SettingsStatusAccessory(
                                title: "Active",
                                color: .green,
                                showsIndicator: true
                            )
                        } else {
                            Button("Review Settings…") {
                                AccessibilityPermissionChecker.request()
                                AccessibilityPermissionChecker.openSettings()
                            }
                        }
                    }
                }
            }
            SettingsFootnote(
                symbol: "gearshape",
                text: "macOS manages this permission in \(WindowManagementPermissionPresentation.settingsName)."
            )

            NativeSettingsCard("Global Shortcuts") {
                NativeSettingsRow(
                    symbol: "command",
                    title: "Enable Window Shortcuts",
                    subtitle: "Use window shortcuts from any application"
                ) {
                    Toggle("", isOn: Binding(
                        get: { preferences.windowManagement.shortcutsEnabled },
                        set: applyWindowShortcutsEnabled
                    ))
                    .labelsHidden()
                    .settingsToggleAccessibility(
                        "Enable Window Shortcuts",
                        isOn: preferences.windowManagement.shortcutsEnabled
                    )
                }
                NativeSettingsRow(
                    symbol: windowShortcutReadiness.symbol,
                    title: "Shortcut Status",
                    subtitle: windowShortcutReadiness.subtitle
                ) {
                    SettingsStatusAccessory(
                        title: windowShortcutReadiness.title,
                        color: windowShortcutReadiness.color,
                        showsIndicator: true
                    )
                }
            }

            sizesCard
            behaviorCard
            if tilingRestorationFailed {
                SettingsInfoBanner(
                    symbol: "exclamationmark.triangle.fill",
                    message: "macOS window tiling could not be restored. Turn it on in Desktop & Dock, or retry here.",
                    color: .orange,
                    actionTitle: "Retry…",
                    action: { restoreMacOSTiling(turnOn: true) }
                )
                Button("Open Desktop & Dock…", action: MacOSWindowTiling.openDesktopAndDockSettings)
            }
            ignoredApplicationsCard
            if WindowManagementFeatures.customizationsAvailable {
                customLayoutsCard
                workspacesCard
            }

            ForEach(WindowActionGroup.allCases.filter(\.isAvailable), id: \.self) { group in
                NativeSettingsCard(group.title) {
                    ForEach(group.actions, id: \.self) { action in
                        shortcutRow(
                            for: .action(action),
                            title: action.title,
                            subtitle: nil
                        )
                    }
                }
            }

            SettingsFootnote(
                symbol: "delete.left",
                text: "To remove a shortcut, click it and press Delete."
            )
            SettingsFootnote(
                symbol: "magnifyingglass",
                text: "Every layout is also available by name in Broccoli search, even when global window shortcuts are off."
            )
            Button("Reset Shortcuts to Defaults…") { confirmsShortcutReset = true }
                .disabled(!preferences.windowManagement.hasModifiedShortcuts)
                .id("Reset Shortcuts to Defaults")
        }
    }

    // MARK: - Cards

    private var sizesCard: some View {
        NativeSettingsCard("Sizes") {
            NativeSettingsRow(
                title: "Resize Step",
                subtitle: "How far Make Larger and Make Smaller change a window"
            ) {
                Picker("Resize Step", selection: windowManagementBinding(\.resizeStep)) {
                    ForEach(WindowManagementPreferences.resizeStepOptions, id: \.self) { step in
                        Text("\(Int(step)) pt").tag(step)
                    }
                }
                .labelsHidden()
                .frame(width: 100)
            }
            NativeSettingsRow(
                title: "Almost Maximize",
                subtitle: "Share of the screen an almost maximized window fills"
            ) {
                Picker("Almost Maximize", selection: windowManagementBinding(\.almostMaximizeFraction)) {
                    ForEach(WindowManagementPreferences.almostMaximizeOptions, id: \.self) { fraction in
                        Text("\(Int((fraction * 100).rounded()))%").tag(fraction)
                    }
                }
                .labelsHidden()
                .frame(width: 100)
            }
            NativeSettingsRow(
                title: "Screen Edge Gap",
                subtitle: "Space between windows and the edges of the screen, including Maximize"
            ) {
                gapPicker("Screen Edge Gap", keyPath: \.screenEdgeGap)
            }
            NativeSettingsRow(
                title: "Gap Between Windows",
                subtitle: "Space between windows placed side by side"
            ) {
                gapPicker("Gap Between Windows", keyPath: \.windowGap)
            }
        }
    }

    private var behaviorCard: some View {
        NativeSettingsCard("Behavior") {
            NativeSettingsRow(
                title: "When Pressed Again",
                subtitle: WindowRepeatPresentation.detail(for: preferences.windowManagement.repeatBehavior)
            ) {
                Picker("When Pressed Again", selection: windowManagementBinding(\.repeatBehavior)) {
                    ForEach(WindowRepeatBehavior.allCases, id: \.self) { behavior in
                        Text(behavior.title).tag(behavior)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }
            NativeSettingsRow(
                title: "Snap by Dragging",
                subtitle: preferences.windowManagement.dragToSnapEnabled && macOSTilesDraggedWindows
                    ? "Paused while macOS tiles dragged windows. Turn this off and on again to change that"
                    : "Drag a window to a screen edge or corner to snap it into place"
            ) {
                Toggle("", isOn: Binding(
                    get: { preferences.windowManagement.dragToSnapEnabled },
                    set: changeDragToSnap
                ))
                .labelsHidden()
                .settingsToggleAccessibility(
                    "Snap by Dragging",
                    isOn: preferences.windowManagement.dragToSnapEnabled
                )
            }
        }
    }

    private var ignoredApplicationsCard: some View {
        Group {
            NativeSettingsCard("Ignored Applications") {
                ForEach(ignoredApplications) { application in
                    IgnoredApplicationRow(application: application) {
                        var value = preferences.windowManagement
                        value.ignoredBundleIdentifiers.remove(application.bundleIdentifier)
                        preferences.windowManagement = value
                    }
                }
                addRow(
                    title: "Add Application…",
                    accessibilityLabel: "Add Ignored Application",
                    action: presentIgnoredApplicationPicker
                )
            }
            .id("Ignored Applications")
            if let ignoredAppsMessage {
                Label(ignoredAppsMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            SettingsFootnote(
                symbol: "hand.raised",
                text: "While an ignored application is in front, it receives window shortcut keys itself. Snapping by dragging also leaves its windows alone."
            )
        }
    }

    private var customLayoutsCard: some View {
        NativeSettingsCard("Custom Layouts") {
            ForEach(preferences.windowManagement.customLayouts) { layout in
                shortcutRow(for: .layout(layout.id), title: layout.name, subtitle: layout.summary) {
                    Menu {
                        Button("Edit…") { editingLayout = EditingLayout(layout: layout, isNew: false) }
                        Button("Delete", role: .destructive) { deleteLayout(layout.id) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("\(layout.name) options")
                }
            }
            if preferences.windowManagement.customLayouts.count < WindowManagementPreferences.maximumCustomLayouts {
                addRow(title: "Add Layout…", accessibilityLabel: "Add Custom Layout") {
                    editingLayout = EditingLayout(
                        layout: CustomWindowLayout(name: "Layout \(preferences.windowManagement.customLayouts.count + 1)"),
                        isNew: true
                    )
                }
            }
        }
    }

    private var workspacesCard: some View {
        NativeSettingsCard("Workspaces") {
            ForEach(preferences.windowManagement.workspaces) { workspace in
                shortcutRow(for: .workspace(workspace.id), title: workspace.name, subtitle: workspace.summary) {
                    Button {
                        deleteWorkspace(workspace.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete \(workspace.name)")
                }
            }
            if preferences.windowManagement.workspaces.count < WindowManagementPreferences.maximumWorkspaces {
                addRow(title: "Save Current Windows…", accessibilityLabel: "Save Current Windows as a Workspace") {
                    isSavingWorkspace = true
                }
            }
        }
    }

    // MARK: - Rows

    private func shortcutRow(
        for target: WindowShortcutTarget,
        title: String,
        subtitle: String?
    ) -> some View {
        shortcutRow(for: target, title: title, subtitle: subtitle) { EmptyView() }
    }

    private func shortcutRow<Trailing: View>(
        for target: WindowShortcutTarget,
        title: String,
        subtitle: String?,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        NativeSettingsRow(title: title, subtitle: subtitle) {
            HStack(spacing: 8) {
                ShortcutRecorderRepresentable(
                    configuration: preferences.windowManagement.shortcut(for: target),
                    onChange: { applyWindowShortcutChange(target, $0) },
                    onClear: { applyWindowShortcutChange(target, nil) }
                )
                .frame(width: 132, height: 30)
                .accessibilityLabel("\(title) shortcut")
                trailing()
            }
        }
    }

    private func addRow(
        title: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private func gapPicker(
        _ title: String,
        keyPath: WritableKeyPath<WindowManagementPreferences, Double>
    ) -> some View {
        Picker(title, selection: windowManagementBinding(keyPath)) {
            ForEach(WindowManagementPreferences.gapOptions, id: \.self) { gap in
                Text(gap == 0 ? "None" : "\(Int(gap)) pt").tag(gap)
            }
        }
        .labelsHidden()
        .frame(width: 100)
    }

    // MARK: - State

    private var ignoredApplications: [IgnoredApplicationDraft] {
        IgnoredApplicationPicker.sorted(
            preferences.windowManagement.ignoredBundleIdentifiers.map {
                IgnoredApplicationPicker.draft(bundleIdentifier: $0)
            }
        )
    }

    private var windowShortcutReadiness: WindowShortcutReadiness {
        WindowShortcutReadiness.resolve(
            enabled: preferences.windowManagement.shortcutsEnabled,
            accessibilityTrusted: accessibilityTrusted,
            registrationError: windowShortcutStatus == "Shortcuts ready"
                ? nil
                : windowShortcutStatus,
            pauseReason: runtimeStatus.windowShortcutPauseReason
        )
    }

    private func windowManagementBinding<Value>(
        _ keyPath: WritableKeyPath<WindowManagementPreferences, Value>
    ) -> Binding<Value> {
        Binding(
            get: { preferences.windowManagement[keyPath: keyPath] },
            set: { newValue in
                var value = preferences.windowManagement
                value[keyPath: keyPath] = newValue
                preferences.windowManagement = value
            }
        )
    }

    private func presentIgnoredApplicationPicker() {
        IgnoredApplicationPicker.present(
            title: "Add Ignored Applications",
            message: "Choose applications that should keep their own shortcuts and be left alone by window management."
        ) { urls in
            let selection = IgnoredApplicationPicker.bundleIdentifiers(from: urls)
            var value = preferences.windowManagement
            value.ignoredBundleIdentifiers.formUnion(selection.identifiers.map(\.0))
            preferences.windowManagement = value
            ignoredAppsMessage = IgnoredApplicationsCopy.invalidSelectionMessage(count: selection.skipped)
        }
    }

    private func saveLayout(_ layout: CustomWindowLayout) {
        var value = preferences.windowManagement
        if let index = value.customLayouts.firstIndex(where: { $0.id == layout.id }) {
            value.customLayouts[index] = layout
        } else {
            value.customLayouts.append(layout)
        }
        preferences.windowManagement = value
        editingLayout = nil
    }

    private func deleteLayout(_ id: UUID) {
        var value = preferences.windowManagement
        value.customLayouts.removeAll { $0.id == id }
        preferences.windowManagement = value
    }

    private func deleteWorkspace(_ id: UUID) {
        var value = preferences.windowManagement
        value.workspaces.removeAll { $0.id == id }
        preferences.windowManagement = value
    }

    func applyWindowShortcutsEnabled(_ enabled: Bool) {
        windowShortcutStatus = onWindowShortcutsEnabledChanged(enabled) ?? "Shortcuts ready"
    }

    private func changeDragToSnap(_ enabled: Bool) {
        if enabled {
            setDragToSnap(true)
            offerToTurnOffMacOSTiling()
        } else {
            setDragToSnap(false)
            if preferences.windowManagement.macOSDragTilingTurnedOffByBroccoli {
                tilingPrompt = .turnBackOn
            }
        }
    }

    private func offerToTurnOffMacOSTiling() {
        macOSTilesDraggedWindows = macOSTilingState()
        if macOSTilesDraggedWindows { tilingPrompt = .turnOff }
    }

    private func setDragToSnap(_ enabled: Bool) {
        var value = preferences.windowManagement
        value.dragToSnapEnabled = enabled
        preferences.windowManagement = value
    }

    /// When macOS does not take the change, Desktop & Dock settings opens so it can be made
    /// there. Snap by Dragging stays on and waits until macOS's tiling is off.
    private func turnOffMacOSTiling() {
        let turnedOff = MacOSWindowTiling.setTilesDraggedWindows(false)
        macOSTilesDraggedWindows = MacOSWindowTiling.tilesDraggedWindows
        var value = preferences.windowManagement
        value.dragToSnapEnabled = true
        value.macOSDragTilingTurnedOffByBroccoli = turnedOff
        preferences.windowManagement = value
        if !turnedOff { MacOSWindowTiling.openDesktopAndDockSettings() }
    }

    private func restoreMacOSTiling(turnOn: Bool) {
        let restored = turnOn ? MacOSWindowTiling.setTilesDraggedWindows(true) : false
        macOSTilesDraggedWindows = MacOSWindowTiling.tilesDraggedWindows
        var value = preferences.windowManagement
        value.macOSDragTilingTurnedOffByBroccoli = WindowTilingRestoration.keepsRecoveryFlag(
            requested: turnOn, succeeded: restored
        )
        preferences.windowManagement = value
        tilingRestorationFailed = turnOn && !restored
    }

    private func applyWindowShortcutChange(
        _ target: WindowShortcutTarget,
        _ configuration: HotKeyConfiguration?
    ) -> Bool {
        switch onWindowShortcutChanged(target, configuration) {
        case .applied(let registrationError):
            windowShortcutStatus = registrationError ?? "Shortcuts ready"
            return true
        case .rejected(let message):
            windowShortcutStatus = message
            return false
        }
    }
}

private extension WindowShortcutReadiness {
    var color: Color {
        switch self {
        case .ready: .green
        case .disabled: .secondary
        case .permissionRequired, .paused: .orange
        case .registrationFailed: .red
        }
    }
}
