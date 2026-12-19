import AppKit
import Lottie
import SwiftUI

/// Arc's Shortcuts tab (Arc 1.172.2, GitHub #372): "Start with the basics" and a button for the Essential Shortcuts,
/// a card with a search field (an action's name, or its keys as words: "command e") over one flat list of actions
/// with their keys on white caps, and a column on the right with the chosen action's keys as two big caps, its name
/// and what it does, who gets its keys when a page wants them too (#374), "Reset Shortcut to Default" and a "…" menu.
struct ShortcutsPane: View {
    let nav: SettingsNavigation
    let actions: SettingsActions
    @Environment(SidebarStore.self) private var store
    @Environment(KeyBindingRegistry.self) private var bindings
    @State private var query = ""
    @State private var selectedID: String?
    @State private var recordingID: String?
    @State private var recordingWindow: NSWindow?
    @State private var keyMonitor: Any?

    private static let keyBlue = Color(.sRGB, red: 0, green: 122 / 255, blue: 1)
    private static let listWidth: CGFloat = 340
    private static let rowHeight: CGFloat = 47

    var body: some View {
        VStack(spacing: 30) {
            basics
            HStack(alignment: .top, spacing: 16) {
                list
                detail
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, SettingsMetrics.paneInset)
        .padding(.top, SettingsMetrics.paneTop)
        .padding(.bottom, SettingsMetrics.paneBottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear(perform: stopRecording)
        .onChange(of: query) { _, _ in stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if let window = note.object as? NSWindow, recordingWindow === window { stopRecording() }
        }
    }

    /// Use Both's "Edit the shortcut" opens the pane on its action.
    private func openRequested(in list: ScrollViewProxy) {
        guard let id = nav.shortcut else { return }
        nav.shortcut = nil
        stopRecording()
        query = ""
        selectedID = id
        Task { @MainActor in
            guard selectedID == id, query.isEmpty else { return }
            list.scrollTo(id, anchor: .center)
        }
    }

    // MARK: Basics

    private var basics: some View {
        HStack(spacing: 8) {
            Text("Start with the basics").font(.system(size: 13)).foregroundStyle(.secondary)
            Button { actions.essentialShortcuts() } label: {
                Label("Learn the Essential Shortcuts", systemImage: "command.circle.fill")
                    .font(.system(size: 13)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Self.keyBlue))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.14)))
        .frame(maxWidth: .infinity)
    }

    // MARK: List

    private func title(for action: KeyAction) -> String {
        switch action.id {
        case "closeTab": return "Archive Tab"
        case "cast": return "Cast"
        default: return action.name
        }
    }

    private var visible: [(title: String, actions: [KeyAction])] {
        let all = bindings.actions.filter { action in
            action.section != .help && (ShortcutSearch.matches(query, name: title(for: action), shortcuts: action.shortcuts)
                || (!query.isEmpty && action.name.localizedCaseInsensitiveContains(query)))
        }.sorted { title(for: $0).localizedCaseInsensitiveCompare(title(for: $1)) == .orderedAscending }
        let customized = all.filter { bindings.isOverridden($0.id) }
        let rest = all.filter { !bindings.isOverridden($0.id) }
        let additional: Set<String> = ["favoriteTab", "allowAppleEventsJavaScript", "changeProfile"]
        return [("Customized Shortcuts", customized), ("Default Shortcuts", rest.filter { !additional.contains($0.id) }),
                ("Additional Shortcuts", rest.filter { additional.contains($0.id) })].filter { !$0.1.isEmpty }
    }

    private func conflicts(of a: KeyAction) -> [KeyAction] {
        guard let s = a.primary else { return [] }
        // A key shared with a command cards hide while they are off is no conflict (TabGroupEdits.offers).
        let cards = store.settings.folderCards
        return bindings.actions.filter { $0.id != a.id && $0.shortcuts.contains(s) && TabGroupEdits.offers(action: $0.id, cards: cards) }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(.secondary)
                TextField("", text: $query, prompt: Text("Type a feature name or shortcut (like “Command E”)").foregroundStyle(.secondary))
                    .textFieldStyle(.plain).font(.system(size: 13))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).frame(height: 40)
            .background(Color.primary.opacity(0.08))
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0, pinnedViews: []) {
                        ForEach(visible, id: \.title) { group in
                            Text(group.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                                .padding(.leading, 16).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            Rectangle().fill(Color.settingsHairline).frame(height: 1)
                            ForEach(Array(group.actions.enumerated()), id: \.element.id) { i, a in
                                row(a).padding(.top, i == 0 ? 10 : 0).id(a.id)
                                if i < group.actions.count - 1 { SettingsCardDivider().padding(.horizontal, 14) }
                            }
                        }
                    }
                }
                .onAppear { openRequested(in: proxy) }
                .onChange(of: nav.shortcut) { _, _ in openRequested(in: proxy) }
            }
        }
        .frame(width: Self.listWidth)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).fill(Color(nsColor: SettingsPalette.window)))
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SettingsMetrics.cardCorner, style: .continuous).strokeBorder(Color.settingsHairline, lineWidth: 1))
    }

    private func row(_ a: KeyAction) -> some View {
        let selected = a.id == selectedID
        return HStack(spacing: 8) {
            Button {
                stopRecording()
                selectedID = a.id
            } label: {
                Text(title(for: a)).font(.system(size: 13)).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button {
                if recordingID == a.id { stopRecording() } else { record(a) }
            } label: {
                Text(recordingID == a.id ? "Press keys…" : a.shortcuts.isEmpty ? "---" : a.shortcuts.map(\.display).joined(separator: " "))
                    .font(.system(size: recordingID == a.id ? 10 : 12, weight: .medium))
                    .foregroundStyle(recordingID == a.id ? Color.settingsAccent : Color.black.opacity(0.6))
                    .frame(width: 64, height: 24)
                    .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(Color.white))
            }
            .accessibilityLabel("Change shortcut for " + title(for: a))
            .accessibilityValue(a.shortcuts.map(\.display).joined(separator: ", "))
            .help("Click, then press the new shortcut. Esc cancels, ⌫ removes it.")
        }
        .padding(.horizontal, 24)
        .frame(height: Self.rowHeight)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Color(nsColor: SettingsPalette.selectedRow) : Color.clear)
            .padding(.horizontal, 8))
        .buttonStyle(.plain)
        .contextMenu {
            Button("Reset Shortcut to Default") {
                stopRecording()
                bindings.resetShortcuts(for: a.id)
            }
            .disabled(!bindings.isOverridden(a.id))
        }
    }

    private func record(_ a: KeyAction) {
        stopRecording()
        selectedID = a.id
        guard let window = NSApp.keyWindow else { return }
        recordingWindow = window
        recordingID = a.id
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, event.window === window else { return event }
            switch event.keyCode {
            case 53: break
            case 51, 117: bindings.setShortcuts([], for: a.id)
            default:
                guard let shortcut = Shortcut.from(event: event) else { return nil }
                bindings.setShortcuts([shortcut], for: a.id)
            }
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        recordingWindow = nil
        recordingID = nil
    }

    // MARK: Detail

    private var chosen: KeyAction? { selectedID.flatMap { bindings.action($0) } }

    private var detail: some View {
        let a = chosen
        let caps: [String] = a.map { $0.primary?.caps ?? [] } ?? ["⌘", "☺"]
        let displayCaps = caps.count > 2 ? [caps.dropLast().joined(), caps.last!] : caps
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Array((displayCaps.isEmpty ? ["", ""] : displayCaps).enumerated()), id: \.offset) { _, cap in
                    BigKeyCap(glyph: cap, dim: a != nil && caps.isEmpty)
                }
            }
            Text(a.map { title(for: $0) } ?? "Custom Shortcuts").font(.system(size: 14, weight: .semibold))
                .padding(.top, 22)
            Text(a.map { ShortcutDescriptions.text(for: $0) } ?? "Change shortcuts for your favorite actions, and even choose whether Arc or a website takes priority.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if a?.id == "capturePage" {
                Toggle("Hold Command and Shift to start a Capture.", isOn: Binding(
                    get: { !store.settings.dragToCaptureDisabled },
                    set: { store.settings.dragToCaptureDisabled = !$0 }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .padding(.top, 12)
            }
            if let a {
                let c = conflicts(of: a)
                if !c.isEmpty {
                    Text((c.count == 1 ? "This shortcut conflicts with another shortcut: " : "This shortcut conflicts with other shortcuts: ")
                         + c.map(\.name).joined(separator: ", "))
                        .font(.system(size: 11)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                if !a.shortcuts.isEmpty { priority(a) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if let a {
                    Button("Reset Shortcut to Default") { bindings.resetShortcuts(for: a.id) }
                        .disabled(!bindings.isOverridden(a.id))
                } else {
                    Button("Reset All Shortcuts") { bindings.resetOverrides() }
                        .disabled(!bindings.actions.contains { bindings.isOverridden($0.id) })
                }
                Menu {
                    Button("Remove Shortcut") { if let a { bindings.setShortcuts([], for: a.id) } }
                        .disabled(a == nil || a?.shortcuts.isEmpty == true)
                    Divider()
                    Button("Reset All Shortcuts") { bindings.resetOverrides() }
                    Button("Extension Shortcuts…") { actions.openURL("chrome://extensions/shortcuts") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.14)))
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Arc 1.172.2: under a rule, a pop-up of who gets the keys when the page wants them too, and a
    /// line saying what that means. Only for an action with a shortcut.
    private func priority(_ a: KeyAction) -> some View {
        let p = bindings.priority(of: a.id)
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.settingsHairline).frame(height: 1)
                .padding(.top, 22)
            SettingsChoiceMenu(title: "Priority", displayValue: p.title, width: 143,
                               selection: Binding(get: { p }, set: { bindings.setPriority($0, for: a.id) })) {
                ForEach(ShortcutPriority.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .padding(.top, 16)
            Text(p.subtitle)
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }
}

/// One of the big keys over a shortcut's name: a light cap on a darker rim, the glyph in blue.
private struct BigKeyCap: View {
    let glyph: String
    var dim = false
    private static let smile = ShortcutSmile.load()
    private static let blue = Color(.sRGB, red: 0, green: 122 / 255, blue: 1)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [Color(.sRGB, red: 0.055, green: 0.43, blue: 0.88),
                                              Color(.sRGB, red: 0.063, green: 0.39, blue: 0.80)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Self.blue, lineWidth: 1.5))
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Color(.sRGB, red: 0.82, green: 0.88, blue: 0.98), Color(.sRGB, red: 0.736, green: 0.82, blue: 0.946)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.white.opacity(0.68), lineWidth: 0.75))
                .padding(.init(top: 4, leading: 4, bottom: 9, trailing: 4))
            Group {
                if glyph == "☺", let smile = Self.smile {
                    ShortcutSmile(layer: smile).frame(width: 48, height: 48)
                } else if glyph == "☺" {
                    Image(systemName: "face.smiling").font(.system(size: 26, weight: .semibold))
                } else if glyph == "⌘" {
                    Image(systemName: "command").font(.system(size: 25, weight: .semibold))
                } else {
                    Text(glyph).font(.system(size: glyph.count > 2 ? 20 : 30, weight: .bold))
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 5)
                }
            }
            .foregroundStyle(Self.blue)
            .offset(y: -2)
        }
        .frame(width: 64, height: 64)
        .opacity(dim ? 0.4 : 1)
        .accessibilityHidden(true)
    }
}

/// The face on the unassigned keycap blinks and smiles over a five-second loop.
private struct ShortcutSmile: View {
    let layer: LottieAnimationLayer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    static func load() -> LottieAnimationLayer? {
        guard let animation = LottieAnimation.named("smiley", subdirectory: "brand/settings") else { return nil }
        let layer = LottieAnimationLayer(animation: animation, configuration: .init(renderingEngine: .mainThread))
        layer.bounds = animation.bounds
        // A standalone animation layer has no LottieAnimationView to center its content.
        layer.sublayers?.first?.position = CGPoint(x: animation.bounds.midX, y: animation.bounds.midY)
        let blue = ColorValueProvider(LottieColor(r: 0, g: 0.48, b: 1, a: 1))
        layer.setValueProvider(blue, keypath: AnimationKeypath(keypath: "**.Color"))
        return layer
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30.0, paused: reduceMotion)) { tick in
            Canvas { context, size in
                guard let animation = layer.animation else { return }
                let elapsed = max(0, tick.date.timeIntervalSince(start))
                let progress = reduceMotion ? 0 : elapsed.truncatingRemainder(dividingBy: animation.duration) / animation.duration
                layer.currentFrame = animation.frameTime(forProgress: progress)
                layer.forceDisplayUpdate()
                context.withCGContext { cg in
                    cg.scaleBy(x: size.width / layer.bounds.width, y: size.height / layer.bounds.height)
                    layer.render(in: cg)
                }
            }
        }
    }
}

/// One-line descriptions for the detail column (Dia: "Create a new tab.").
@MainActor
enum ShortcutDescriptions {
    static func text(for a: KeyAction) -> String {
        if let description = LiveFolderPluginStore.shared.entry(forCommand: a.id)?.package.manifest.command?.description { return description }
        if let t = table[a.id] { return t }
        if a.id.hasPrefix("item"), let n = a.id.dropFirst(4).first { return "Switch to the \(n). item in the sidebar. A split counts as one." }
        if a.id.hasPrefix("space"), let n = a.id.dropFirst(5).first { return "Switch to the \(n). space." }
        if a.id.hasPrefix("moveTabToSpace"), let n = a.id.dropFirst(14).first { return "Move the current tab, or a Little Window's page, to the \(n). space and switch to it." }
        return a.name + "."
    }

    private static let table: [String: String] = [
        "newTab": "Create a new tab.",
        "newWindow": "Open a new window.",
        "newIncognitoWindow": "Open a window that keeps no history, cookies or tabs once closed.",
        "newLittleWindow": "Open a small, disposable window for a quick look.",
        "reopenClosedTab": "Bring back the tab you closed last.",
        "editURL": "Open the command bar to search or enter a URL.",
        "newFolder": "Create a folder in the sidebar.",
        "newSpace": "Create a new space.",
        "closeWindow": "Close the current window.",
        "closeTab": "Closes the tab or window that’s in focus.",
        "capturePage": "Take a screenshot of the page.",
        ChatGPTCommandBar.actionID: "Compose a ChatGPT message in the Command Bar.",
        "print": "Print the page.",
        "installApp": "Make the page an app of its own, with its own window and Dock icon.",
        "notifyMe": "Have Cra check the page now and then, and tell you when what you described shows up.",
        "copyURL": "Copy the page’s URL.",
        "copyURLMarkdown": "Copy the page’s title and URL as a Markdown link.",
        "pasteAndGo": "Open the copied link as a new tab, or search the copied text. In a text field it just pastes.",
        "find": "Search for text on the page.",
        "findNext": "Jump to the next match.",
        "findPrevious": "Jump to the previous match.",
        "toggleSidebar": "Show or hide the sidebar.",
        "toggleToolbar": "Show or hide the toolbar above the page.",
        "readerMode": "Show the page’s article alone as clean text, or go back to the page.",
        "toggleDarkWebsites": "Turn Dark websites on or off: light sites drawn dark while websites are in dark mode.",
        "toggleDarkWebsiteForSite": "Draw the current site dark, or keep it light as it draws itself.",
        "stop": "Stop loading the page.",
        ExitShortcut.id: ExitShortcut.summary,
        "reload": "Reload the page.",
        "hardReload": "Reload the page, ignoring cached content.",
        "clearCache": "Clear the browser cache and reload the page.",
        "clearCookies": "Clear this site’s cookies and reload the page.",
        "clearSiteData": "Clear everything this site stores and reload the page, ignoring cached content.",
        "openPasswords": "Open this space’s saved passwords, searched for the site you’re on.",
        "toggleDeveloperMode": "Show the full URL and developer tools for this site.",
        "resetZoom": "Return the page to its actual size.",
        "zoomIn": "Make the page larger.",
        "zoomOut": "Make the page smaller.",
        "viewSource": "Show the page’s source.",
        "devTools": "Open the developer tools.",
        "inspectElement": "Open the developer tools on the Elements panel.",
        "jsConsole": "Open the developer tools on the Console panel.",
        "pictureInPicture": "Pop the playing video out into a floating window.",
        "addSplitView": "Open another page beside this one.",
        "addRightSplit": "Open another page to the right of the focused pane.",
        "addBottomSplit": "Open another page below the focused pane.",
        "closeSplitPane": "Close the focused split pane.",
        "separateFromSplit": "Move the page out of the split view into its own tab.",
        "expandSplitPane": "Give the focused split pane the window, leaving the other panes narrow.",
        "flipSplitOrientation": "Switch the split view between side by side and stacked.",
        "nextSplitPane": "Focus the next split pane.",
        "previousSplitPane": "Focus the previous split pane.",
        "focusPaneLeft": "Focus the pane to the left in the split view.",
        "focusPaneRight": "Focus the pane to the right in the split view.",
        "focusPaneUp": "Focus the pane above in the split view.",
        "focusPaneDown": "Focus the pane below in the split view.",
        "nextSpace": "Switch to the next space, or out of the Library to the first one.",
        "previousSpace": "Switch to the previous space. On the first space, go to the last one.",
        "editTheme": "Open the space’s theme editor: its colours, grain and light or dark.",
        "renameSpace": "Give the current space a new name.",
        "changeProfile": "Pick the profile the space’s sign-ins, cookies and extensions come from.",
        "deleteSpace": "Delete the current space.",
        "manageSpaces": "Open the Library’s Spaces page: every space side by side, to reorder or edit them.",
        "pinTab": "Pin the tab or unpin it.",
        "nextTab": "Switch to the next tab.",
        "previousTab": "Switch to the previous tab.",
        "recentTab": "Open the tab switcher and cycle through recent tabs, like ⌘Tab for apps.",
        "recentTabBackward": "Cycle backwards through recent tabs in the tab switcher.",
        "recentTabAllSpaces": "Open the tab switcher on recent tabs from every space. Picking one goes to its space; a quick tap goes back.",
        "recentTabAllSpacesBackward": "Cycle backwards through recent tabs from every space.",
        "clearToday": "Archive background Today tabs. Clear again to archive the last tab if it isn’t playing.",
        "favoriteTab": "Add the tab to the favorites grid.",
        "renameTab": "Give the tab a name of your own.",
        "duplicateTab": "Open a copy of the tab.",
        "newGroupWithTab": "Put the current tab in a new group in its place, with the group’s name ready to type.",
        "newTabInGroup": "Open a new tab at the end of the current tab’s group.",
        "resetTab": "Return a pinned tab to its original URL.",
        "unloadTab": "Close the open tab’s page to free memory. The tab stays, and loads again when you open it.",
        "muteTab": "Mute or unmute the tab.",
        "pauseAllMedia": "Pause the audio and video playing in every window, space and profile. Sleeping tabs stay asleep, and nothing starts playing again by itself.",
        "goBack": "Go back a page.",
        "goForward": "Go forward a page.",
        "viewArchive": "Open the browsing history of this space’s profile.",
        "openLibrary": "Open the Library.",
        "viewDownloads": "Show your downloads.",
        "promoteLittleWindow": "Move the Little Window’s or Peek’s page into the space its Open in button names.",
        "closeLittleWindows": "Close all Little Windows.",
        "settings": "Open Settings.",
        "shareCra": "Copy or share a link that helps a friend move from Arc to Cra.",
        "setDefaultBrowser": "Make Cra the default browser.",
        "importData": "Bring tabs, spaces and extensions over from Arc or Dia.",
        "connectAgent": "Let Claude, Codex, Cursor or another AI agent on this Mac use Cra.",
        "rebuildArcProfiles": "Put spaces imported from Arc back on their Arc profiles, with their sign-ins and extensions.",
        "clearBrowsingData": "Delete history, cookies and cached files with Chrome’s dialog.",
        "languageSettings": "Choose the languages websites show their pages in, for this space’s profile.",
        "checkForUpdates": "Look for a newer version of Cra.",
    ]
}
