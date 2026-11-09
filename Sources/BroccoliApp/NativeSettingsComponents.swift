import AppKit
import SwiftUI

/// Keeps short native lists compact, while retaining native scrolling and selection.
struct NativeSettingsFittedList<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let items: Data
    @Binding var selection: Data.Element.ID?
    @ViewBuilder let row: (Data.Element) -> Row
    @State private var rowHeights: [Data.Element.ID: CGFloat] = [:]

    private var height: CGFloat {
        guard !items.isEmpty else { return SettingsShellLayout.folderListEmptyHeight }
        // Start at the cap so native List can measure its visible rows. Long lists
        // stay capped even when their offscreen rows have not been measured yet.
        guard items.allSatisfy({ rowHeights[$0.id] != nil }) else {
            return SettingsShellLayout.folderListMaximumHeight
        }
        let rows = items.reduce(CGFloat.zero) { $0 + (rowHeights[$1.id] ?? 0) }
        return min(SettingsShellLayout.folderListMaximumHeight,
                   rows + CGFloat(items.count) * SettingsShellLayout.fittedListRowVerticalPadding * 2
                       + SettingsShellLayout.fittedListVerticalPadding * 2)
    }

    var body: some View {
        List(selection: $selection) {
            ForEach(items) { item in
                row(item)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: SettingsListRowHeights<Data.Element.ID>.self,
                                value: [item.id: geometry.size.height]
                            )
                        }
                    }
                    .listRowInsets(EdgeInsets(
                        top: SettingsShellLayout.fittedListRowVerticalPadding,
                        leading: SettingsShellLayout.rowHorizontalPadding,
                        bottom: SettingsShellLayout.fittedListRowVerticalPadding,
                        trailing: SettingsShellLayout.rowHorizontalPadding
                    ))
                    .tag(item.id)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .contentMargins(.vertical, SettingsShellLayout.fittedListVerticalPadding, for: .scrollContent)
        .frame(height: height)
        .onPreferenceChange(SettingsListRowHeights<Data.Element.ID>.self) { rowHeights = $0 }
    }
}

private struct SettingsListRowHeights<ID: Hashable>: PreferenceKey {
    static var defaultValue: [ID: CGFloat] { [:] }

    static func reduce(value: inout [ID: CGFloat], nextValue: () -> [ID: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// The reusable visual language shared by every Broccoli Settings pane.
///
/// These components intentionally mirror Cherry's Settings primitives while keeping all
/// Broccoli-specific settings state and behavior in its native SwiftUI Settings scene.
private struct NativeSettingsGroupedSurfaceModifier: ViewModifier {
    private static let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: Self.shape)
            .clipShape(Self.shape)
            .overlay {
                Self.shape
                    .strokeBorder(
                        Color(nsColor: .separatorColor).opacity(0.32),
                        lineWidth: 0.6
                    )
            }
    }
}

private struct NativeSettingsGlassButtonModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .buttonStyle(.glass)
                .buttonBorderShape(.roundedRectangle)
                .controlSize(.small)
        } else {
            content
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle)
                .controlSize(.small)
        }
    }
}

private struct NativeSettingsProminentGlassButtonModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.roundedRectangle)
                .controlSize(.small)
        } else {
            content
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle)
                .controlSize(.small)
        }
    }
}

extension View {
    func nativeSettingsGroupedSurface() -> some View {
        modifier(NativeSettingsGroupedSurfaceModifier())
    }

    func nativeSettingsGlassButtonStyle() -> some View {
        modifier(NativeSettingsGlassButtonModifier())
    }

    func nativeSettingsProminentGlassButtonStyle() -> some View {
        modifier(NativeSettingsProminentGlassButtonModifier())
    }
}

private struct SettingsSearchTargetKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var settingsSearchTarget: String? {
        get { self[SettingsSearchTargetKey.self] }
        set { self[SettingsSearchTargetKey.self] = newValue }
    }
}

struct NativeSettingsPane<Content: View>: View {
    let title: String
    let revealTarget: String?
    let content: Content

    init(
        title: String,
        revealTarget: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.revealTarget = revealTarget
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: SettingsShellLayout.paneVerticalSpacing) {
                    content
                }
                .padding(.horizontal, SettingsShellLayout.detailHorizontalPadding)
                .padding(.top, SettingsShellLayout.paneTopPadding)
                .padding(.bottom, SettingsShellLayout.paneBottomPadding)
                .frame(width: SettingsShellLayout.detailContentWidth, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
                .environment(\.settingsSearchTarget, revealTarget)
            }
            .onAppear {
                if let revealTarget { scroll.scrollTo(revealTarget, anchor: .center) }
            }
            .onChange(of: revealTarget) { _, target in
                if let target { scroll.scrollTo(target, anchor: .center) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle(title)
    }

}

struct NativeSettingsCard<Content: View>: View {
    let title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        if let title {
            VStack(alignment: .leading, spacing: SettingsShellLayout.sectionHeaderSpacing) {
                Text(title)
                    .font(.system(size: SettingsShellLayout.sectionHeaderFontSize, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
                    .accessibilityAddTraits(.isHeader)

                surface
            }
            .id(title)
        } else {
            surface
        }
    }

    private var surface: some View {
        VStack(alignment: .leading, spacing: 0) {
            dividedContent
        }
        .nativeSettingsGroupedSurface()
    }

    @ViewBuilder
    private var dividedContent: some View {
        if #available(macOS 26.0, *) {
            Group(subviews: content) { subviews in
                ForEach(subviews.indices, id: \.self) { index in
                    subviews[index]

                    if index < subviews.endIndex - 1 {
                        NativeSettingsDivider()
                    }
                }
            }
        } else {
            content
        }
    }
}

struct NativeSettingsRow<Accessory: View>: View {
    @Environment(\.settingsSearchTarget) private var searchTarget
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    let title: String
    let subtitle: String?
    let accessoryMinimumWidth: CGFloat
    let accessory: Accessory

    /// `symbol` and `symbolColor` remain accepted so the existing Broccoli panes can retain
    /// their semantic call sites. Cherry's cleaner row treatment deliberately omits leading
    /// glyphs; cards and sidebar items carry the visual hierarchy instead.
    init(
        symbol: String? = nil,
        symbolColor: Color? = nil,
        title: String,
        subtitle: String? = nil,
        accessoryMinimumWidth: CGFloat = 0,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.subtitle = subtitle
        self.accessoryMinimumWidth = accessoryMinimumWidth
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .center, spacing: SettingsShellLayout.rowAccessorySpacing) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)

                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            accessory
                .frame(minWidth: accessoryMinimumWidth, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
        .padding(.vertical, SettingsShellLayout.rowVerticalPadding)
        .contentShape(Rectangle())
        .background {
            if searchTarget == title {
                Color.accentColor.opacity(accessibilityContrast == .increased ? 0.18 : 0.08)
            }
        }
        .id(title)
    }
}

extension NativeSettingsRow where Accessory == EmptyView {
    init(
        symbol: String? = nil,
        symbolColor: Color? = nil,
        title: String,
        subtitle: String? = nil
    ) {
        self.init(
            symbol: symbol,
            symbolColor: symbolColor,
            title: title,
            subtitle: subtitle,
            accessoryMinimumWidth: 0
        ) { EmptyView() }
    }
}

struct NativeSettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 0.5)
            .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
    }
}

/// Applies Cherry's native Settings-scene chrome once per attached window. Ordinary SwiftUI
/// updates only refresh the window reference so split-view animations stay on the native path.
struct NativeSettingsNativeWindowConfigurator: NSViewRepresentable {
    let onWindowAttached: (NSWindow) -> Void

    func makeNSView(context: Context) -> NativeSettingsNativeWindowChromeView {
        let view = NativeSettingsNativeWindowChromeView()
        view.onWindowAttached = onWindowAttached
        return view
    }

    func updateNSView(
        _ nsView: NativeSettingsNativeWindowChromeView,
        context: Context
    ) {
        nsView.onWindowAttached = onWindowAttached
        nsView.reportAttachedWindow()
    }
}

@MainActor
final class NativeSettingsNativeWindowChromeView: NSView {
    var onWindowAttached: (NSWindow) -> Void = { _ in }
    private weak var attachedWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window !== attachedWindow else { return }
        if let attachedWindow {
            NotificationCenter.default.removeObserver(
                self,
                name: NSWindow.didBecomeKeyNotification,
                object: attachedWindow
            )
        }
        attachedWindow = window
        configureWindowChrome()
        // Reopening Settings reuses this window and view without moving the view again, so
        // report the window each time it becomes key as well.
        if let window {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidBecomeKey),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
        }
    }

    @objc private func windowDidBecomeKey(_ notification: Notification) {
        reportAttachedWindow()
    }

    override func layout() {
        super.layout()
        if let window { SettingsSidebarWidthPolicy.configure(in: window) }
    }

    private func configureWindowChrome() {
        guard let window else { return }
        // Bring Settings to the desktop that requested it when this window is reused.
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.titlebarSeparatorStyle = .none
        window.styleMask.insert(.fullSizeContentView)
        window.toolbarStyle = .unified
        SettingsSidebarWidthPolicy.configure(in: window)
        onWindowAttached(window)
        // The Settings split view keeps its sidebar permanently visible and removes SwiftUI's
        // generated sidebar item; navigation history owns the leading toolbar group instead.
    }

    func reportAttachedWindow() {
        guard let window else { return }
        SettingsSidebarWidthPolicy.configure(in: window)
        onWindowAttached(window)
    }

}

/// Public native constraints also cover a restored split that ignores SwiftUI's ideal width.
@MainActor
enum SettingsSidebarWidthPolicy {
    static func configure(in window: NSWindow) {
        if let controller = window.contentViewController { configure(in: controller) }
        // SwiftUI may host the split controller through a native view bridge rather
        // than exposing it as a child of the window's root hosting controller.
        if let content = window.contentView { configure(in: content) }
    }

    static func configure(in view: NSView) {
        if let split = view as? NSSplitView,
           let controller = split.delegate as? NSSplitViewController { configure(in: controller) }
        for subview in view.subviews { configure(in: subview) }
    }

    static func configure(in controller: NSViewController) {
        if let split = controller as? NSSplitViewController {
            for item in split.splitViewItems where item.behavior == .sidebar {
                if item.canCollapse { item.canCollapse = false }
                if item.minimumThickness != SettingsShellLayout.sidebarWidth {
                    item.minimumThickness = SettingsShellLayout.sidebarWidth
                }
                if item.maximumThickness != SettingsShellLayout.sidebarWidth {
                    item.maximumThickness = SettingsShellLayout.sidebarWidth
                }
            }
        }
        for child in controller.children { configure(in: child) }
    }
}
