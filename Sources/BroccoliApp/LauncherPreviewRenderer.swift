@preconcurrency import AppKit
import Combine
import BroccoliCore
import Foundation

struct LauncherPreviewCacheKey: Equatable, Hashable, Sendable {
    let design: LauncherDesign
    let appearance: LauncherAppearanceMode
    let reducesTransparency: Bool
    let increasesContrast: Bool
    let reducesMotion: Bool
    let backingScale: CGFloat
    let resolvedSystemAppearance: LauncherPreviewResolvedAppearance
    let iconContext: IconRenderContext

    init(
        design: LauncherDesign,
        appearance: LauncherAppearanceMode,
        environment: LauncherPreviewEnvironment
    ) {
        self.design = design
        iconContext = environment.iconContext(mode: .system,
            pointSize: design == .liquidGlass ? LauncherLiquidGlassMetrics.resultIconSize : LauncherMinimalMetrics.resultNativeIconSize)
        self.appearance = appearance
        reducesTransparency = environment.reducesTransparency
        increasesContrast = environment.increasesContrast
        reducesMotion = environment.reducesMotion
        backingScale = environment.backingScale
        // Even a forced Light/Dark preview follows macOS for its native artwork.
        resolvedSystemAppearance = environment.resolvedAppearance
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.design.rawValue == rhs.design.rawValue
            && lhs.appearance.rawValue == rhs.appearance.rawValue
            && lhs.reducesTransparency == rhs.reducesTransparency
            && lhs.increasesContrast == rhs.increasesContrast
            && lhs.reducesMotion == rhs.reducesMotion
            && lhs.backingScale == rhs.backingScale
            && lhs.resolvedSystemAppearance == rhs.resolvedSystemAppearance
            && lhs.iconContext == rhs.iconContext
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(design.rawValue)
        hasher.combine(appearance.rawValue)
        hasher.combine(reducesTransparency)
        hasher.combine(increasesContrast)
        hasher.combine(reducesMotion)
        hasher.combine(backingScale)
        hasher.combine(resolvedSystemAppearance)
        hasher.combine(iconContext)
    }
}

struct LauncherPreviewRenderIdentity: Equatable, Hashable, Sendable {
    let cacheKey: LauncherPreviewCacheKey
    let environmentRevision: UInt64
}

/// A stable search scene used for every Appearance preview.
///
/// These are real `SearchEntry`/`RankedResult` values and use the same application, setting,
/// and action icon paths as the live launcher. They are never passed to a coordinator, action
/// executor, or usage store, so a preview cannot launch anything or affect learned ranking.
struct LauncherPreviewFixture: Sendable {
    let query: String
    let results: [RankedResult]

    static let standard: Self = {
        let screenSharingPath = "/System/Applications/Utilities/Screen Sharing.app"
        let application = SearchEntry(
            id: "preview:application:screen-sharing",
            kind: .application,
            title: "Screen Sharing",
            subtitle: "Application",
            keywords: ["remote desktop", "vnc"],
            iconKey: screenSharingPath,
            target: .application(
                path: screenSharingPath,
                bundleIdentifier: "com.apple.ScreenSharing"
            )
        )
        let screenSaverBundleIdentifier = "com.apple.ScreenSaver-Settings.extension"
        let setting = SearchEntry(
            id: "setting:\(screenSaverBundleIdentifier)",
            kind: .systemSetting,
            title: "Screen Saver",
            subtitle: "System Settings → Screen Saver",
            keywords: ["screensaver", "idle"],
            iconKey: "setting:\(screenSaverBundleIdentifier)",
            target: .setting(
                route: "x-apple.systempreferences:\(screenSaverBundleIdentifier)"
            )
        )
        let action = ActionRegistry.definition(id: "screensaver.start")!.searchEntry

        return Self(
            query: "screen",
            results: [
                RankedResult(entry: application, score: 800),
                RankedResult(entry: setting, score: 650),
                RankedResult(entry: action, score: 650),
            ]
        )
    }()
}

enum LauncherPreviewInteraction {
    static func results(
        matching query: String,
        in fixture: LauncherPreviewFixture
    ) -> [RankedResult] {
        let normalized = SearchNormalizer.normalize(query)
        guard !normalized.isEmpty else { return fixture.results }
        return fixture.results.filter { result in
            let entry = result.entry
            return entry.normalizedTitle.contains(normalized)
                || SearchNormalizer.normalize(entry.subtitle).contains(normalized)
                || entry.keywords.contains(where: { $0.contains(normalized) })
        }
    }
}

@MainActor
struct LauncherInteractivePreviewConfiguration {
    let identity: LauncherPreviewRenderIdentity
    let preferences: LauncherAppearancePreferences
    let descriptor: LauncherThemeDescriptor
    let fixture: LauncherPreviewFixture
}

/// Configures the interactive Appearance previews from production launcher descriptors.
///
/// The renderer is deliberately active only for the lifetime of an open Settings window.
/// Call `beginSettingsSession()` when Settings opens and `endSettingsSession()` when it closes.
@MainActor
final class LauncherPreviewRenderer: ObservableObject {
    typealias EnvironmentProvider = @MainActor () -> LauncherPreviewEnvironment

    private let fixture: LauncherPreviewFixture
    private let themeController: LauncherThemeController
    private let iconProvider: LauncherPreviewIconProvider
    private let environmentProvider: EnvironmentProvider
    private var sampledEnvironment: LauncherPreviewEnvironment?
    private var workspaceObserver: NSObjectProtocol?
    private var appearanceObserver: NSObjectProtocol?
    private var effectiveAppearanceObservation: NSKeyValueObservation?
    private var displayObservers: [NSObjectProtocol] = []
    private var activationObserver: NSObjectProtocol?
    private(set) var isSettingsSessionActive = false
    @Published private(set) var environmentRevision: UInt64 = 0

    init(
        iconProvider: LauncherPreviewIconProvider = LauncherPreviewIconProvider(),
        fixture: LauncherPreviewFixture = .standard,
        themeController: LauncherThemeController = LauncherThemeController(),
        environmentProvider: @escaping EnvironmentProvider = { .current }
    ) {
        self.fixture = fixture
        self.themeController = themeController
        self.environmentProvider = environmentProvider
        self.iconProvider = iconProvider
        iconProvider.onNativeIconLoaded = { [weak self] iconKey, _ in
            self?.nativePaneIconDidLoad(iconKey)
        }
    }

    func beginSettingsSession() {
        guard !isSettingsSessionActive else { return }
        NativeIconAppearance.shared.refresh()
        sampledEnvironment = environmentProvider()
        isSettingsSessionActive = true
        startEnvironmentObservation()
        iconProvider.refreshPreparedIcons()
    }

    func endSettingsSession() {
        guard isSettingsSessionActive else { return }
        isSettingsSessionActive = false
        stopEnvironmentObservation()
        sampledEnvironment = nil
    }

    func interactiveConfiguration(
        for preferences: LauncherAppearancePreferences
    ) -> LauncherInteractivePreviewConfiguration {
        let environment = environmentProvider()
        let key = LauncherPreviewCacheKey(
            design: preferences.design,
            appearance: preferences.mode,
            environment: environment
        )
        var previewPreferences = preferences
        previewPreferences.visibleResultCount = fixture.results.count
        let descriptor = themeController.descriptor(
            for: previewPreferences,
            environment: environment
        )
        return LauncherInteractivePreviewConfiguration(
            identity: LauncherPreviewRenderIdentity(
                cacheKey: key,
                environmentRevision: environmentRevision
            ),
            preferences: previewPreferences,
            descriptor: descriptor,
            fixture: fixture
        )
    }

    /// Re-samples the system state and publishes a new revision when it changed.
    /// This is internal so deterministic tests can drive the same path with an injected
    /// environment provider; production calls come only from Settings-session observers.
    func refreshEnvironment() {
        guard isSettingsSessionActive else { return }
        let next = environmentProvider()
        guard sampledEnvironment != next else { return }
        sampledEnvironment = next
        environmentRevision &+= 1
    }

    func nativePaneIconDidLoad(_ iconKey: String) {
        let isSettingsBadge = iconKey == IconCache.systemSettingsBadgeIconKey
        guard isSettingsSessionActive,
              fixture.results.contains(where: {
                  $0.entry.iconKey == iconKey || (isSettingsBadge && $0.entry.kind == .systemSetting)
              }) else { return }
        environmentRevision &+= 1
    }

    private func startEnvironmentObservation() {
        guard workspaceObserver == nil, appearanceObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                NativeIconAppearance.shared.refresh()
                self?.iconProvider.refreshPreparedIcons()
            }
        }
        effectiveAppearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshEnvironment() }
        }
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didChangeBackingPropertiesNotification,
                     NativeIconAppearance.didChangeNotification] {
            displayObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshEnvironment() }
            })
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshEnvironment() }
        }
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // The distributed notification can precede NSApp's effective-appearance update by
            // one turn. Sample after yielding so the new resolved System mode reaches task IDs.
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.refreshEnvironment()
            }
        }
    }

    private func stopEnvironmentObservation() {
        effectiveAppearanceObservation = nil
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        for observer in displayObservers { NotificationCenter.default.removeObserver(observer) }
        displayObservers.removeAll()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
            self.appearanceObserver = nil
        }
    }
}

@MainActor
final class LauncherPreviewIconProvider {
    private let productionIconCache: IconCache
    private var preparedEntries: [IconRenderContext: [SearchEntry]] = [:]

    init(iconCache: IconCache = IconCache()) { productionIconCache = iconCache }

    var onNativeIconLoaded: ((String, IconRenderContext) -> Void)? {
        didSet { productionIconCache.onNativeIconLoaded = { [weak self] key, context in
            self?.onNativeIconLoaded?(key, context)
        } }
    }
    var onIconLoaded: ((String) -> Void)? {
        didSet { productionIconCache.onIconLoaded = { [weak self] in self?.onIconLoaded?($0) } }
    }

    func image(for entry: SearchEntry, context: IconRenderContext? = nil) -> NSImage {
        productionIconCache.image(for: entry, context: context)
    }

    func systemSettingsBadge(for paneIcon: NSImage, context: IconRenderContext? = nil) -> NSImage? {
        productionIconCache.systemSettingsBadge(for: paneIcon, context: context)
    }

    func searchFieldIcon(for entry: SearchEntry, context: IconRenderContext? = nil) -> NSImage? {
        productionIconCache.searchFieldIcon(for: entry, context: context)
    }

    func prepare(_ entries: [SearchEntry], context: IconRenderContext) {
        let firstRequest = preparedEntries[context] == nil
        if preparedEntries.count >= 16 { preparedEntries.removeAll(keepingCapacity: true) }
        preparedEntries[context] = entries
        productionIconCache.prewarm(entries, context: context)
        if firstRequest { productionIconCache.refreshNativeIcons(entries, context: context) }
    }

    func refreshPreparedIcons() {
        for (context, entries) in preparedEntries {
            productionIconCache.refreshNativeIcons(entries, context: context)
        }
    }
}

/// Descriptor-backed launcher content for the interactive Settings preview.
/// It reuses the production `ResultRowView`, while intentionally not embedding the permanent
/// `LauncherPanelController`: sharing that panel would couple Settings focus and fixture input
/// to the latency-sensitive global hotkey window and its execution callbacks.
@MainActor
final class LauncherPreviewContentView: NSView,
    NSTableViewDataSource,
    NSTableViewDelegate,
    NSTextFieldDelegate
{
    private var descriptor: LauncherThemeDescriptor
    private let fixture: LauncherPreviewFixture
    private let iconProvider: LauncherPreviewIconProvider
    private let isInteractive: Bool
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let searchField: NSTextField
    private let liquidGlassSurface = LauncherLiquidGlassSurfaceView(interactive: false)
    private let headerSeparator = LauncherHeaderSeparatorView()
    private let categoryBar = LauncherCategoryChipBar()
    private let preparedRows: [ResultRowView]
    private var displayedResults: [RankedResult]
    private var selectedRow = 0
    private var contentWidthConstraint: NSLayoutConstraint?
    private var contentHeightConstraint: NSLayoutConstraint?
    private var resultsTopConstraint: NSLayoutConstraint?
    private var resultsBottomConstraint: NSLayoutConstraint?

    /// The launcher's height for the fixture, chips included where the design shows them.
    static func nativeHeight(descriptor: LauncherThemeDescriptor, fixture: LauncherPreviewFixture) -> CGFloat {
        descriptor.panelHeight(
            resultCount: fixture.results.count,
            showsCategoryRow: !LauncherResultCategory.categories(in: fixture.results).isEmpty
        )
    }

    /// The chips the launcher would show above these rows. The preview never narrows them.
    private var categoryChips: LauncherCategoryChips {
        guard descriptor.showsCategoryChips else { return .none }
        return LauncherCategoryChips(categories: LauncherResultCategory.categories(in: displayedResults), active: nil)
    }

    var displayedCategoryChips: LauncherCategoryChips { categoryBar.isHidden ? .none : categoryBar.chips }
    var categoryChipBarView: LauncherCategoryChipBar { categoryBar }

    init(
        descriptor: LauncherThemeDescriptor,
        fixture: LauncherPreviewFixture,
        iconProvider: LauncherPreviewIconProvider,
        interactive: Bool = false
    ) {
        self.descriptor = descriptor
        self.fixture = fixture
        self.iconProvider = iconProvider
        isInteractive = interactive
        searchField = LauncherNativeSearchField()
        // Static artwork keeps its explicit fixture. An editable empty Liquid Glass query
        // starts with the same compact search capsule as the live main launcher.
        displayedResults = interactive && descriptor.design == .liquidGlass
            && !LauncherSearchFieldAccessoryPolicy.hasVisibleQuery(fixture.query) ? [] : fixture.results
        selectedRow = LauncherSelection.preferredRow(preservingEntryID: nil, in: displayedResults) ?? -1
        preparedRows = fixture.results.map { _ in ResultRowView() }
        let size = NSSize(
            width: descriptor.width,
            height: Self.nativeHeight(descriptor: descriptor, fixture: fixture)
        )
        super.init(frame: NSRect(origin: .zero, size: size))
        autoresizingMask = []
        appearance = descriptor.drawingAppearance
        iconProvider.prepare(fixture.results.map(\.entry), context: iconContext)
        buildSurface()
    }

    required init?(coder: NSCoder) { nil }

    func updateAppearance(_ next: LauncherThemeDescriptor) {
        descriptor = next
        appearance = next.drawingAppearance
        liquidGlassSurface.updateAppearance(next)
        searchField.textColor = next.searchTextColor
        if let editor = searchField.currentEditor() as? NSTextView {
            editor.textColor = next.searchTextColor
            editor.insertionPointColor = .textColor
        }
        if let surface = subviews.first {
            (surface as? LauncherMinimalMaterialSurfaceView)?.updateAppearance(
                isDark: next.isDark,
                increasedContrast: next.environment.increasesContrast,
                fill: next.surfaceFill)
        }
        headerSeparator.color = next.headerSeparatorColor
        categoryBar.configure(categoryChips, theme: next)
        if let nativeSearchField = searchField as? LauncherNativeSearchField {
            LauncherNativeSearchFieldStyle.apply(
                to: nativeSearchField,
                metrics: next.searchMetrics,
                iconColor: next.searchIconColor,
                placeholderColor: next.searchPlaceholderColor
            )
            nativeSearchField.isEditable = isInteractive
            nativeSearchField.isSelectable = isInteractive
            nativeSearchField.focusRingType = isInteractive ? .default : .none
        }
        applyInkBlend()
        iconProvider.prepare(fixture.results.map(\.entry), context: iconContext)
        refreshIcons()
        updateSurfaceGeometry()
        needsLayout = true
        needsDisplay = true
    }

    func refreshIcons() {
        for row in displayedResults.indices {
            _ = tableView(tableView, viewFor: tableView.tableColumns.first, row: row)
        }
        updateSearchFieldResult()
    }

    /// The same selected-result icon and completion the launcher's field shows.
    private func updateSearchFieldResult() {
        guard let nativeSearchField = searchField as? LauncherNativeSearchField else { return }
        let selected = displayedResults.indices.contains(selectedRow) ? displayedResults[selectedRow] : nil
        let result = LauncherSearchFieldAccessoryPolicy.accessoryResult(
            selected: selected,
            showsAccessories: descriptor.showsSearchResultAccessories,
            mode: .main,
            showsInlineSuggestion: false
        )
        nativeSearchField.setSelectedResult(result.map { result in
            LauncherSearchFieldResult(
                title: descriptor.displayedTitle(for: result.entry),
                kind: result.entry.kind,
                icon: iconProvider.searchFieldIcon(for: result.entry, context: iconContext).map {
                    ResultRowView.displayedIcon($0, for: result.entry, theme: descriptor)
                }
            )
        })
    }

    var surfaceKind: LauncherThemeDescriptor.Surface { descriptor.surface }

    private var iconContext: IconRenderContext {
        let context = descriptor.iconContext
        return IconRenderContext(appearance: context.appearance, increasesContrast: context.increasesContrast,
            pointSize: context.pointSize, backingScale: window?.backingScaleFactor ?? context.backingScale,
            nativeAppearance: context.nativeAppearance)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        iconProvider.prepare(fixture.results.map(\.entry), context: iconContext)
        refreshIcons()
    }

    func prepareForCapture() {
        needsUpdateConstraints = true
        updateConstraintsForSubtreeIfNeeded()
        needsLayout = true
        layoutSubtreeIfNeeded()
        layoutTableDocument()
        tableView.needsLayout = true
        tableView.layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        updateSurfaceGeometry()
        layoutTableDocument()
    }

    /// The Settings stage keeps its fixture size. Only the persistent launcher inside it
    /// changes height, growing downward from the same search-field position.
    private func updateSurfaceGeometry() {
        guard let surface = subviews.first else { return }
        let height = descriptor.panelHeight(
            resultCount: displayedResults.count, showsCategoryRow: !categoryChips.isEmpty)
        contentWidthConstraint?.constant = bounds.width
        contentHeightConstraint?.constant = height
        resultsTopConstraint?.constant = descriptor.resultsTopOffset(
            resultCount: displayedResults.count, showsCategoryRow: !categoryChips.isEmpty)
        resultsBottomConstraint?.constant = -descriptor.resultVerticalInsets(resultCount: displayedResults.count).bottom
        let frame = NSRect(x: bounds.minX, y: bounds.maxY - height, width: bounds.width, height: height)
        if surface.frame != frame { surface.frame = frame }
    }

    var interactiveQuery: String { searchField.stringValue }
    var selectedResultID: String? {
        displayedResults.indices.contains(selectedRow) ? displayedResults[selectedRow].entry.id : nil
    }
    var displayedResultIDs: [String] { displayedResults.map(\.entry.id) }
    var tableDocumentFrame: NSRect { tableView.frame }
    var previewSearchField: NSTextField { searchField }

    func setInteractiveQuery(_ query: String) {
        guard isInteractive else { return }
        searchField.stringValue = query
        (searchField as? LauncherNativeSearchField)?.noteQueryChanged()
        updateInteractiveResults()
    }

    @discardableResult
    func moveInteractiveSelection(up: Bool) -> Bool {
        guard isInteractive,
              let next = LauncherSelection.nextRow(
                currentRow: selectedRow,
                movingUp: up,
                results: displayedResults
              ) else { return false }
        selectedRow = next
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        refreshRows()
        updateHeaderSeparatorVisibility()
        updateSearchFieldResult()
        tableView.scrollRowToVisible(next)
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { displayedResults.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        displayedResults.indices.contains(row) && displayedResults[row].entry.kind != .status
    }

    func tableView(
        _ tableView: NSTableView,
        viewFor tableColumn: NSTableColumn?,
        row: Int
    ) -> NSView? {
        guard displayedResults.indices.contains(row), preparedRows.indices.contains(row) else {
            return nil
        }
        let view = preparedRows[row]
        let result = displayedResults[row]
        let icon = iconProvider.image(for: result.entry, context: iconContext)
        view.configure(
            result: result,
            icon: icon,
            settingsBadge: result.entry.kind == .systemSetting
                ? iconProvider.systemSettingsBadge(for: icon, context: iconContext)
                : nil,
            confirmation: false,
            row: row,
            selected: row == selectedRow,
            theme: descriptor
        )
        return view
    }

    private func buildSurface() {
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        // Settings previews are intentionally detached from a window. Preserve
        // the production surface size explicitly so AppKit cannot collapse the preview to the
        // native search field's fitting height before the surface gets its first layout pass.
        // These preview-only axes do not participate in the live panel's surface hierarchy.
        contentWidthConstraint = content.widthAnchor.constraint(equalToConstant: frame.width)
        contentHeightConstraint = content.heightAnchor.constraint(equalToConstant: frame.height)
        NSLayoutConstraint.activate([contentWidthConstraint!, contentHeightConstraint!])

        let surface: NSView
        switch descriptor.surface {
        case .glass:
            liquidGlassSurface.updateAppearance(descriptor)
            liquidGlassSurface.frame = bounds
            liquidGlassSurface.layoutSubtreeIfNeeded()
            liquidGlassSurface.setContentView(content)
            surface = liquidGlassSurface
        case .ultraThick, .opaque, .blurredFill:
            let material = LauncherMinimalMaterialSurfaceView(
                frame: bounds,
                isDark: descriptor.isDark,
                increasedContrast: descriptor.environment.increasesContrast,
                fill: descriptor.surfaceFill
            )
            material.setContentView(content)
            surface = material
        }

        surface.frame = bounds
        surface.translatesAutoresizingMaskIntoConstraints = true
        surface.autoresizingMask = []
        addSubview(surface)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.stringValue = fixture.query
        searchField.backgroundColor = .clear
        searchField.drawsBackground = false
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.usesSingleLineMode = true
        searchField.focusRingType = isInteractive ? .default : .none
        if let nativeSearchField = searchField as? NSSearchField {
            LauncherNativeSearchFieldStyle.apply(
                to: nativeSearchField,
                metrics: descriptor.searchMetrics,
                iconColor: descriptor.searchIconColor,
                placeholderColor: descriptor.searchPlaceholderColor
            )
            // Installing the shared cell cleared the query; restoring it must also hide the
            // placeholder and show the clear button.
            nativeSearchField.stringValue = fixture.query
            (nativeSearchField as? LauncherNativeSearchField)?.noteQueryChanged()
        } else {
            searchField.font = descriptor.searchMetrics.font
        }
        searchField.textColor = descriptor.searchTextColor
        // LauncherNativeSearchFieldStyle configures a live field by default. Restore the
        // preview's explicit interaction contract after applying that shared native style.
        searchField.isEditable = isInteractive
        searchField.isSelectable = isInteractive
        searchField.focusRingType = isInteractive ? .default : .none
        searchField.delegate = isInteractive ? self : nil
        searchField.setAccessibilityLabel("Preview Search")
        searchField.setAccessibilityHelp(
            isInteractive
                ? "Filters safe fixture results. Return does not execute preview items."
                : "Fixture query"
        )
        content.addSubview(searchField)

        let searchChrome: NSView = searchField
        let hasResults = !displayedResults.isEmpty
        let searchTrailingInset = descriptor.searchHorizontalInset
        var constraints = [
            searchChrome.trailingAnchor.constraint(
                equalTo: content.trailingAnchor,
                constant: -searchTrailingInset
            ),
            searchChrome.centerYAnchor.constraint(
                equalTo: content.topAnchor,
                constant: descriptor.searchCenterY
            ),
            searchChrome.heightAnchor.constraint(
                equalToConstant:
                    descriptor.searchHeight - descriptor.searchControlVerticalInset * 2
            ),
        ]

        constraints.append(searchChrome.leadingAnchor.constraint(
            equalTo: content.leadingAnchor,
            constant: descriptor.searchLeadingInset
        ))

        let column = NSTableColumn(identifier: .init("preview-result"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowSizeStyle = .custom
        tableView.usesAutomaticRowHeights = false
        tableView.rowHeight = descriptor.rowHeight
        tableView.intercellSpacing = NSSize(width: 0, height: descriptor.rowSpacing)
        tableView.style = descriptor.resultTableStyle
        tableView.selectionHighlightStyle = .none
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.allowsEmptySelection = true
        tableView.setAccessibilityLabel("Preview results")

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.isHidden = !hasResults
        content.addSubview(scrollView)
        categoryBar.isInteractive = false
        categoryBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(categoryBar)
        categoryBar.configure(categoryChips, theme: descriptor)
        categoryBar.isHidden = categoryChips.isEmpty
        let resultsChrome: NSView = scrollView
        let resultInsets = descriptor.resultVerticalInsets(resultCount: displayedResults.count)
        let resultsTop = resultsChrome.topAnchor.constraint(
            equalTo: content.topAnchor,
            constant: descriptor.resultsTopOffset(
                resultCount: displayedResults.count, showsCategoryRow: !categoryChips.isEmpty))
        let resultsBottom = resultsChrome.bottomAnchor.constraint(
            equalTo: content.bottomAnchor, constant: -resultInsets.bottom)
        resultsTopConstraint = resultsTop
        resultsBottomConstraint = resultsBottom
        constraints += [
            categoryBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            categoryBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            categoryBar.topAnchor.constraint(equalTo: content.topAnchor, constant: descriptor.searchHeight),
            categoryBar.heightAnchor.constraint(equalToConstant: LauncherLiquidGlassMetrics.categoryRowHeight),
            resultsChrome.leadingAnchor.constraint(
                equalTo: content.leadingAnchor,
                constant: descriptor.resultHorizontalInset
            ),
            resultsTop,
            resultsBottom,
        ]

        constraints.append(resultsChrome.trailingAnchor.constraint(
            equalTo: content.trailingAnchor,
            constant: -descriptor.resultHorizontalInset
        ))
        if descriptor.showsHeaderSeparator {
            headerSeparator.translatesAutoresizingMaskIntoConstraints = false
            headerSeparator.color = descriptor.headerSeparatorColor
            headerSeparator.lineThickness = descriptor.headerSeparatorThickness
            headerSeparator.angleDegrees = descriptor.headerSeparatorAngleDegrees
            headerSeparator.isHidden = !descriptor.shouldShowHeaderSeparator(
                hasResults: hasResults,
                selectedRow: selectedRow
            )
            content.addSubview(headerSeparator)
            constraints += [
                headerSeparator.leadingAnchor.constraint(
                    equalTo: content.leadingAnchor,
                    constant: descriptor.headerSeparatorLeadingInset
                ),
                headerSeparator.trailingAnchor.constraint(
                    equalTo: content.trailingAnchor,
                    constant: -descriptor.headerSeparatorTrailingInset
                ),
                headerSeparator.topAnchor.constraint(
                    equalTo: content.topAnchor,
                    constant: descriptor.headerSeparatorTopInset
                ),
                headerSeparator.heightAnchor.constraint(
                    equalToConstant: descriptor.headerSeparatorLayoutHeight
                ),
            ]
        }

        NSLayoutConstraint.activate(constraints)
        updateSurfaceGeometry()
        applyInkBlend()
        tableView.reloadData()
        if selectedRow >= 0 {
            tableView.selectRowIndexes(IndexSet(integer: selectedRow), byExtendingSelection: false)
        }
        layoutSubtreeIfNeeded()
        layoutTableDocument()
    }

    private func applyInkBlend() {
        if let nativeSearchField = searchField as? LauncherNativeSearchField {
            nativeSearchField.setInkBlend(
                field: descriptor.searchFieldInkBlend,
                accessories: descriptor.searchAccessoryInkBlend,
                accessoryCeiling: descriptor.searchAccessoryInkCeiling
            )
            nativeSearchField.setCompletionInk(descriptor.searchCompletionInk)
        }
        LauncherInkBlend.apply(descriptor.headerSeparatorInkBlend, to: headerSeparator)
        updateSearchFieldResult()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard isInteractive else { return }
        updateInteractiveResults()
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        (searchField as? LauncherNativeSearchField)?.configureCurrentFieldEditor()
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        guard isInteractive else { return false }
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            _ = moveInteractiveSelection(up: true)
            return true
        case #selector(NSResponder.moveDown(_:)):
            _ = moveInteractiveSelection(up: false)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Deliberately consume Return. This view has no coordinator/executor callback and
            // therefore cannot launch an app, run an action, or write learned usage.
            return true
        default:
            return false
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard isInteractive, tableView.selectedRow >= 0 else { return }
        selectedRow = tableView.selectedRow
        refreshRows()
        updateHeaderSeparatorVisibility()
        updateSearchFieldResult()
        layoutTableDocument()
    }

    private func layoutTableDocument() {
        guard scrollView.frame.width > 0 else { return }
        let height = descriptor.resultsDocumentHeight(resultCount: displayedResults.count)
        let size = scrollView.contentSize
        tableView.frame = NSRect(
            x: 0,
            y: 0,
            width: max(0, size.width),
            height: height
        )
    }

    private func updateInteractiveResults() {
        displayedResults = descriptor.design == .liquidGlass
            && !LauncherSearchFieldAccessoryPolicy.hasVisibleQuery(searchField.stringValue)
            ? [] : LauncherPreviewInteraction.results(matching: searchField.stringValue, in: fixture)
        let hasResults = !displayedResults.isEmpty
        scrollView.isHidden = !hasResults
        categoryBar.configure(categoryChips, theme: descriptor)
        categoryBar.isHidden = categoryChips.isEmpty
        selectedRow = LauncherSelection.preferredRow(preservingEntryID: nil, in: displayedResults) ?? -1
        updateHeaderSeparatorVisibility()
        tableView.reloadData()
        if selectedRow >= 0 {
            tableView.selectRowIndexes(IndexSet(integer: selectedRow), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
        refreshRows()
        updateSearchFieldResult()
        updateSurfaceGeometry()
        needsLayout = true
        layoutSubtreeIfNeeded()
        layoutTableDocument()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func updateHeaderSeparatorVisibility() {
        headerSeparator.isHidden = !descriptor.shouldShowHeaderSeparator(
            hasResults: !displayedResults.isEmpty,
            selectedRow: selectedRow
        )
    }

    private func refreshRows() {
        guard tableView.numberOfColumns > 0 else { return }
        for row in displayedResults.indices {
            (tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ResultRowView)?
                .setSelected(row == selectedRow)
        }
    }

}
