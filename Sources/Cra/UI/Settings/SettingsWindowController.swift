import AppKit
import SwiftUI

/// Callbacks the panes hand back to the app.
struct SettingsActions {
    var importData: () -> Void = {}
    var rebuildArcProfiles: () -> Void = {}
    var openURL: (String) -> Void = { _ in }
    /// A page in a space on that profile (nil is Default), e.g. its chrome://settings/languages.
    var openProfilePage: (String, UUID?) -> Void = { _, _ in }
    var exportDiagnostics: () -> Void = {}
    var newProfile: () -> Void = {}
    /// Advanced ▸ Reset Translated-site Prompts (Arc): the translate choices of every profile are forgotten.
    var resetTranslatedSitePrompts: () -> Void = {}
    /// Shortcuts ▸ Learn the Essential Shortcuts: the floating card of the basics (Help ▸ Essential Keyboard Shortcuts).
    var essentialShortcuts: () -> Void = {}
    /// Advanced ▸ About: a click on the version copies it for a bug report (GitHub #461).
    var copyVersion: () -> Void = {}
}

extension SettingsTab {
    /// The system symbols in the Settings toolbar and the fallbacks for its custom artwork.
    var symbol: String {
        switch self {
        // Arc's Account glyph, the person on a card beside an @ (macOS 13+); a plain person card before it.
        case .sync:
            return NSImage(systemSymbolName: "person.crop.square.filled.and.at.rectangle", accessibilityDescription: nil) != nil
                ? "person.crop.square.filled.and.at.rectangle" : "person.crop.square"
        case .general: return "gearshape"
        case .profiles: return "person"
        // macOS 15.1 added Apple's mark; before it, sparkles.
        case .max: return NSImage(systemSymbolName: "apple.intelligence", accessibilityDescription: nil) != nil ? "apple.intelligence" : "sparkles"
        case .links: return "macwindow.on.rectangle"
        case .shortcuts: return "keyboard"
        case .icon: return "app.dashed"
        case .advanced: return "slider.horizontal.3"
        case .privacy: return "hand.raised"
        case .extensions: return "puzzlepiece.extension"
        case .additional: return "gearshape"
        }
    }
}

/// The tab Settings is on. Arc's window shows its tabs in a toolbar and switches between them at once.
@MainActor
@Observable
final class SettingsNavigation {
    private(set) var tab: SettingsTab = .first
    /// The window is on screen: panes that refresh (Performance) stop while it is closed or covered.
    var isOpen = false
    /// Counts each time Settings is brought up: panes showing what changed elsewhere (a profile's
    /// languages, set on Chromium's page) read it again.
    private(set) var shown = 0
    func didShow() { shown += 1 }

    func show(_ t: SettingsTab) {
        if t != .max { showChatGPT = 0 }
        tab = t
    }

    /// The action Shortcuts opens on: Use Both's toast's "Edit the shortcut" (#374).
    var shortcut: String?
    var profileSelection: UUID?
    var maxProfile: UUID?
    var showChatGPT = 0
}

/// Arc's Settings window: 684 × 650, fixed, close button only, the tab's name as its title and a toolbar of tabs
/// 32 pt down (measured on Arc 1.172.2, 11 and 12 Nov 2026, GitHub #372). It opens on the first tab every time, in
/// the same place, and a tab switch is instant. The tabs are drawn by the content view under a transparent title
/// bar: macOS 26 would wrap toolbar items in a glass capsule that Arc's don't have.
@MainActor
final class SettingsWindowController: NSWindowController {
    private let nav = SettingsNavigation()
    private let toast = ShinyToast()

    /// Cra's one toast, over the top right of the pane below the tabs, as a browser window shows it over the page.
    func showToast(_ text: String, colors: ShinyToast.Colors) {
        guard let window, let content = window.contentView else { return }
        var pane = content.convert(content.bounds, to: nil)
        pane.size.height -= SettingsMetrics.tabBarTop + SettingsMetrics.tabBarHeight
        toast.show(text, page: pane, in: window, colors: colors)
    }

    func show(_ tab: SettingsTab) { nav.show(tab) }
    func showProfiles(_ profile: UUID?) {
        nav.profileSelection = profile
        nav.show(.profiles)
    }
    func showChatGPT(profile: UUID?) {
        nav.maxProfile = profile
        nav.showChatGPT += 1
        nav.show(.max)
    }
    /// Shortcuts with `action` chosen.
    func showShortcut(_ action: String) {
        nav.shortcut = action
        nav.show(.shortcuts)
    }
    var debugPane: String { nav.tab.rawValue }
    func didShow() { nav.didShow() }
    /// Arc opens Settings on its first tab each time it is opened, not on the one used last.
    func showFirstTabIfClosed(profile: UUID?) {
        if window?.isVisible != true {
            nav.maxProfile = profile
            nav.profileSelection = profile
            nav.show(.first)
        }
    }

    init(store: SidebarStore, bindings: KeyBindingRegistry, actions: SettingsActions) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsMetrics.windowSize),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = SettingsTab.first.title(fullName: NSFullUserName())
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.backgroundColor = SettingsPalette.window
        // Opened from a full-screen window, Settings comes over it on that window's Space, as Arc's and Safari's
        // do, instead of macOS swiping back to a Desktop to show it; one shown before follows to the active Space (#431).
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        let root = SettingsRoot(nav: nav, actions: actions) { [weak window] tab in window?.title = tab.title(fullName: NSFullUserName()) }
            .environment(store).environment(bindings)
        let host = SettingsHostingController(rootView: root)
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(SettingsMetrics.windowSize)
        window.centerOnTestScreen()
        // On screen: shown and not entirely covered (the window needn't be key).
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [nav] note in
                MainActor.assumeIsolated {
                    guard let w = note.object as? NSWindow else { return }
                    let open = note.name != NSWindow.willCloseNotification && w.occlusionState.contains(.visible)
                    if nav.isOpen != open { nav.isOpen = open }
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

private final class SettingsHostingController<Content: View>: NSHostingController<Content> {
    override func viewDidLayout() {
        super.viewDidLayout()
        // The 684 pt illustrations and 556 pt cards use the whole pane, including on
        // a Mac configured to show scrollbars all the time.
        func overlayScrollers(in view: NSView) {
            if let scroll = view as? NSScrollView, scroll.scrollerStyle != .overlay {
                scroll.scrollerStyle = .overlay
            }
            for child in view.subviews { overlayScrollers(in: child) }
        }
        overlayScrollers(in: view)
    }
}

/// The tabs over the pane of the chosen one.
struct SettingsRoot: View {
    let nav: SettingsNavigation
    let actions: SettingsActions
    let titleChanged: (SettingsTab) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            SettingsTabBar(nav: nav)
                .padding(.top, SettingsMetrics.tabBarTop)
                .frame(height: SettingsMetrics.tabBarTop + SettingsMetrics.tabBarHeight, alignment: .top)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color(nsColor: SettingsPalette.tabLine)).frame(height: 1)
                }
            pane
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // Scroll views can draw into the ignored titlebar safe area. Keep every
                // pane inside its viewport below the tabs.
                .clipped()
        }
        .background(Color.settingsWindow)
        // Arc's title, the tab's name, centred and dimmed in the title bar (the system's would sit beside the buttons).
        .overlay(alignment: .top) {
            Text(nav.tab.title(fullName: NSFullUserName())).font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(white: scheme == .dark ? 163 / 255 : 89 / 255))
                .frame(height: 30)
                .allowsHitTesting(false)
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: nav.tab) { _, tab in titleChanged(tab) }
    }

    @ViewBuilder private var pane: some View {
        switch nav.tab {
        case .sync: MemberPane()
        case .general: GeneralPane(nav: nav, actions: actions)
        case .profiles: ProfilesPane(nav: nav, actions: actions)
        case .max: MaxPane(nav: nav)
        case .links: LinksPane()
        case .shortcuts: ShortcutsPane(nav: nav, actions: actions)
        case .icon: IconPane()
        case .advanced: AdvancedPane(actions: actions, nav: nav)
        case .additional:
            SettingsCardPane {
                SettingsCard {
                    SettingsCardRow { Text("Privacy") } trailing: { Button("Privacy Settings…") { nav.show(.privacy) } }
                    SettingsCardDivider()
                    SettingsCardRow { Text("Extensions") } trailing: { Button("Extension Settings…") { nav.show(.extensions) } }
                }
                DisclosureGroup("More app icons") {
                    IconPane(additional: true).settingsNested()
                }
                .padding(.top, 14)
                AdditionalProfileSettings(nav: nav, actions: actions).padding(.top, 14)
                SystemIntegrationSettings()
                TabsPane().settingsNested().padding(.top, 20)
                AdditionalLinkSettings()
                AdditionalBrowserSettings(actions: actions)
                SettingsHeader("Performance").padding(.top, 20)
                PerformancePane(nav: nav, actions: actions).settingsNested()
            }
        case .privacy: PrivacyPane(actions: actions)
        case .extensions: ExtensionsPane(actions: actions)
        }
    }
}

/// Arc's tab buttons: the glyph over the name, 55 pt wide at least, the chosen one on a rounded pill with its
/// glyph and name in blue (dark: a navy pill with a hairline; light: a white one with a soft shadow).
struct SettingsTabBar: View {
    let nav: SettingsNavigation

    var body: some View {
        HStack(spacing: 1) {
            ForEach(SettingsTab.toolbar) { tab in
                SettingsTabButton(tab: tab, selected: nav.tab.toolbarTab == tab) { nav.show(tab) }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var tabWidth: CGFloat {
        switch tab {
        case .shortcuts: return 63
        case .advanced: return 64
        default: return SettingsMetrics.tabMinWidth
        }
    }

    private var iconColor: Color {
        if selected { return Color(hex: "#007AFF") }
        return scheme == .dark ? Color(white: 163 / 255) : .secondary
    }

    private var labelColor: Color {
        guard scheme == .dark else { return selected ? Color(hex: "#0070F5") : Color.black.opacity(0.55) }
        return selected ? Color(hex: "#0E87FF") : Color(hex: "#929393")
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Group {
                    switch tab {
                    case .max where SettingsArtwork.maxIcon != nil, .icon where SettingsArtwork.arcIcon != nil:
                        if let icon = tab == .max ? SettingsArtwork.maxIcon : SettingsArtwork.arcIcon {
                            Image(nsImage: icon).renderingMode(.template).resizable().scaledToFit()
                                .frame(width: tab == .icon ? 22 : 24, height: 24)
                                .scaleEffect(x: tab == .icon ? 0.985 : 0.975, y: tab == .icon ? 0.96 : 0.975)
                                .offset(x: 0.5, y: tab == .icon ? 0.3 : 0)
                        }
                    default:
                        Image(systemName: tab.symbol).font(.system(size: 18, weight: .medium))
                    }
                }
                .frame(height: 24)
                .foregroundStyle(iconColor)
                let title = Text(tab.title(fullName: NSFullUserName()))
                    .font(.system(size: 11))
                    .multilineTextAlignment(.center)
                Group {
                    if scheme == .dark && !selected {
                        // Arc tints the rendered label. Drawing grey text directly thins its edges.
                        title.foregroundStyle(.white).drawingGroup().colorMultiply(labelColor)
                    } else {
                        title.foregroundStyle(labelColor)
                    }
                }
                .offset(x: tab == .sync ? 0 : 0.5)
            }
            .offset(y: -0.5)
            .padding(.horizontal, 4)
            .frame(minWidth: tabWidth, minHeight: SettingsMetrics.tabPillHeight)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
                        .fill(Color(nsColor: SettingsPalette.selectedTab))
                        .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
                            .strokeBorder(Color(nsColor: SettingsPalette.selectedTabBorder), lineWidth: 1))
                        .overlay {
                            if scheme == .dark {
                                RoundedRectangle(cornerRadius: SettingsMetrics.tabCorner, style: .continuous)
                                    .strokeBorder(Color(white: 75 / 255), lineWidth: 0.5)
                            }
                        }
                        .shadow(color: .black.opacity(scheme == .light ? 0.075 : 0), radius: 12, y: 3)
                        .offset(x: 0.5)
                }
            }
            .frame(height: SettingsMetrics.tabBarHeight, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title(fullName: NSFullUserName()))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
