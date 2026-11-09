@preconcurrency import AppKit
import SwiftUI

struct BroccoliSettingsSceneRoot: View {
    @ObservedObject var appDelegate: AppDelegate

    var body: some View {
        if let context = appDelegate.settingsContext {
            BroccoliSettingsShellView(context: context)
        } else {
            ProgressView()
                .frame(
                    width: SettingsWindowGeometry.initialContentSize.width,
                    height: SettingsWindowGeometry.initialContentSize.height
                )
        }
    }
}

private struct BroccoliSettingsShellView: View {
    let context: BroccoliSettingsContext
    private var shell: SettingsShellModel { context.shell }

    var body: some View {
        BroccoliSettingsNativeSearchSplitView(
            context: context,
            shell: shell
        )
    }
}

private struct BroccoliSettingsNativeSearchSplitView: View {
    let context: BroccoliSettingsContext
    @Bindable var shell: SettingsShellModel
    @FocusState private var isSidebarFocused: Bool

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SettingsNativeSearchSidebarView(
                shell: shell,
                sidebarFocus: $isSidebarFocused,
                onSelectionChanged: { isSidebarFocused = true }
            )
                .frame(width: SettingsShellLayout.sidebarWidth)
                .navigationSplitViewColumnWidth(
                    min: SettingsShellLayout.sidebarWidth,
                    ideal: SettingsShellLayout.sidebarWidth,
                    max: SettingsShellLayout.sidebarWidth
                )
                .toolbar(removing: .sidebarToggle)
        } detail: {
            BroccoliSettingsDetailView(
                context: context,
                shell: shell
            )
        }
        .navigationSplitViewStyle(.balanced)
        // Keyboard focus and the native row's active selection appearance are separate.
        .defaultFocus($isSidebarFocused, true)
        .background(NativeSettingsNativeWindowConfigurator(
            onWindowAttached: context.onWindowAttached
        ))
        .frame(
            width: SettingsWindowGeometry.initialContentSize.width,
            height: SettingsWindowGeometry.initialContentSize.height
        )
    }
}

struct SettingsNativeSearchSidebarView: View {
    @Bindable var shell: SettingsShellModel
    let sidebarFocus: FocusState<Bool>.Binding
    let onSelectionChanged: () -> Void

    var body: some View {
        SettingsSidebarList(
            shell: shell,
            sidebarFocus: sidebarFocus,
            onSelectionChanged: onSelectionChanged
        )
            .searchable(
                text: $shell.searchQuery,
                isPresented: $shell.isSearchPresented,
                placement: .sidebar,
                prompt: Text("Search")
            )
            .background(SettingsNativeSearchFieldConfigurator(shell: shell))
            .onSubmit(of: .search) { shell.openSelectedSearchResult() }
            .onKeyPress(keys: [.upArrow, .downArrow, .return, KeyEquivalent("\u{3}")]) { press in
                guard shell.isSearching else { return .ignored }
                if press.key == .upArrow || press.key == .downArrow {
                    shell.moveSearchSelection(by: press.key == .downArrow ? 1 : -1)
                } else {
                    shell.openSelectedSearchResult()
                }
                return .handled
            }
            .onExitCommand { shell.dismissSearch() }
    }
}

private struct SettingsNativeSearchFieldConfigurator: NSViewRepresentable {
    let shell: SettingsShellModel

    func makeNSView(context: Context) -> SettingsNativeSearchFieldConfigurationView {
        let view = SettingsNativeSearchFieldConfigurationView()
        view.shell = shell
        return view
    }

    func updateNSView(
        _ nsView: SettingsNativeSearchFieldConfigurationView,
        context: Context
    ) {
        nsView.shell = shell
        nsView.configureSearchFieldIfAvailable()
    }
}

@MainActor
final class SettingsNativeSearchFieldConfigurationView: NSView, NSSearchFieldDelegate {
    var shell: SettingsShellModel?
    private weak var boundSearchField: NSSearchField?
    private var submitMonitor: Any?

    func bind(_ field: NSSearchField) {
        if boundSearchField !== field {
            NotificationCenter.default.removeObserver(self, name: NSControl.textDidBeginEditingNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSControl.textDidChangeNotification, object: nil)
            boundSearchField = field
            if submitMonitor == nil {
                // SwiftUI's native SearchTextView consumes keypad Enter before the
                // control delegate sees insertNewline. Keep both physical keys on the
                // same submit path, scoped strictly to this field's editing session.
                submitMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    let handled = MainActor.assumeIsolated {
                        guard let self, let field = self.boundSearchField,
                              event.keyCode == 36 || event.keyCode == 76,
                              event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                              event.window === field.window,
                              let editor = field.currentEditor() as? NSTextView,
                              field.window?.firstResponder === editor, !editor.hasMarkedText(),
                              self.shell?.isSearching == true else { return false }
                        self.submitSearch(field)
                        return true
                    }
                    return handled ? nil : event
                }
            }
            for name in [NSControl.textDidBeginEditingNotification, NSControl.textDidChangeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(nativeEditingChanged(_:)), name: name, object: field)
            }
        }
        // SwiftUI still owns the native sidebar field and its placement. AppKit delivers
        // editing commands here, including Clear, which does not submit a SwiftUI search.
        if field.delegate !== self { field.delegate = self }
        if field.target !== self || field.action != #selector(searchFieldAction(_:)) {
            field.target = self
            field.action = #selector(searchFieldAction(_:))
        }
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
    }

    @objc private func nativeEditingChanged(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        // SwiftUI reinstalls its coordinator when editing begins. Rebind after that
        // native notification so field-editor commands reach the same model too.
        bind(field)
        synchronizeQuery(field)
    }

    @objc func searchFieldAction(_ sender: NSSearchField) {
        synchronizeQuery(sender)
        if let event = NSApp?.currentEvent, event.type == .keyDown,
           event.keyCode == 36 || event.keyCode == 76 {
            submitSearch(sender)
        }
    }

    isolated deinit {
        NotificationCenter.default.removeObserver(self)
        if let submitMonitor { NSEvent.removeMonitor(submitMonitor) }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        synchronizeQuery(field)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField,
              (notification.userInfo?["NSTextMovement"] as? NSNumber)?.intValue == NSReturnTextMovement else { return }
        submitSearch(field)
    }

    private func submitSearch(_ field: NSSearchField) {
        synchronizeQuery(field)
        shell?.openSelectedSearchResult()
    }

    private func synchronizeQuery(_ field: NSSearchField) {
        guard let shell, shell.searchQuery != field.stringValue else { return }
        shell.searchQuery = field.stringValue
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let shell, let field = control as? NSSearchField else { return false }
        synchronizeQuery(field)
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
             #selector(NSResponder.insertLineBreak(_:)):
            guard shell.isSearching else { return false }
            submitSearch(field)
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard shell.isSearching else { return false }
            shell.moveSearchSelection(by: selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
        case #selector(NSResponder.cancelOperation(_:)):
            guard shell.isSearching else { return false }
            shell.dismissSearch()
            field.stringValue = shell.searchQuery
        default:
            return false
        }
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureSearchFieldIfAvailable()
        DispatchQueue.main.async { [weak self] in
            self?.configureSearchFieldIfAvailable()
        }
    }

    override func layout() {
        super.layout()
        configureSearchFieldIfAvailable()
    }

    func configureSearchFieldIfAvailable() {
        guard let contentView = window?.contentView,
              let searchField = SettingsNativeSearchFieldAppearance.searchField(in: contentView.superview ?? contentView) else {
            return
        }
        SettingsNativeSearchFieldAppearance.apply(to: searchField)
        bind(searchField)
    }
}

@MainActor
enum SettingsNativeSearchFieldAppearance {
    static func apply(to searchField: NSSearchField) {
        guard searchField.controlSize != SettingsShellLayout.searchFieldControlSize
                || searchField.font?.pointSize != SettingsShellLayout.searchFieldFontSize else {
            return
        }
        searchField.controlSize = SettingsShellLayout.searchFieldControlSize
        searchField.font = .systemFont(ofSize: SettingsShellLayout.searchFieldFontSize)
        searchField.invalidateIntrinsicContentSize()
        searchField.superview?.invalidateIntrinsicContentSize()
        searchField.superview?.needsLayout = true
    }

    static func searchField(in view: NSView) -> NSSearchField? {
        if let searchField = view as? NSSearchField,
           !(searchField is LauncherNativeSearchField) {
            return searchField
        }
        for subview in view.subviews {
            if let searchField = searchField(in: subview) {
                return searchField
            }
        }
        return nil
    }
}

private struct SettingsSidebarList: View {
    let shell: SettingsShellModel
    let sidebarFocus: FocusState<Bool>.Binding
    let onSelectionChanged: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            // Preserve this List and its native searchable owner across query changes.
            List(selection: sidebarSelection) {
                if shell.isSearching {
                    SettingsSearchResultsView(shell: shell)
                } else {
                    ForEach(PreferencesSection.allCases) { section in
                        Label {
                            Text(section.title)
                        } icon: {
                            SettingsSidebarSymbol(
                                symbol: section.symbol,
                                isSelected: shell.sidebarSelection == section
                            )
                            .frame(width: SettingsShellLayout.sidebarIconCanvasSize,
                                   height: SettingsShellLayout.sidebarIconCanvasSize)
                            .padding(.trailing, SettingsShellLayout.sidebarIconTrailingPadding)
                        }
                        .font(.system(size: SettingsShellLayout.sidebarLabelFontSize, weight: .medium))
                        .frame(height: SettingsShellLayout.sidebarRowContentHeight)
                        .tag("section:" + section.rawValue)
                    }
                }
            }
            .listStyle(.sidebar)
            .focused(sidebarFocus)
            .scrollContentBackground(.hidden)
            .accessibilityLabel(shell.isSearching ? "Matching Settings" : "Settings Sections")
            .onKeyPress(.return) {
                guard shell.isSearching else { return .ignored }
                shell.openSelectedSearchResult()
                return .handled
            }
            .onChange(of: shell.selectedSearchResultID) { _, selected in
                if shell.isSearching, let selected {
                    DispatchQueue.main.async {
                        guard shell.isSearching, shell.selectedSearchResultID == selected else { return }
                        proxy.scrollTo(selected)
                    }
                }
            }
        }
    }

    private var sidebarSelection: Binding<String?> {
        Binding(
            get: {
                shell.isSearching ? shell.selectedSearchResultID
                    : shell.sidebarSelection.map { "section:" + $0.rawValue }
            },
            set: { id in
                guard let id else { return }
                if shell.isSearching {
                    guard let result = shell.searchResults.first(where: { $0.id == id }) else { return }
                    shell.selectedSearchResultID = result.id
                } else if id.hasPrefix("section:"),
                          let section = PreferencesSection(rawValue: String(id.dropFirst(8))) {
                    shell.selectSection(section)
                    onSelectionChanged()
                }
            }
        )
    }
}

enum SettingsSidebarSymbolImage {
    static func image(symbol: String, isSelected: Bool, windowIsKey: Bool) -> NSImage {
        let canvas = SettingsShellLayout.sidebarIconCanvasSize
        let configuration = NSImage.SymbolConfiguration(
            pointSize: SettingsShellLayout.sidebarLabelFontSize,
            weight: .medium
        )
        guard let symbolImage = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else {
            return NSImage(size: NSSize(width: canvas, height: canvas))
        }
        let color: NSColor = if isSelected {
            windowIsKey ? .white : .labelColor
        } else {
            .controlAccentColor
        }
        let image = NSImage(size: NSSize(width: canvas, height: canvas), flipped: false) { rect in
            let fitted = symbolImage.size
            let destination = NSRect(
                x: (rect.width - fitted.width) / 2,
                y: (rect.height - fitted.height) / 2,
                width: fitted.width,
                height: fitted.height
            )
            let drawn = symbolImage.copy() as? NSImage ?? symbolImage
            drawn.isTemplate = true
            drawn.draw(in: destination, from: .zero, operation: .sourceOver, fraction: 1)
            color.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct SettingsSidebarSymbol: NSViewRepresentable {
    let symbol: String
    let isSelected: Bool

    func makeNSView(context: Context) -> SettingsSidebarSymbolView {
        let view = SettingsSidebarSymbolView()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: SettingsSidebarSymbolView, context: Context) {
        view.symbol = symbol
        view.isSelected = isSelected
    }
}

final class SettingsSidebarSymbolView: NSImageView {
    var symbol = "" {
        didSet {
            guard symbol != oldValue else { return }
            renderedKey = nil
            needsDisplay = true
        }
    }
    var isSelected = false {
        didSet {
            guard isSelected != oldValue else { return }
            renderedKey = nil
            needsDisplay = true
        }
    }
    private var renderedKey: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        imageScaling = .scaleNone
        imageAlignment = .alignCenter
    }

    required init?(coder: NSCoder) { nil }

    override var allowsVibrancy: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(windowActivityChanged), name: name, object: window
                )
            }
        }
        refreshWindowAppearance()
    }

    override func layout() {
        super.layout()
        updateSelectionEmphasis()
    }

    @objc private func windowActivityChanged(_ notification: Notification) {
        refreshWindowAppearance()
    }

    private func refreshWindowAppearance() {
        renderedKey = nil
        needsDisplay = true
        updateSelectionEmphasis()
    }

    private func updateSelectionEmphasis() {
        // SwiftUI can create the initially selected native row without emphasis, even in
        // a key Settings window. Keep AppKit's own source-list drawing in sync with the
        // window, including rows materialized after attachment. Never move input focus.
        var ancestor = superview
        while let view = ancestor {
            if let row = view as? NSTableRowView {
                let emphasized = window?.isKeyWindow == true
                if row.isEmphasized != emphasized {
                    row.isEmphasized = emphasized
                    row.needsDisplay = true
                }
                return
            }
            ancestor = view.superview
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        renderedKey = nil
        needsDisplay = true
    }

    override func viewWillDraw() {
        redrawIfNeeded()
        super.viewWillDraw()
    }

    private func redrawIfNeeded() {
        updateSelectionEmphasis()
        let windowIsKey = window?.isKeyWindow ?? false
        let key = "\(symbol)|\(isSelected)|\(windowIsKey)|\(effectiveAppearance.name.rawValue)"
        image?.isTemplate = false
        cell?.backgroundStyle = .normal
        contentTintColor = nil
        guard key != renderedKey else { return }
        renderedKey = key
        effectiveAppearance.performAsCurrentDrawingAppearance {
            image = SettingsSidebarSymbolImage.image(
                symbol: symbol,
                isSelected: isSelected,
                windowIsKey: windowIsKey
            )
        }
        image?.isTemplate = false
    }
}

private struct BroccoliSettingsDetailView: View {
    let context: BroccoliSettingsContext
    let shell: SettingsShellModel

    var body: some View {
        detail
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button(action: shell.goBack) {
                        Image(systemName: "chevron.backward")
                    }
                    .help("Back")
                    .accessibilityLabel("Back")
                    .disabled(!shell.canGoBack)
                    .keyboardShortcut("[", modifiers: .command)

                    Button(action: shell.goForward) {
                        Image(systemName: "chevron.forward")
                    }
                    .help("Forward")
                    .accessibilityLabel("Forward")
                    .disabled(!shell.canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
                }
            }
    }

    @ViewBuilder private var detail: some View {
        SettingsDetailView(
            destination: shell.destination,
            revealTarget: shell.revealedSetting,
            context: context,
            onNavigate: shell.navigate
        )
    }
}
