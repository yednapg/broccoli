@preconcurrency import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardSettingsPane: View {
    let destination: SettingsDestination
    @ObservedObject var preferences: AppPreferences
    let onClearClipboard: () -> Void
    let onNavigate: (SettingsDestination) -> Void
    @ObservedObject var clipboardAccess: ClipboardHistoryAccess
    let onRetryClipboard: () -> Void

    @State private var confirmClearClipboard = false
    @State private var ignoredAppsDraft: [IgnoredApplicationDraft] = []
    @State private var ignoredAppsEditorMessage: String?

    @ViewBuilder
    var body: some View {
        Group {
            if destination == .ignoredApplications {
                ignoredApplicationsDestination
            } else {
                clipboard
            }
        }
        .alert("Clear Clipboard History?", isPresented: $confirmClearClipboard) {
            Button("Cancel", role: .cancel) {}
            Button("Clear Clipboard History", role: .destructive, action: onClearClipboard)
        } message: {
            Text("This permanently removes the items in your current clipboard history.")
        }
        .onAppear {
            if destination == .ignoredApplications {
                refreshIgnoredAppsDraft()
            }
        }
    }

    private var historyStatus: ClipboardSettingsStatus {
        .resolve(enabled: preferences.clipboard.enabled, access: clipboardAccess.state)
    }

    private var clipboard: some View {
        Group {
            NativeSettingsCard("History") {
                NativeSettingsRow(symbol: "clipboard", title: "Clipboard History", subtitle: historyStatus.subtitle) {
                    HStack(spacing: 12) {
                        if let title = historyStatus.recoveryActionTitle {
                            Button(title, action: onRetryClipboard)
                                .nativeSettingsGlassButtonStyle()
                                .accessibilityLabel("Retry Clipboard History")
                        }
                        Toggle("", isOn: Binding(get: { preferences.clipboard.enabled }, set: { enabled in
                            var value = preferences.clipboard
                            value.enabled = enabled
                            preferences.clipboard = value
                            if enabled { onRetryClipboard() }
                        }))
                        .labelsHidden()
                        .settingsToggleAccessibility("Enable Clipboard History", isOn: preferences.clipboard.enabled)
                    }
                }
                NativeSettingsRow(title: "Retention") {
                    Picker("Retention", selection: clipboardBinding(\.retentionDays)) {
                        Text("1 Day").tag(1); Text("7 Days").tag(7); Text("30 Days").tag(30)
                    }
                    .labelsHidden().frame(width: 100)
                }
                .disabled(!preferences.clipboard.enabled)
                NativeSettingsRow(title: "Maximum Items") {
                    Picker("Maximum Items", selection: clipboardBinding(\.maximumItems)) {
                        Text("100").tag(100); Text("500").tag(500); Text("1,000").tag(1000)
                    }
                    .labelsHidden().frame(width: 100)
                }
                .disabled(!preferences.clipboard.enabled)
            }

            NativeSettingsCard("Content Types") {
                NativeSettingsRow(title: "Plain & Rich Text") {
                    Toggle("", isOn: clipboardBinding(\.capturesText))
                        .labelsHidden()
                        .settingsToggleAccessibility("Capture Plain and Rich Text", isOn: preferences.clipboard.capturesText)
                }
                NativeSettingsRow(title: "Links") {
                    Toggle("", isOn: clipboardBinding(\.capturesURLs))
                        .labelsHidden()
                        .settingsToggleAccessibility("Capture Links", isOn: preferences.clipboard.capturesURLs)
                }
                NativeSettingsRow(title: "Files") {
                    Toggle("", isOn: clipboardBinding(\.capturesFiles))
                        .labelsHidden()
                        .settingsToggleAccessibility("Capture Files", isOn: preferences.clipboard.capturesFiles)
                }
                NativeSettingsRow(title: "Images") {
                    Toggle("", isOn: clipboardBinding(\.capturesImages))
                        .labelsHidden()
                        .settingsToggleAccessibility("Capture Images", isOn: preferences.clipboard.capturesImages)
                }
            }
            .disabled(!preferences.clipboard.enabled)

            NativeSettingsCard("Privacy") {
                Button { onNavigate(.ignoredApplications) } label: {
                    NativeSettingsRow(symbol: "app.badge", title: "Ignored Applications", subtitle: "Choose apps whose copied content is skipped") {
                        HStack(spacing: 6) {
                            Text(ignoredApplicationsCountText)
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
                NativeSettingsRow(title: "Sensitive Content", subtitle: "These options capture content apps mark as sensitive, temporary, or automatically generated") {
                    Toggle("", isOn: clipboardBinding(\.capturesSensitiveContent))
                        .labelsHidden()
                        .settingsToggleAccessibility("Capture Sensitive Content", isOn: preferences.clipboard.capturesSensitiveContent)
                }
                .disabled(!preferences.clipboard.enabled)
                NativeSettingsRow(title: "Temporary Content") {
                    Toggle("", isOn: clipboardBinding(\.capturesTemporaryContent))
                        .labelsHidden()
                        .settingsToggleAccessibility("Capture Temporary Content", isOn: preferences.clipboard.capturesTemporaryContent)
                }
                .disabled(!preferences.clipboard.enabled)
                NativeSettingsRow(title: "Automatically Generated Content") {
                    Toggle("", isOn: clipboardBinding(\.capturesAutomaticallyGeneratedContent))
                        .labelsHidden()
                        .settingsToggleAccessibility("Capture Automatically Generated Content", isOn: preferences.clipboard.capturesAutomaticallyGeneratedContent)
                }
                .disabled(!preferences.clipboard.enabled)
                NativeSettingsRow(
                    symbol: "trash",
                    title: "Clear Clipboard History",
                    subtitle: "Permanently remove all items from history"
                ) {
                    Button("Clear…", role: .destructive) { confirmClearClipboard = true }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Clear Clipboard History")
                }
            }
        }
    }

    private var ignoredApplicationsCountText: String {
        let count = preferences.clipboard.ignoredBundleIdentifiers
            .subtracting(ClipboardPreferences.defaultIgnoredBundleIdentifiers)
            .count
        return count == 1 ? "1 additional app" : "\(count) additional apps"
    }

    private var ignoredApplicationsDestination: some View {
        Group {
            SettingsDestinationIntro(
                "Clipboard History skips content copied from applications in this list. Known password managers are always ignored."
            )
            NativeSettingsCard("Applications") {
                if ignoredAppsDraft.isEmpty {
                    ContentUnavailableView(
                        "No Ignored Applications",
                        systemImage: "app.badge",
                        description: Text("Add an application to exclude its copied content.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 132)
                } else {
                    ForEach(ignoredAppsDraft) { application in
                        IgnoredApplicationRow(application: application) {
                            removeIgnoredApplication(application.id)
                        }
                    }
                }
            }
            if let ignoredAppsEditorMessage {
                Label(ignoredAppsEditorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            NativeSettingsCard {
                Button(action: presentIgnoredApplicationPicker) {
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                            .frame(width: 18)
                        Text("Add Application…")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Ignored Application")
                .accessibilityHint("Opens a file chooser restricted to Mac applications.")
            }

        }
    }

    private func refreshIgnoredAppsDraft() {
        ignoredAppsEditorMessage = nil
        ignoredAppsDraft = sortIgnoredApplications(
            preferences.clipboard.ignoredBundleIdentifiers
                .subtracting(ClipboardPreferences.defaultIgnoredBundleIdentifiers)
                .map {
                ignoredApplicationDraft(bundleIdentifier: $0)
            }
        )
    }

    private func saveIgnoredApps() {
        var value = preferences.clipboard
        value.ignoredBundleIdentifiers = Set(ignoredAppsDraft.map(\.bundleIdentifier))
            .union(ClipboardPreferences.defaultIgnoredBundleIdentifiers)
        preferences.clipboard = value
    }

    private func presentIgnoredApplicationPicker() {
        IgnoredApplicationPicker.present(
            title: "Add Ignored Applications",
            message: "Choose one or more applications whose clipboard content Broccoli should skip.",
            completion: addIgnoredApplications
        )
    }

    private func addIgnoredApplications(_ urls: [URL]) {
        var applicationsByIdentifier = Dictionary(
            uniqueKeysWithValues: ignoredAppsDraft.map { ($0.bundleIdentifier, $0) }
        )
        let selection = IgnoredApplicationPicker.bundleIdentifiers(from: urls)
        for (bundleIdentifier, url) in selection.identifiers {
            applicationsByIdentifier[bundleIdentifier] = ignoredApplicationDraft(
                bundleIdentifier: bundleIdentifier,
                preferredURL: url
            )
        }

        ignoredAppsDraft = sortIgnoredApplications(Array(applicationsByIdentifier.values))
        ignoredAppsEditorMessage = IgnoredApplicationsCopy.invalidSelectionMessage(
            count: selection.skipped
        )
        saveIgnoredApps()
    }

    private func removeIgnoredApplication(_ bundleIdentifier: String) {
        ignoredAppsDraft.removeAll { $0.bundleIdentifier == bundleIdentifier }
        ignoredAppsEditorMessage = nil
        saveIgnoredApps()
    }

    private func ignoredApplicationDraft(
        bundleIdentifier: String,
        preferredURL: URL? = nil
    ) -> IgnoredApplicationDraft {
        IgnoredApplicationPicker.draft(bundleIdentifier: bundleIdentifier, preferredURL: preferredURL)
    }

    private func sortIgnoredApplications(
        _ applications: [IgnoredApplicationDraft]
    ) -> [IgnoredApplicationDraft] {
        IgnoredApplicationPicker.sorted(applications)
    }

    private func clipboardBinding<Value>(_ keyPath: WritableKeyPath<ClipboardPreferences, Value>) -> Binding<Value> {
        Binding(get: { preferences.clipboard[keyPath: keyPath] }) { newValue in
            var value = preferences.clipboard
            value[keyPath: keyPath] = newValue
            value.sanitize()
            preferences.clipboard = value
        }
    }


}
