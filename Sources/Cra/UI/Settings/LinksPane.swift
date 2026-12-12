import SwiftUI

/// Arc's Links tab (Arc 1.172.2, GitHub #372): a picture band, a line on Little Windows and the switches that open
/// one, a rule, a line on Peek and its switches, a rule, and "Choose where links open" with Air Traffic Control…. Cra
/// puts Air Traffic Control first, under the picture band.
/// Additional fork-specific controls live under Advanced. Every switch has
/// a picture of what it does, as the Tabs section's do (Victor, 30 Nov 2026; Pictures/LinksPictures.swift).
struct LinksPane: View {
    @Environment(SidebarStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var showsAirTrafficControl = false
    @State private var showsLinkHandlers = false
    @State private var showsApps = false

    var body: some View {
        @Bindable var store = store
        SettingsScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Image(nsImage: SettingsArtwork.linksHeader)
                    .resizable().frame(height: 135)
                    .opacity(0.85)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    SettingsBlurb("Little Arc is a smaller, simpler Arc window. It’s perfect for quick lookups and reading funny tweets your friends send you.")
                        .padding(.top, 24)
                    SettingsCard {
                        SettingsCardRow {
                            Text("Choose where links open inside Cra.").font(.system(size: 13))
                                .help(routesDetail)
                        } trailing: {
                            Button("Air Traffic Control…") { showsAirTrafficControl = true }
                        }
                        SettingsCardDivider()
                        // Not in Arc (GitHub #1103): the sites a profile let open email and other links.
                        SettingsPlainRow("Websites that open links",
                                         detail: "Sites like Gmail that you let open email and other links, instead of an app on your Mac.") {
                            Button("Websites…") { showsLinkHandlers = true }
                        }
                        SettingsCardDivider()
                        // Not in Arc (Discussion #470): sites installed with File ▸ Install Page as App….
                        SettingsPlainRow("Sites installed as apps",
                                         detail: "Each has its own window and Dock icon. Open or remove them here.") {
                            Button("Apps…") { showsApps = true }
                        }
                        SettingsCardDivider()
                        SettingsCardRow {
                            Text("Links to other sites in apps:").font(.system(size: 13))
                                .help("A link you click in an installed app to another site opens in Cra, through Air Traffic Control, or stays in the app’s window.")
                        } trailing: {
                            Picker("Links to other sites in apps", selection: $store.settings.appLinks) {
                                ForEach(WebAppLinkPolicy.allCases) { Text($0.label).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                        }
                        .settingsTextColumn()
                    }
                    .padding(.top, 20)

                    SettingsRule().padding(.top, 24)

                    SettingsBlurb("Little Window is a smaller, simpler window. It’s perfect for quick lookups and reading funny tweets your friends send you.")
                        .padding(.top, 24)
                    // Arc's Little Window switches, each with a picture of what it does (Victor, 30 Nov 2026).
                    SettingsFeatureCard {
                        // Arc: "Open Little Arc when I press ⌥⌘N in any app" (#195).
                        SettingsSwitchRow("Open Little Arc when I press \(shortcut) in any app",
                                          detail: "Wherever you are on your Mac, \(shortcut) opens a Little Window over it for a quick look.",
                                          isOn: $store.settings.littleWindowShortcutEverywhere) { SettingsArt.littleWindowShortcut }
                        SettingsCardDivider()
                        // With this switch off, ⌥⌘-click opens Split View.
                        SettingsSwitchLine("Open Little Arc when clicking on links with ⌥⌘ held", isOn: $store.settings.littleWindowOnOptionCommandClick)
                        SettingsCardDivider()
                        SettingsSwitchLine("Links from other apps open in Little Arc", isOn: $store.settings.openExternalLinksInLittleWindow)
                        SettingsCardDivider()
                        // Arc: "Archive Little Arcs after:" 1 hour, 6 hours (default), 12 hours.
                        SettingsCardRow { Text("Archive Little Arcs after:").font(.system(size: 13)) } trailing: {
                            SettingsChoiceMenu(title: "Archive Little Arcs after", displayValue: store.settings.littleWindowArchiveAfter.label,
                                               width: 149, selection: $store.settings.littleWindowArchiveAfter) {
                                ForEach(LittleWindowArchive.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .padding(.trailing, 25.5)
                        }
                        .settingsTextColumn()
                    }
                    .padding(.top, 24)

                    SettingsRule().padding(.top, 24)

                    SettingsBlurb("Peek is a way to preview a link without opening a new tab. It’s perfect for quickly looking at a link from an email, news article, or tweet.")
                        .padding(.top, 24)
                    SettingsFeatureCard {
                        SettingsSwitchRow("Open a Peek window when clicking on links with Shift held",
                                          detail: "A link you click with ⇧ held opens in a Peek over the page, to read and close again.",
                                          isOn: $store.settings.peekOnShiftClick) { SettingsArt.peekOnShiftClick }
                        SettingsCardDivider()
                        SettingsSwitchLine("Open a Peek window when clicking on links to other sites", isOn: $store.settings.peekLinksToOtherSites) {
                            if !store.settings.peekInEveryTab {
                                Text("Note: This only affects Favorites and Pinned tabs")
                                    .font(.system(size: 12).italic())
                                    .foregroundStyle(scheme == .dark ? Color.white.opacity(0.465) : Color.black.opacity(0.425))
                                    .padding(.top, 3)
                            }
                        }
                    }
                    .padding(.top, 24)

                    SettingsRule().padding(.top, 24)

                    SettingsCard {
                        SettingsCardRow {
                            Text("Choose where links open inside Arc.").font(.system(size: 13))
                                .help(routesDetail)
                        } trailing: {
                            Button("Air Traffic Control…") { showsAirTrafficControl = true }
                        }
                    }
                    .padding(.top, 20)
                }
                .foregroundStyle(Color(nsColor: SettingsPalette.rowText))
                .padding(.horizontal, SettingsMetrics.paneInset)
                .padding(.bottom, SettingsMetrics.paneBottom)
            }
        }
        .buttonStyle(SettingsActionButtonStyle())
        .scrollIndicators(.automatic)
        .sheet(isPresented: $showsAirTrafficControl) {
            AirTrafficControlView().environment(store)
        }
        .sheet(isPresented: $showsLinkHandlers) {
            LinkHandlersView().environment(store)
        }
        .sheet(isPresented: $showsApps) {
            InstalledAppsView().environment(store)
        }
        .onReceive(NotificationCenter.default.publisher(for: LinkHandlersView.show)) { _ in showsLinkHandlers = true }
    }

    private var shortcut: String { KeyBindingRegistry.shared.action("newLittleWindow")?.primary?.display ?? "⌥⌘N" }

    private var routesDetail: String {
        let lead = "Send links from other apps to the space you choose, by what their address contains."
        switch store.settings.linkRoutes.count {
        case 0: return lead
        case 1: return lead + " 1 route set."
        case let n: return lead + " \(n) routes set."
        }
    }
}

struct AdditionalLinkSettings: View {
    @Environment(SidebarStore.self) private var store
    @State private var showsRouteSpaces = false

    var body: some View {
        @Bindable var store = store
        DisclosureGroup("Additional link and tab settings") {
            VStack(alignment: .leading, spacing: 0) {
                SettingsCard {
                    SettingsCardRow {
                        Text("Choose a Space for Little Arc routes")
                    } trailing: {
                        Button("Air Traffic Control…") { showsRouteSpaces = true }
                    }
                    SettingsCardDivider()
                    // Not in Arc (GitHub #435): the toolbar floats over the page (ToolbarAutoHide.littleWindowFloats).
                    SettingsSwitchLine("Hide the Little Window toolbar until you need it", isOn: $store.settings.autoHideLittleWindowToolbar) {
                        Text("The page takes the toolbar’s room. Move the pointer to the top of the window and the toolbar slides in over the page. ⌘L still edits the address.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    SettingsCardDivider()
                    // Cra's addition (#12).
                    SettingsSwitchLine("Peek at links to other sites in every tab", isOn: $store.settings.peekInEveryTab,
                                       enabled: store.settings.peekLinksToOtherSites)
                    SettingsCardDivider()
                    // Not in Arc (GitHub #380): off by default, Expand makes a new tab as in Arc.
                    SettingsSwitchLine("⌘-click Expand opens in the tab", isOn: $store.settings.peekExpandInSourceTab) {
                        Text("Hold ⌘ while you click a Peek’s Expand to open the page in the tab you were peeking from. Back takes that tab to where it was.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    SettingsCardDivider()
                    // Not in Arc (GitHub #493): the Peek's bar floats over its page (ToolbarAutoHide.peekFloats).
                    SettingsSwitchLine("Hide the Peek toolbar until you need it", isOn: $store.settings.autoHidePeekToolbar) {
                        Text("The page takes the toolbar’s room. Move the pointer to the top of the Peek and the toolbar slides in over the page. ⌘L still edits the address. With the address in the sidebar a Peek has no toolbar of its own, as in Arc, and the sidebar’s address shows the Peek; this keeps one that slides in.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                // Not in Arc's tab: what "Open Link in New Tab" does (#276).
                SettingsHeader("New tabs").padding(.top, 20)
                SettingsFeatureCard {
                    SettingsToggleRow("Switch to links opened in new tabs",
                                      detail: "“Open Link in New Tab” brings the new tab to the front. Off, the page you’re reading stays in front, as in Arc. ⌘-click opens a link behind the page and ⇧⌘-click switches to it either way.",
                                      isOn: $store.settings.openLinksInForeground)
                    SettingsCardDivider()
                    // Not in Arc's settings (GitHub #532), off by default: Arc puts a link's tab below its source.
                    SettingsToggleRow("Open background tabs below the current tab",
                                      detail: "A link you ⌘-click or middle-click opens right below the tab you’re reading, in the order you open them, instead of with your other new tabs. Links from pinned tabs and favorites still open with your new tabs.",
                                      isOn: $store.settings.backgroundTabsBelowCurrent)
                }

                // Not in Arc (GitHub #498): both off by default, a split holds Arc's four panes and a middle
                // click opens a tab behind the page.
                SettingsHeader("Split View").padding(.top, 20)
                SettingsFeatureCard {
                    SettingsToggleRow("Middle-click a link in a split to add a pane",
                                      detail: "In a split view, a link you click with the middle mouse button opens as a new pane beside the page. Outside a split it still opens a tab behind the page.",
                                      isOn: $store.settings.splitMiddleClickAddsPane)
                    SettingsCardDivider()
                    SettingsToggleRow("More than four panes in a split",
                                      detail: "Add as many panes as you want to one split view.",
                                      isOn: $store.settings.splitMorePanes)
                }
            }
            .padding(.top, 8)
        }
        .sheet(isPresented: $showsRouteSpaces) {
            AirTrafficControlView(showsLittleArcSpaces: true).environment(store)
        }
    }
}
