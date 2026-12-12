import CraCEF
import SwiftUI

struct AdvancedPane: View {
    let actions: SettingsActions
    let nav: SettingsNavigation
    @Environment(SidebarStore.self) private var store
    @State private var showsSiteEngines = false

    var body: some View {
        @Bindable var store = store
        SettingsCardPane {
            // Arc's Advanced (Arc 1.172.2, GitHub #372): three cards of switches on coloured tiles, then buttons.
            SettingsCard {
                SettingsTileRow("Play Arc sound effects", symbol: "speaker.wave.2.fill", tile: .blue, isOn: $store.settings.soundEffects)
                SettingsCardDivider()
                SettingsTileRow("Haptic feedback when reordering tabs", symbol: "hand.tap.fill", tile: .blue, isOn: $store.settings.hapticFeedbackOnReorder)
                SettingsCardDivider()
                // GitHub #1392, not in Arc: the ticks of a sideways swipe between spaces, and of the new-space ring.
                SettingsTileRow("Haptic feedback when switching spaces", symbol: "hand.tap.fill", tile: .blue, isOn: $store.settings.hapticFeedbackOnSpaceSwipe)
                SettingsCardDivider()
                // GitHub #1003, not in Arc: off, a sideways swipe or wheel over the sidebar (a Magic Mouse's drift) switches nothing.
                SettingsTileRow("Swipe between spaces in the sidebar", symbol: "hand.draw.fill", tile: .blue, isOn: $store.settings.swipeBetweenSpaces)
            }
            SettingsCard {
                SettingsTileRow("When opening Arc, restore windows from previous session", symbol: "macwindow", tile: .green, isOn: $store.settings.restoreWindows)
                SettingsCardDivider()
                SettingsTileRow("Allow window dragging from the top of webpages", symbol: "rectangle.topthird.inset.filled", tile: .green, isOn: $store.settings.pageTopWindowDrag)
                SettingsCardDivider()
                SettingsTileRow("Show full URL when Toolbar is enabled", symbol: "ellipsis.rectangle", tile: .red, isOn: $store.settings.toolbarShowsFullURL)
                SettingsCardDivider()
                SettingsTileRow("Enable Shared Quotes when highlighting text.", symbol: "quote.bubble.fill", tile: .red,
                                note: "If disabled, you can still copy URL as a quote using ⌃⇧⌘C.", isOn: $store.settings.sharedQuotesEnabled)
            }
            .padding(.top, 9)
            SettingsCard {
                SettingsTileRow("Enable Picture in Picture when you leave a video tab", symbol: "play.square", tile: .purple, isOn: $store.settings.autoPictureInPicture)
                // GitHub #1044, not in Arc: the video follows you to another space too.
                if store.settings.autoPictureInPicture {
                    SettingsCardDivider()
                    SettingsTileRow("Also when you switch to another space", symbol: "square.stack", tile: .purple,
                                    isOn: $store.settings.autoPictureInPictureOnSpaceSwitch)
                }
                SettingsCardDivider()
                SettingsTileRow("Allow websites to get your theme data", symbol: "paintpalette.fill", tile: .purple, isOn: $store.settings.shareThemeWithWebsites)
                SettingsCardDivider()
                SettingsTileRow("Enable Boosts on websites you visit", symbol: "paintbrush.fill", tile: .purple, isOn: $store.settings.boostsEnabled)
            }
            .padding(.top, 9)
            HStack(spacing: 16) {
                Button("More Settings…") { actions.openURL("chrome://settings") }
                ResetTranslatedSitesButton(reset: actions.resetTranslatedSitePrompts)
                Spacer(minLength: 0)
                // Arc 1.176's Export Data, at the row's trailing edge (GitHub #1200).
                Button("Export Data") { SidebarExport.runDataExport(store, in: NSApp.keyWindow) }
            }
            .padding(.top, 14)

            HStack {
                Button("Export Data") { SidebarExport.run(store, in: NSApp.keyWindow) }
                Spacer()
                Button("Additional Settings…") { nav.show(.additional) }
            }
            .padding(.top, 9)
        }
        .buttonStyle(SettingsActionButtonStyle())
    }
}

struct AdditionalBrowserSettings: View {
    let actions: SettingsActions
    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    @Environment(SidebarStore.self) private var store

    var body: some View {
        @Bindable var store = store
        @Bindable var updater = SoftwareUpdater.shared
        let newLittleWindow = KeyBindingRegistry.shared.action("newLittleWindow")?.primary?.display ?? "⌥⌘N"
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader("Arcadia").padding(.top, 20)
            SettingsFeatureCard {
                // The switch is Arc's General ▸ "Automatically update my Arc".
                SettingsPlainRow("Updates",
                                 detail: "Cra downloads new versions in the background and installs them the next time it opens (General).",
                                 trailing: { EmptyView() }) {
                    HStack(spacing: 8) {
                        Button("Check for Updates…") { updater.checkForUpdates(nil) }
                            .disabled(!updater.isAvailable)
                        Text(updater.lastCheckSummary).foregroundStyle(.secondary)
                    }
                }
                SettingsCardDivider()
                // GitHub #476, not in Arc: a version that breaks something stays on New until it's fixed.
                SettingsPlainRow("Update channel",
                                 detail: "New gets each version of Cra the day it comes out. Stable gets a version once it has held up on New.",
                                 trailing: {
                                     Picker("Update channel", selection: $updater.channel) {
                                         ForEach(UpdateChannel.allCases, id: \.self) { Text($0.title).tag($0) }
                                     }
                                     .labelsHidden().fixedSize()
                                     .disabled(!updater.isAvailable)
                                 }) {
                    // Sparkle never installs an older version: going back to Stable now is a download.
                    if let stable = updater.olderStable, let diskImage = stable.diskImageURL {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Stable is Cra \(stable.version). This Mac stays on Cra \(Self.version) until Stable passes it, or you can install Stable now.")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button("Download Cra \(stable.version)") { actions.openURL(diskImage) }
                        }
                    }
                }
                .onAppear { updater.lookUpStable() }
                SettingsCardDivider()
                SettingsToggleRow("Chrome engine for pages",
                                  detail: "Pages run on Chromium, with Chrome extensions and Chrome DevTools. Takes effect when Cra restarts.",
                                  isOn: $store.settings.chromeEngine)
            }

            // The search engine and its suggestions are in Profiles, where Arc has them.
            SettingsHeader("Command bar").padding(.top, 20)
            SettingsFeatureCard {
                // GitHub #457, not in Arc: Arc's bar stays neutral, with the site in the pill and a short wash.
                SettingsSwitchRow("Fill the command bar with the site’s color",
                                  detail: "When Tab starts a search on a site, like YouTube or GitHub, the command bar takes that site’s color until you leave the search.",
                                  isOn: $store.settings.commandBarSiteColor) { SettingsArt.commandBarSiteColor }
                SettingsCardDivider()
                // GitHub #307, not in Arc: ⌘T finds tabs in the window's space only.
                SettingsToggleRow("Only this space’s tabs",
                                  detail: "The command bar finds open tabs in the space you’re in, not in all your spaces.",
                                  isOn: $store.settings.commandBarCurrentSpaceOnly)
                    .settingsTextColumn()
            }

            SettingsHeader("Opening and quitting").padding(.top, 20)
            SettingsFeatureCard {
                // Not in Arc (X DM 7 Nov 2026): Arc opens on the tab in use last.
                SettingsToggleRow("Start on a new tab",
                                  detail: "When Cra opens, it starts on a new tab instead of the tab you used last.",
                                  isOn: $store.settings.startOnNewTab)
                SettingsCardDivider()
                // GitHub #231, not in Arc: ⌘Q puts Cra in the menu bar instead of quitting.
                SettingsToggleRow("Keep Cra in the menu bar",
                                  detail: "⌘Q closes Cra’s windows and pages but leaves it running in the menu bar, so \(newLittleWindow) opens a Little Window at once. Quit it from the menu bar.",
                                  isOn: $store.settings.keepInMenuBar)
            }

            SettingsHeader("Your data").padding(.top, 20)
            SettingsFeatureCard {
                SettingsPlainRow("Import from another browser",
                                   detail: importDetail,
                                   trailing: { Button("Import…") { actions.importData() } })

            }

            SettingsHeader("Agents").padding(.top, 20)
            SettingsFeatureCard {
                SettingsToggleRow("Allow local agents to control Cra",
                                  detail: "AI agents on this Mac can read pages and act using your signed-in sessions, through MCP.",
                                  isOn: Binding(get: { MCPServer.shared.enabled }, set: { MCPServer.shared.setEnabled($0) })) {
                    Text(MCPServer.shared.status)
                    if MCPServer.shared.enabled {
                        Text("Last tool: \(MCPServer.shared.lastTool.isEmpty ? "None" : MCPServer.shared.lastTool)")
                            .foregroundStyle(.secondary)
                    }
                }
                if MCPServer.shared.enabled {
                    SettingsCardDivider()
                    MCPAgentTiles()
                    SettingsCardDivider()
                    SettingsCardRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Let agents run JavaScript in pages").font(.system(size: 13))
                            Text("A script can read anything a page holds, including passwords Cra fills in.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    } trailing: {
                        Toggle("Let agents run JavaScript in pages", isOn: Binding(
                            get: { MCPServer.shared.allowsScripts }, set: { MCPServer.shared.allowsScripts = $0 }))
                            .toggleStyle(.arcSwitch).labelsHidden()
                    }
                    SettingsCardDivider()
                    SettingsCardRow {
                        Text("Let agents read your history").font(.system(size: 13))
                    } trailing: {
                        Toggle("Let agents read your history", isOn: Binding(
                            get: { MCPServer.shared.allowsHistory }, set: { MCPServer.shared.allowsHistory = $0 }))
                            .toggleStyle(.arcSwitch).labelsHidden()
                    }
                    ForEach(MCPServer.shared.agents) { agent in
                        SettingsCardDivider()
                        SettingsCardRow {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(agent.via.isEmpty ? agent.name : "\(agent.name) in \(agent.via)").font(.system(size: 13))
                                Text(agent.allowed ? "Allowed" : "Not allowed").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        } trailing: {
                            Button("Forget") { MCPServer.shared.forget(agent) }
                        }
                    }
                }
            }

            SettingsHeader("About").padding(.top, 20)
            SettingsFeatureCard {
                HStack(spacing: 14) {
                    BrandMark(size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        // A click copies the version with its build and engine, for a bug report (GitHub #461).
                        Button(action: actions.copyVersion) {
                            Text("Arcadia \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .help("Copy the Arcadia version")
                        .editorPointer(.link)
                        Text(EngineVersion.label(chromium: CraCEFRuntime.chromiumVersion(), cef: CraCEFRuntime.cefVersion()))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Text(AppPaths.supportDir.path).font(.system(size: 11)).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
            }
        }
    }

    private var importDetail: String {
        let names = ImportSource.allCases.filter { $0.kind != .safari && $0.isAvailable }.map(\.name)
        return names.isEmpty
            ? "Bring bookmarks, open tabs, passwords and sign-ins over from Safari."
            : "Bring spaces, tabs, folders, favorites, passwords, sign-ins and extensions over from \(names.joined(separator: ", ")), Safari and more."
    }
}

/// Arc's "Reset Translated-site Prompts", which says nothing when it is done: the label turns to "Done"
/// for two seconds instead.
private struct ResetTranslatedSitesButton: View {
    let reset: () -> Void
    @State private var done = false

    var body: some View {
        Button(done ? "Done" : "Reset Translated-site Prompts") {
            reset()
            done = true
            Task { try? await Task.sleep(for: .seconds(2)); done = false }
        }
        .disabled(done)
    }
}
