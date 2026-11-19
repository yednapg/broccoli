import AppKit
import SwiftUI

struct FilesSettingsPane: View {
    let destination: SettingsDestination
    @ObservedObject var preferences: AppPreferences
    let onNavigate: (SettingsDestination) -> Void
    @State private var selectedFolderID: String?
    @State private var folderIssues: [String: FileSearchAccessIssue] = [:]
    @State private var extensionDraft = ""

    @ViewBuilder
    var body: some View {
        if destination == .excludedLocations {
            excludedLocationsDestination
        } else {
            files
                .task(id: preferences.fileSearch.folders) { await refreshFolderAccess() }
                .onChange(of: preferences.fileSearch.typeFilter.extensions, initial: true) { _, extensions in
                    extensionDraft = extensions.joined(separator: ", ")
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await refreshFolderAccess() }
                }
        }
    }

    private var files: some View {
        Group {
            NativeSettingsCard("File Search") {
                NativeSettingsRow(symbol: "magnifyingglass", title: "Enable File Search", subtitle: "Search filenames, paths, and indexed document contents") {
                    Toggle("", isOn: Binding(
                        get: { preferences.fileSearch.enabled },
                        set: { var value = preferences.fileSearch; value.enabled = $0; preferences.fileSearch = value }
                    ))
                    .labelsHidden()
                    .settingsToggleAccessibility("Enable File Search", isOn: preferences.fileSearch.enabled)
                }
                NativeSettingsRow(symbol: "textformat", title: "Search Prefixes", subtitle: "Type a prefix followed by a space") {
                    HStack(spacing: 6) {
                        Text("f").modifier(SettingsTokenStyle())
                        Text("find").modifier(SettingsTokenStyle())
                    }
                }
                .disabled(!preferences.fileSearch.enabled)
            }
            fileTypes
                .disabled(!preferences.fileSearch.enabled)
            NativeSettingsCard("Search Locations") {
                NativeSettingsRow(symbol: "folder", title: "Search Scope", subtitle: FileSearchSettingsPresentation.scopeDescription(preferences.fileSearch.scope)) {
                    Picker("Search Scope", selection: Binding(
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
                    .accessibilityLabel("Search Scope")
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
            NativeSettingsCard(preferences.fileSearch.scope == .allLocations ? "Folder Access" : "Search Folders") {
                folderList
            }
            .id("Search Folders")
            .disabled(!preferences.fileSearch.enabled)
        }
    }

    private var fileTypes: some View {
        NativeSettingsCard("File Types") {
            NativeSettingsRow(
                symbol: "doc", title: "File Types", subtitle: "Applies to the launcher and Files search"
            ) {
                Picker("File Types", selection: fileTypeBinding(\.mode)) {
                    ForEach(FileSearchTypeFilter.Mode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .labelsHidden()
                .accessibilityLabel("File Types")
            }
            if preferences.fileSearch.typeFilter.mode == .selected {
                NativeSettingsRow(
                    symbol: "textformat", title: "File Extensions",
                    subtitle: "Separate extensions with commas. Leave empty to search only folders."
                ) {
                    HStack {
                        TextField("png, jpg, pdf, docx", text: $extensionDraft)
                            .accessibilityLabel("File Extensions")
                            .frame(width: 160)
                            .onSubmit(saveExtensions)
                        Button("Apply", action: saveExtensions)
                            .disabled(FileSearchTypeFilter.parse(extensionDraft)
                                      == preferences.fileSearch.typeFilter.extensions)
                    }
                }
            }
            NativeSettingsRow(symbol: "folder", title: "Include Folders") {
                Toggle("", isOn: fileTypeBinding(\.includesFolders))
                    .labelsHidden()
                    .settingsToggleAccessibility("Include Folders", isOn: preferences.fileSearch.typeFilter.includesFolders)
            }
        }
    }

    private func fileTypeBinding<Value>(_ keyPath: WritableKeyPath<FileSearchTypeFilter, Value>) -> Binding<Value> {
        Binding(
            get: { preferences.fileSearch.typeFilter[keyPath: keyPath] },
            set: { value in
                var search = preferences.fileSearch
                search.typeFilter[keyPath: keyPath] = value
                preferences.fileSearch = search
            }
        )
    }

    private func saveExtensions() {
        let extensions = FileSearchTypeFilter.parse(extensionDraft)
        fileTypeBinding(\.extensions).wrappedValue = extensions
        extensionDraft = extensions.joined(separator: ", ")
    }

    private var folderList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if preferences.fileSearch.scope == .allLocations {
                Text("Saved permissions allow access inside these folders without limiting the search scope.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(SettingsShellLayout.rowHorizontalPadding)
            }
            NativeSettingsFittedList(items: preferences.fileSearch.folders, selection: $selectedFolderID) { folder in
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(URL(fileURLWithPath: folder.path).lastPathComponent)
                            .lineLimit(1)
                        Text(folder.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if let issue = folderIssues[folder.path] {
                        Button(issue.reason == .accessRequired ? "Allow Access…" : "Locate…") {
                            addFolders(startingAt: URL(fileURLWithPath: folder.path), replacing: folder.path)
                        }
                        .buttonStyle(.borderless)
                        .fixedSize()
                        .accessibilityLabel(FileSearchSettingsPresentation.recoveryLabel(for: issue, path: folder.path))
                    }
                }
                .help(folder.path)
            }
            .accessibilityLabel(preferences.fileSearch.scope == .allLocations ? "Folder Access" : "Search Folders")
            .overlay {
                if preferences.fileSearch.folders.isEmpty {
                    Text(preferences.fileSearch.scope == .allLocations
                         ? "No saved folder access. Add a folder to allow access inside it."
                         : "No folders selected. Add a folder to search; other locations will not be searched.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                        .allowsHitTesting(false)
                }
            }
            NativeSettingsDivider()
            HStack(spacing: 12) {
                Button { addFolders() } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Folder")
                .help("Choose a folder and allow Broccoli to search inside it.")
                Button { removeSelectedFolder() } label: {
                    Image(systemName: "minus")
                }
                .disabled(!preferences.fileSearch.folders.contains { $0.id == selectedFolderID })
                .accessibilityLabel("Remove Selected Folder")
                .help("Remove this folder from the list without deleting its files.")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
            .padding(.vertical, 8)
        }
        .onChange(of: preferences.fileSearch.folders) { _, folders in
            if !folders.contains(where: { $0.id == selectedFolderID }) {
                selectedFolderID = nil
            }
        }
    }

    private func removeSelectedFolder() {
        guard let selectedFolderID else { return }
        var value = preferences.fileSearch
        value.folders.removeAll { $0.id == selectedFolderID }
        preferences.fileSearch = value
        self.selectedFolderID = nil
    }

    private func addFolders(startingAt url: URL? = nil, replacing path: String? = nil) {
        let folders = FileSearchFolderAccess.chooseFolders(startingAt: url)
        guard !folders.isEmpty else { return }
        preferences.fileSearch = FileSearchSettingsPresentation.adding(
            folders, replacing: path, to: preferences.fileSearch
        )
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
            NativeSettingsCard("Always Excluded") {
                NativeSettingsRow(symbol: "folder.badge.minus", title: "Hidden Items", subtitle: "Names beginning with a period are excluded")
                NativeSettingsRow(symbol: "books.vertical", title: "Library", subtitle: "Your ~/Library folder is excluded")
                NativeSettingsRow(symbol: "app", title: "Application Bundles", subtitle: "Contents inside .app bundles are excluded")
                NativeSettingsRow(symbol: "internaldrive", title: "System Locations", subtitle: "System, Library, private, usr, bin, and sbin are excluded")
                NativeSettingsRow(symbol: "lock", title: "Inaccessible Paths", subtitle: "Locations macOS does not permit are skipped")
            }
        }
    }


}


enum FileSearchSettingsPresentation {
    static func adding(
        _ folders: [FileSearchFolder],
        replacing path: String? = nil,
        to preferences: FileSearchPreferences
    ) -> FileSearchPreferences {
        guard !folders.isEmpty else { return preferences }
        var value = preferences
        if let path { value.folders.removeAll { $0.path == path } }
        folders.forEach { value.remember($0) }
        return value
    }

    static func scopeDescription(_ scope: FileSearchScope) -> String {
        switch scope {
        case .allLocations:
            "Search accessible files in your home folder and mounted volumes"
        case .selectedFolders:
            "Search only inside the folders listed below"
        }
    }

    static func recoveryLabel(for issue: FileSearchAccessIssue, path: String) -> String {
        issue.reason == .accessRequired ? "Allow access to \(path)" : "Locate \(path)"
    }
}
