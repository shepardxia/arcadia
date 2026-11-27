import SwiftUI

/// Arc's four General settings, in two cards.
struct GeneralPane: View {
    let nav: SettingsNavigation
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    @State private var showsPreviews = false

    var body: some View {
        @Bindable var store = store
        @Bindable var updater = SoftwareUpdater.shared
        SettingsCardPane {
            SettingsCard {
                SettingsCardRow {
                    HStack(spacing: 5) {
                        Text("Automatically update my Arc")
                        Button {
                            actions.openURL("https://resources.arc.net/hc/en-us/articles/21489650267031-Update-Arc-for-Desktop")
                        } label: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel("Learn more about auto-updating")
                    }
                    .font(.system(size: 13))
                } trailing: {
                    Toggle("Automatically update my Arc", isOn: $updater.automaticallyUpdates)
                        .toggleStyle(.arcSwitch).labelsHidden()
                        .disabled(!updater.isAvailable).opacity(updater.isAvailable ? 1 : 0.5)
                }
                SettingsCardDivider()
                SettingsCardRow {
                    Text("Warn before quitting").font(.system(size: 13))
                        .help(store.settings.keepInMenuBar ? "⌘Q doesn’t quit Cra while it stays in the menu bar (Advanced)." : "⌘Q asks “Quit Cra?” first.")
                } trailing: {
                    Toggle("Warn before quitting", isOn: $store.settings.warnBeforeQuitting)
                        .toggleStyle(.arcSwitch).labelsHidden()
                        .disabled(store.settings.keepInMenuBar).opacity(store.settings.keepInMenuBar ? 0.5 : 1)
                }
            }
            SettingsCard {
                SettingsCardRow(bottomPadding: 8) {
                    Text("Previews").font(.system(size: 13))
                } trailing: {
                    Button("Previews Settings…") { showsPreviews = true }
                }
                SettingsCardDivider()
                SettingsCardRow(topPadding: 5) {
                    Text("Manage your default search engine, Auto-Archive, and downloads in Profile Settings.")
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Button("Profile Settings…") { nav.show(.profiles) }
                }
            }
            .padding(.top, 8)

        }
        .foregroundStyle(Color(nsColor: SettingsPalette.rowText))
        .buttonStyle(SettingsActionButtonStyle())
        .sheet(isPresented: $showsPreviews) { PreviewsSheet(openURL: actions.openURL).environment(store) }
    }
}

struct SystemIntegrationSettings: View {
    private let system = SystemIntegration.shared
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeader("System").padding(.top, 20)
            SettingsFeatureCard {
                SettingsPlainRow("Default browser",
                                   detail: system.isDefaultBrowser
                                       ? "Links you click in other apps open in Cra."
                                       : "Links you click in other apps open in \(system.defaultBrowserName ?? "another browser"). Cra works best as your default browser.",
                                   trailing: {
                    if system.isDefaultBrowser {
                        Label("Default", systemImage: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                    } else {
                        Button(system.isPromptingDefault ? "Confirm in the Dialog…" : "Make Default") {
                            Task { await system.makeDefaultBrowser() }
                        }
                        .disabled(system.isPromptingDefault)
                    }
                })
                SettingsCardDivider()
                SettingsPlainRow("Dock",
                                   detail: system.isInDock ? "Cra is in the Dock." : "Keep Cra in the Dock to open it with one click.",
                                   trailing: {
                    if system.isInDock {
                        Label("In the Dock", systemImage: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                    } else {
                        Button("Add to Dock") { if !system.addToDock() { error = "Cra could not be added to the Dock." } }
                    }
                })
                SettingsCardDivider()
                SettingsToggleRow("Open Cra at login",
                                  detail: "Cra opens by itself when you log in to your Mac.",
                                  isOn: Binding(get: { system.launchesAtLogin }, set: { error = system.setLaunchAtLogin($0) }))
            }

            if let error { SettingsFootnote(error).foregroundStyle(.red) }
        }
        .onAppear { system.refresh() }
    }
}

/// Arc's "Show Arc Previews:" sheet (422 wide, Arc 1.172.2): what shows when you hover a folder, a pinned tab or a
/// favorite. All seven of Arc's, in its order (GitHub #376); Outlook and Notion Calendar read with the page's own
/// sign-in, as the Google ones do, not Arc's Microsoft sign-in.
private struct PreviewsSheet: View {
    let openURL: (String) -> Void
    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 0) {
            Text("Show Arc Previews:").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
            Text("Save a click! Hover your mouse over an Arc Folder, Pinned, or Favorited tab to quickly preview what you need from that site! [Learn more](https://resources.arc.net/hc/en-us/articles/19335284431639-Previews-Glance-Top-Sites)")
                .font(.system(size: 12))
                .foregroundStyle(DialogTheme.body)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .environment(\.openURL, OpenURLAction { url in openURL(url.absoluteString); return .handled })
            VStack(alignment: .leading, spacing: 12) {
                choice("Arc Folders", isOn: $store.settings.folderPreviews)
                choice("Google Calendar", isOn: $store.settings.calendarHoverPreview)
                choice("Google Mail", isOn: $store.settings.favoritePreviews)
                choice("Outlook Calendar", isOn: $store.settings.outlookCalendarPreviews)
                choice("Outlook Mail", isOn: $store.settings.outlookMailPreviews)
                choice("Recent pages on Linear, Notion, and Figma", isOn: $store.settings.recentPagesPreviews)
                choice("Notion Calendar", isOn: $store.settings.notionCalendarPreviews)
            }
            .toggleStyle(.checkbox)
            .padding(.top, 14)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                DialogButton(title: "Done", key: "↩", enabled: true, style: .accent) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 422, height: 372)
        .modifier(DialogSurface())
    }

    private func choice(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).padding(.leading, 6) }
    }
}
