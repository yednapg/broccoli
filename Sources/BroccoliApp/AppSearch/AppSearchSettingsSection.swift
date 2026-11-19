import SwiftUI
import AppKit
import BroccoliCore

struct AppSearchSettingsSection: View {
    @ObservedObject var preferences: AppPreferences
    @State private var installed: [AppSearchDescriptor] = []
    @State private var statuses: [String: String] = [:]

    var body: some View {
        NativeSettingsCard("App Search") {
            ForEach(installed) { descriptor in
                NativeSettingsRow(title: descriptor.title,
                                  subtitle: statuses[descriptor.id] ?? "Select this app in Broccoli and press Tab to search") {
                    Toggle("", isOn: Binding(
                        get: { !preferences.disabledAppSearchProviders.contains(descriptor.id) },
                        set: { enabled in
                            if enabled { preferences.disabledAppSearchProviders.remove(descriptor.id) }
                            else { preferences.disabledAppSearchProviders.insert(descriptor.id) }
                        }
                    ))
                    .labelsHidden()
                    .accessibilityLabel("Search inside " + descriptor.title)
                }
            }
            if installed.contains(where: { $0.id == "calendar" }) {
                NativeSettingsRow(title: "Calendar Search Range", subtitle: "Years before and after today; older events outside this range are not searched") {
                    Picker("Calendar Search Range", selection: $preferences.calendarSearchYears) {
                        ForEach(1...10, id: \.self) { Text("\($0) year(s)").tag($0) }
                    }.labelsHidden().frame(width: 140)
                }
            }
        }
        .task {
            await refresh()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            Task { await refresh() }
        }
    }

    @MainActor private func refresh() async {
        installed = AppSearchRegistry.descriptors.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleIdentifier) != nil
        }
        for descriptor in installed {
            guard !Task.isCancelled,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: descriptor.bundleIdentifier) else { continue }
            let scope = AppSearchScope(providerID: descriptor.id, bundleIdentifier: descriptor.bundleIdentifier,
                                       applicationPath: url.path, title: descriptor.title)
            let provider: (any AppSearchProvider)?
            switch descriptor.id {
            case "mail", "notes": provider = ScriptAppSearchProvider(scope: scope)
            case "contacts", "calendar", "reminders":
                provider = NativeAppSearchProvider(scope: scope, calendarYears: preferences.calendarSearchYears)
            default: provider = nil
            }
            let state = await provider?.availability() ?? .ready
            switch state {
            case .ready: statuses[descriptor.id] = "Select this app and press Tab to search"
            case .accessRequired: statuses[descriptor.id] = "Access needed — enter this app’s search to enable it"
            case .startRequired: statuses[descriptor.id] = "Start this app from its search scope to enable search"
            case .denied: statuses[descriptor.id] = "Access denied — check System Settings → Privacy & Security"
            default: statuses[descriptor.id] = "Search is unavailable"
            }
        }
    }
}
