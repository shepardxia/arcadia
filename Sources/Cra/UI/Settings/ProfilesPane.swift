import AppKit
import CraEngine
import SwiftUI

/// Arc's Profiles tab (Arc 1.172.2, GitHub #372): a line on what a profile is, the list of profiles on the left
/// ("Your Profiles", how many Spaces use each, + − and rename under it) and the chosen profile's cards on the right:
/// its search engine, how long tabs stay before they are archived, the app "New …" documents open in (#375), where
/// downloads go, and "Your Data and Settings", which open Chromium's pages for that profile. Arc only deletes profiles no space uses, and never Default.
struct ProfilesPane: View {
    let nav: SettingsNavigation
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    /// The profile on the right; nil is Default.
    @State private var selected: UUID?
    /// Bumped when the spell check switch writes Chromium's pref, so the row reads it again (#715).
    @State private var spellCheckChanges = 0
    /// Bumped when the search engine menu writes Chromium's pref, so the lines under it are read again (#2481).
    @State private var enginePicks = 0

    var body: some View {
        let current = store.profile(nav.profileSelection)?.id
        VStack(alignment: .leading, spacing: 20) {
            Text(L10n.tr("Profiles help keep your data separate across Spaces — like history, logins, cookies, and extensions. You can use any Profile across one or more Spaces."))
                .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 10) {
                list(current: current)
                    .frame(width: 205)
                SettingsScrollView { detail(for: current).padding(.bottom, 1) }
                    .scrollIndicators(.automatic)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, SettingsMetrics.paneInset)
        .padding(.top, SettingsMetrics.paneTop)
        .padding(.bottom, SettingsMetrics.paneBottom)
    }

    // MARK: List

    private func list(current: UUID?) -> some View {
        let name = store.profileName(current)
        return VStack(spacing: 0) {
            Text(L10n.tr("Your Profiles")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            Rectangle().fill(Color.settingsHairline).frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    profileRow(store.profileName(nil), id: nil, current: current)
                    ForEach(store.profiles) { profileRow($0.name, id: $0.id, current: current) }
                }
                .padding(.horizontal, 10).padding(.top, 10)
            }
            Rectangle().fill(Color.settingsHairline).frame(height: 1)
            HStack(spacing: 0) {
                barButton("plus", help: L10n.tr("Create Profile…")) { actions.newProfile() }
                barDivider
                barButton("minus", help: current == nil ? L10n.tr("The default Profile cannot be deleted.") : L10n.tr("Delete “\(name)”…")) {
                    if let p = store.profile(current) { delete(p) }
                }
                .disabled(current == nil || !store.spaces(usingProfile: current).isEmpty)
                barDivider
                // Arc renames every profile, its default one too (#666).
                barButton("rectangle.and.pencil.and.ellipsis", help: L10n.tr("Rename “\(name)”…")) { rename(current) }
                Spacer(minLength: 0)
            }
            .frame(height: 33)
        }
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).fill(Color(nsColor: SettingsPalette.card)))
        .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).strokeBorder(Color.settingsHairline, lineWidth: 1))
    }

    private func profileRow(_ name: String, id: UUID?, current: UUID?) -> some View {
        let count = store.spaces(usingProfile: id).count
        let isCurrent = id == current
        return Button { nav.profileSelection = id } label: {
            HStack {
                Text(name).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 8)
                Text(L10n.plural("%lld Spaces", count)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isCurrent ? Color(nsColor: SettingsPalette.selectedRow) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func barButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: symbol == "plus" || symbol == "minus" ? 29 : 38, height: 33)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    private var barDivider: some View { Rectangle().fill(Color.settingsHairline).frame(width: 1, height: 33) }

    // MARK: Detail

    private enum DownloadChoice: Hashable { case folder, ask, other }

    @ViewBuilder private func detail(for profileID: UUID?) -> some View {
        let path = store.profilePath(profile: profileID)
        let ask = Binding<CleanUpTabsAsk>(
            get: { store.settings.askToCleanUpTabs(profileID: profileID) },
            set: { store.settings.setAskToCleanUpTabs($0, profileID: profileID) })
        VStack(alignment: .leading, spacing: 0) {
            ProfileSearchCard(profile: profileID, actions: actions)
            SettingsCard {
                ProfileArchiveRow(profileID: profileID, openURL: actions.openURL)
                if OldTabsCard.applies(to: store.settings.autoArchive(profileID: profileID)) {
                    SettingsCardDivider()
                    SettingsCardRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("Ask to clean up tabs")).font(.system(size: Design.TypeSize.body))
                            Text(L10n.tr("A card in the sidebar, when 10 tabs of a Space are a day old"))
                                .font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } trailing: {
                        Picker(L10n.tr("Ask to clean up tabs"), selection: ask) {
                            Text(CleanUpTabsAsk.onceADay.label).tag(CleanUpTabsAsk.onceADay)
                            Text(CleanUpTabsAsk.onceAWeek.label).tag(CleanUpTabsAsk.onceAWeek)
                            Divider()
                            Text(CleanUpTabsAsk.never.label).tag(CleanUpTabsAsk.never)
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                SettingsCardDivider()
                // Arc's "New documents": the app the command bar's "New …" command opens (#375).
                SettingsCardRow { Text(L10n.tr("New documents")).font(.system(size: 13)).fixedSize() } trailing: {
                    documentPicker(profileID).frame(minWidth: SettingsMetrics.profilePickerColumn)
                }
                SettingsCardDivider()
                SettingsCardRow { Text(L10n.tr("Download location")).font(.system(size: 13)).fixedSize() } trailing: {
                    downloadPicker(profileID).frame(minWidth: SettingsMetrics.profilePickerColumn)
                }
            }
            .padding(.top, 8)

            SettingsHeader("Your Data and Settings").padding(.top, 12)
            SettingsCard {
                VStack(spacing: 0) {
                    ForEach(Self.dataPages, id: \.url) { page in dataRow(page, profileID: profileID) }
                }
                .padding(.vertical, 5)
            }

            AdditionalProfileSettings(nav: nav, actions: actions).padding(.top, 14)
        }
        .id("\(profileID?.uuidString ?? "default")-\(nav.shown)")  // read again each time Settings comes up: Chromium's page may have changed them
        .foregroundStyle(Color(nsColor: SettingsPalette.rowText))
        .disabled(path == nil && profileID != nil)
    }

    /// Arc's five rows, in its order, with the Chromium page each opens and the colour of its tile.
    static let dataPages: [(title: String, symbol: String, color: Color, url: String)] = [
        (L10n.tr("Privacy and Security"), "lock.fill", Color(.sRGB, red: 0.20, green: 0.45, blue: 0.95), "chrome://settings/privacy"),
        (L10n.tr("Passwords"), "key.fill", Color(.sRGB, red: 0.30, green: 0.72, blue: 0.35), "chrome://password-manager/passwords"),
        (L10n.tr("Credit Cards"), "creditcard.and.123", Color(.sRGB, red: 0.90, green: 0.75, blue: 0.20), "chrome://settings/payments"),
        (L10n.tr("Notifications"), "bell.fill", Color(.sRGB, red: 0.92, green: 0.55, blue: 0.25), "chrome://settings/content/notifications"),
        (L10n.tr("Clear Browsing Data"), "trash.fill", Color(.sRGB, red: 0.90, green: 0.28, blue: 0.30), BrowsingDataClear.pageURL),
    ]

    private func dataRow(_ page: (title: String, symbol: String, color: Color, url: String), profileID: UUID?) -> some View {
        Button { actions.openProfilePage(page.url, profileID) } label: {
            HStack(spacing: 8) {
                Image(systemName: page.symbol).font(.system(size: 12)).foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(page.color))
                Text(page.title).font(.system(size: 13))
                Spacer(minLength: 8)
                Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Color.settingsAccent)
            }
            .padding(.horizontal, SettingsMetrics.cardRowInset)
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func downloadPicker(_ profileID: UUID?) -> some View {
        let location = store.settings.downloadLocation(profileID: profileID)
        let folder = DownloadDestinations.folder(profileID: profileID)
        let name = store.profileName(profileID)
        let choice = Binding<DownloadChoice>(
            get: { location.askWhereToSave ? .ask : .folder },
            set: { picked in
                var l = store.settings.downloadLocation(profileID: profileID)
                switch picked {
                case .folder: l.askWhereToSave = false
                case .ask: l.askWhereToSave = true
                case .other:
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    panel.directoryURL = folder
                    panel.prompt = L10n.tr("Select")
                    panel.message = L10n.tr("Choose where \(name) saves downloaded files.")
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    l.folder = url.standardizedFileURL.path == DownloadDestinations.downloadsFolder.standardizedFileURL.path ? nil : url.path
                    l.askWhereToSave = false
                    // A new folder is where the save panel starts too, as Chrome's does (#1091).
                    l.lastSaveFolder = nil
                }
                store.settings.setDownloadLocation(l, profileID: profileID)
            })
        return Picker(L10n.tr("Download location"), selection: choice) {
            Label(FileManager.default.displayName(atPath: folder.path), systemImage: "folder").tag(DownloadChoice.folder)
            Text(L10n.tr("Other…")).tag(DownloadChoice.other)
            Divider()
            Text("Ask every time").tag(DownloadChoice.ask)
        }
        .labelsHidden()
        .fixedSize()
        .help(folder.path)
    }

    /// Arc's pop-up, "Default Document App": "——" (none), then its four apps.
    private func documentPicker(_ profileID: UUID?) -> some View {
        let app = Binding<NewDocumentApp?>(
            get: { store.settings.newDocumentApp(profileID: profileID) },
            set: { store.settings.setNewDocumentApp($0, profileID: profileID) })
        return Picker(L10n.tr("Default Document App"), selection: app) {
            Text("——").tag(NewDocumentApp?.none)
            ForEach(NewDocumentApp.allCases) { Text($0.name).tag(NewDocumentApp?.some($0)) }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func rename(_ id: UUID?) {
        guard let window = AppDialog.parentWindow else { return }
        let dialog = AppDialog(title: "Rename your Profile",
                               message: "This won’t affect the names of any of the Spaces associated with this Profile.",
                               actions: [DialogAction("Save"), .cancel], input: store.profileName(id), placeholder: "Profile name", requiresInput: true,
                               icon: .none, width: 496, buttonSpacing: 30, buttonOutset: 0)
        dialog.present(over: window) { response in
            guard response == .alertFirstButtonReturn, let name = dialog.input else { return }
            store.renameProfile(id, to: name)
        }
    }

    private func delete(_ profile: BrowserProfile) {
        guard let window = AppDialog.parentWindow else { return }
        let dialog = AppDialog(title: "Delete “\(profile.name)”?",
                               message: "Deleting this Profile will permanently remove any cookies, history, preferences, and logins that belong to it.",
                               actions: [DialogAction("Delete Profile", role: .destructive), .cancel])
        dialog.present(over: window) { response in
            if response == .alertFirstButtonReturn { store.deleteProfile(profile.id) }
        }
    }
}

private struct ProfileArchiveRow: View {
    let profileID: UUID?
    let openURL: (String) -> Void
    var extended = false
    @Environment(SidebarStore.self) private var store

    var body: some View {
        let selected = store.settings.autoArchive(profileID: profileID)
        let arcChoices: [AutoArchiveThreshold] = [.twelveHours, .twentyFourHours, .sevenDays, .thirtyDays]
        // Keep a saved extended choice visible when returning to the standard pane.
        let choices = AutoArchiveThreshold.allCases.filter { extended || arcChoices.contains($0) || selected == .after($0) }
        SettingsCardRow(minimumGap: 8) {
            HStack(spacing: 4) {
                Text("Archive tabs after")
                Button {
                    openURL("https://resources.arc.net/hc/en-us/articles/19228855311127-Auto-Archive-Clean-as-you-go")
                } label: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
                .buttonStyle(.plain).accessibilityLabel("Learn more about Auto-Archive")
            }
            .font(.system(size: 13)).fixedSize()
        } trailing: {
            Picker("Archive tabs after", selection: Binding(get: { selected }, set: {
                store.settings.setAutoArchive($0, profileID: profileID, otherProfiles: store.profiles.map(\.id))
            })) {
                ForEach(choices) { Text($0 == .twelveHours ? "12 hours (default)" : $0.label).tag(AutoArchiveChoice.after($0)) }
                if extended || selected == .never {
                    Divider()
                    Text("Never").tag(AutoArchiveChoice.never)
                }
            }
            .labelsHidden().fixedSize()
            .frame(minWidth: extended ? nil : SettingsMetrics.profilePickerColumn)
        }
    }
}

/// Extra controls use the same selected profile as the Profiles tab.
struct AdditionalProfileSettings: View {
    let nav: SettingsNavigation
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    @State private var spellCheckChanges = 0

    var body: some View {
        let profileID = store.profile(nav.profileSelection)?.id
        DisclosureGroup("Additional profile settings") {
            VStack(alignment: .leading, spacing: 0) {
                SettingsCard {
                    languageRow(profileID: profileID)
                    SettingsCardDivider()
                    spellCheckRow(profileID: profileID)
                    SettingsCardDivider()
                    ProfileArchiveRow(profileID: profileID, openURL: actions.openURL, extended: true)
                }
                if profileID == nil, ArcProfileRebuilder.isAvailable {
                    // Spaces an Arc import left on Default, back on their Arc profiles (#131).
                    Button("Rebuild from Arc…") { actions.rebuildArcProfiles() }
                        .help("Put spaces imported from Arc back on the profiles they use in Arc, with their sign-ins and extensions.")
                        .padding(.top, 14)
                }
            }
            .id("\(profileID?.uuidString ?? "default")-\(nav.shown)")
        }
    }

    private func languageRow(profileID: UUID?) -> some View {
        let summary = BrowserLanguages.summary(languages(profileID: profileID))
        let hasSpace = !store.spaces(usingProfile: profileID).isEmpty
        return SettingsCardRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("Website languages")).font(.system(size: 13))
                Text(summary.isEmpty ? L10n.tr("Chromium’s default languages") : summary)
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    .help(summary)
            }
        } trailing: {
            Button(L10n.tr("Change…")) { actions.openProfilePage(BrowserLanguages.settingsPage, profileID) }
                .disabled(!hasSpace)
                .help(hasSpace ? L10n.tr("Open Chromium’s language settings for this Profile.") : L10n.tr("Set this Profile on a Space first."))
        }
    }

    /// Chromium's "Spell check" (chrome://settings/languages), per profile: off, text fields stop
    /// underlining words their languages don't know (#715).
    private func spellCheckRow(profileID: UUID?) -> some View {
        let path = store.profilePath(profile: profileID)
        let hasSpace = !store.spaces(usingProfile: profileID).isEmpty
        _ = spellCheckChanges
        let on = Binding<Bool>(
            get: { SpellCheckSetting.isOn(profilePath: path) },
            set: { SpellCheckSetting.set($0, profilePath: path); spellCheckChanges += 1 })
        return SettingsCardRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("Check spelling while typing")).font(.system(size: 13))
                Text(L10n.tr("Underlines misspelled words in text fields, in the website languages above."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } trailing: {
            Toggle(L10n.tr("Check spelling while typing"), isOn: on).settingsSwitch().labelsHidden()
                .disabled(!hasSpace)
                .help(hasSpace ? "" : L10n.tr("Set this Profile on a Space first."))
        }
    }

    /// What Chromium holds for the profile now, else what its Preferences file saved (a profile no
    /// page has loaded in since launch).
    private func languages(profileID: UUID?) -> [String] {
        let path = store.profilePath(profile: profileID)
        if let json = CraEngineRuntime.preference(BrowserLanguages.pref, forProfile: path) {
            return BrowserLanguages.codes(json)
        }
        let folder = path.map { URL(fileURLWithPath: $0) } ?? AppPaths.chromiumCache.appendingPathComponent("Default")
        return (try? Data(contentsOf: folder.appendingPathComponent("Preferences")))
            .flatMap(BrowserLanguages.codes(preferencesFile:)) ?? []
    }

}

/// Search Settings edits the same loaded Chromium profile as this card.
private struct ProfileSearchCard: View {
    let profile: UUID?
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    @State private var choices: [ChromiumSearchEngine] = []
    @State private var selected = ""
    @State private var suggestions = false
    @State private var ready = false
    @State private var error: String?

    private var path: String? { store.profilePath(profile: profile) }
    private var engines: SearchEngines { .shared }

    var body: some View {
        SettingsCard {
            SettingsCardRow { Text("Search engine") } trailing: {
                Picker("Search engine", selection: Binding(get: { selected }, set: pick)) {
                    if choices.isEmpty { Text("Loading…").tag("") }
                    ForEach(choices, id: \.keyword) { Text($0.name).tag($0.keyword) }
                }
                .labelsHidden().disabled(!ready).fixedSize()
                .frame(minWidth: SettingsMetrics.profilePickerColumn)
            }
            SettingsCardDivider()
            SettingsCardRow { Text("Manage search") } trailing: {
                Button("Search Settings…") { actions.openProfilePage(SearchEngines.settingsPage, profile) }
                    .buttonStyle(SettingsActionButtonStyle())
            }
            SettingsCardDivider()
            SettingsCardRow { Text("Include search engine suggestions") } trailing: {
                Toggle("Include search engine suggestions", isOn: Binding(get: { suggestions }, set: changeSuggestions))
                    .settingsSwitch().labelsHidden().disabled(!ready)
            }
            if let error { SettingsFootnote(error).foregroundStyle(.secondary).padding(8) }
        }
        .font(.system(size: 13))
        .onAppear { engines.loadProfile(path, completion: reload) }
        .task(id: ready) {
            guard ready, choices.count <= 1 else { return }
            // A newly created profile writes its built-in keywords after its preferences load.
            for delay in [250, 1000, 4000, 4000] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                reload()
                if choices.count > 1 { return }
            }
        }
    }

    private func reload() {
        guard profile == nil || store.profile(profile) != nil else { return }
        ready = CraEngineRuntime.loadState(ofProfile: path) == 2
        guard ready else { error = "Chromium couldn’t load this profile."; return }
        engines.applyLegacySuggestionOptOut(profile: profile, store: store)
        let current = engines.defaultEngine(profilePath: path, legacy: store.settings.searchEngine)
        var list = engines.keywords(profilePath: path).filter(\.isBuiltIn)
        if !list.contains(where: { $0.keyword == current.keyword }) { list.insert(current, at: 0) }
        choices = list
        selected = current.keyword
        suggestions = engines.suggestionsEnabled(profile: profile, store: store)
    }

    private func pick(_ keyword: String) {
        guard let engine = choices.first(where: { $0.keyword == keyword }) else { return }
        if engines.setDefault(engine, profilePath: path) {
            // Chromium publishes its updated template asynchronously after accepting the preference.
            selected = keyword
            error = nil
        } else {
            error = "Chromium couldn’t change the default search engine."
            reload()
        }
    }

    private func changeSuggestions(_ on: Bool) {
        error = engines.setSuggestions(on, profile: profile, store: store) ? nil : "Chromium couldn’t change search suggestions."
        suggestions = engines.suggestionsEnabled(profile: profile, store: store)
    }
}
