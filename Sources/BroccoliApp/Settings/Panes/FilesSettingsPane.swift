import AppKit
import SwiftUI

struct FilesSettingsPane: View {
    let destination: SettingsDestination
    @ObservedObject var preferences: AppPreferences
    let onNavigate: (SettingsDestination) -> Void
    @State private var folderIssues: [String: FileSearchAccessIssue] = [:]

    @ViewBuilder
    var body: some View {
        if destination == .excludedLocations {
            excludedLocationsDestination
        } else {
            files
                .task(id: preferences.fileSearch) { await refreshFolderAccess() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await refreshFolderAccess() }
                }
        }
    }

    private var files: some View {
        Group {
            SpotlightSettingsCard("File Search") {
                SpotlightSettingsRow(symbol: "magnifyingglass", title: "Enable File Search", subtitle: "Search filenames and paths only") {
                    Toggle("", isOn: Binding(
                        get: { preferences.fileSearch.enabled },
                        set: { var value = preferences.fileSearch; value.enabled = $0; preferences.fileSearch = value }
                    ))
                    .labelsHidden()
                    .settingsToggleAccessibility("Enable File Search", isOn: preferences.fileSearch.enabled)
                }
                SpotlightSettingsRow(symbol: "textformat", title: "Search Prefixes", subtitle: "Type a prefix followed by a space") {
                    HStack(spacing: 6) {
                        Text("f").modifier(SettingsTokenStyle())
                        Text("find").modifier(SettingsTokenStyle())
                    }
                }
                .disabled(!preferences.fileSearch.enabled)
                SpotlightSettingsRow(symbol: "circle.dashed", title: "Spotlight Status", subtitle: "Availability is checked when a file query starts") {
                    SettingsStatusAccessory(title: "On Demand", color: .secondary, showsIndicator: true)
                }
            }
            SpotlightSettingsCard("Search Locations") {
                SpotlightSettingsRow(symbol: "folder", title: "Search", subtitle: "Limit file search to the folders you choose") {
                    Picker("Search Locations", selection: Binding(
                        get: { preferences.fileSearch.scope },
                        set: { scope in
                            var value = preferences.fileSearch
                            value.scope = scope
                            preferences.fileSearch = value
                        }
                    )) {
                        ForEach(FileSearchScope.allCases) { scope in Text(scope.title).tag(scope) }
                    }
                    .labelsHidden()
                    .accessibilityLabel("Search Locations")
                }
                if preferences.fileSearch.scope == .allLocations {
                    SpotlightSettingsRow(symbol: "house", title: "Home and Mounted Volumes", subtitle: "Protected folders need your permission before their files can appear") {
                        SettingsStatusAccessory(title: "Included")
                    }
                } else if preferences.fileSearch.folders.isEmpty {
                    SpotlightSettingsRow(title: "No Folders Selected", subtitle: "Add a folder to start searching. Other locations will not be searched.") {
                        EmptyView()
                    }
                }
                ForEach(preferences.fileSearch.folders) { folder in
                    SpotlightSettingsRow(symbol: "folder", title: URL(fileURLWithPath: folder.path).lastPathComponent, subtitle: folder.path) {
                        HStack {
                            if let issue = folderIssues[folder.path] {
                                Button(issue.reason == .accessRequired ? "Allow Access…" : "Locate…") {
                                    addFolders(startingAt: URL(fileURLWithPath: folder.path), replacing: folder.path)
                                }
                                .accessibilityLabel("Allow access to \(folder.path)")
                            }
                            Button("Remove", role: .destructive) {
                                var value = preferences.fileSearch
                                value.folders.removeAll { $0.id == folder.id }
                                preferences.fileSearch = value
                            }
                            .accessibilityLabel("Remove \(folder.path) from search folders")
                        }
                    }
                }
                SpotlightSettingsRow(title: "Search Folders", subtitle: "Choosing a folder also allows Broccoli to search inside it") {
                    Button("Add Folder…") { addFolders() }
                }
                SettingsNavigationRow(
                    symbol: "eye.slash",
                    title: "Excluded Locations",
                    subtitle: "Review locations Broccoli never searches"
                ) {
                    onNavigate(.excludedLocations)
                }
            }
            .disabled(!preferences.fileSearch.enabled)
            SpotlightSettingsCard("Keyboard") {
                SpotlightSettingsRow(title: "Return") { SettingsStatusAccessory(title: "Open Item") }
                SpotlightSettingsRow(title: "Command–Return") { SettingsStatusAccessory(title: "Reveal in Finder") }
            }
            SettingsFootnote(
                symbol: "checkmark.shield",
                text: "File queries and opened result paths are never stored. Your chosen search folders are saved on this Mac. Search uses Spotlight’s index; excluded and inaccessible locations stay excluded."
            )
        }
    }

    private func addFolders(startingAt url: URL? = nil, replacing path: String? = nil) {
        let folders = FileSearchFolderAccess.chooseFolders(startingAt: url)
        guard !folders.isEmpty else { return }
        var value = preferences.fileSearch
        if let path { value.folders.removeAll { $0.path == path } }
        folders.forEach { value.remember($0) }
        value.scope = .selectedFolders
        preferences.fileSearch = value
    }

    private func refreshFolderAccess() async {
        let folders = preferences.fileSearch.folders
        let issues = await Task.detached(priority: .utility) {
            folders.compactMap { FileSearchFolderAccess.issue(for: $0) }
        }.value
        guard !Task.isCancelled, preferences.fileSearch.folders == folders else { return }
        folderIssues = Dictionary(uniqueKeysWithValues: issues.map { ($0.path, $0) })
    }

    private var excludedLocationsDestination: some View {
        Group {
            SettingsDestinationIntro(
                "These privacy and reliability exclusions always apply to file search."
            )
            SpotlightSettingsCard("Always Excluded") {
                SpotlightSettingsRow(symbol: "folder.badge.minus", title: "Hidden Items", subtitle: "Names beginning with a period are excluded")
                SpotlightSettingsRow(symbol: "books.vertical", title: "Library", subtitle: "Your ~/Library folder is excluded")
                SpotlightSettingsRow(symbol: "app", title: "Application Bundles", subtitle: "Contents inside .app bundles are excluded")
                SpotlightSettingsRow(symbol: "internaldrive", title: "System Locations", subtitle: "System, Library, private, usr, bin, and sbin are excluded")
                SpotlightSettingsRow(symbol: "lock", title: "Inaccessible Paths", subtitle: "Locations macOS does not permit are skipped")
            }
            SettingsFootnote(
                symbol: "checkmark.shield",
                text: "Broccoli never recursively scans these locations."
            )
        }
    }


}

