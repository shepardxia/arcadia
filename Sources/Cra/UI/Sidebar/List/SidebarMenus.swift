import AppKit

/// The tab list's context menus (the SwiftUI rows' .contextMenu, item for item).
@MainActor
enum SidebarMenus {
    private static func menu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        return m
    }

    @discardableResult
    private static func add(_ menu: NSMenu, _ title: String, enabled: Bool = true, on: Bool? = nil, _ run: @escaping () -> Void) -> NSMenuItem {
        MenuItems.add(menu, title, enabled: enabled, on: on, run)
    }

    /// A row for a KeyBindings command, with its shortcut (MenuItems.add(_:action:)).
    @discardableResult
    private static func add(_ menu: NSMenu, action id: String, _ title: String? = nil, enabled: Bool = true, on: Bool? = nil,
                            _ run: @escaping () -> Void) -> NSMenuItem {
        MenuItems.add(menu, action: id, title: title, enabled: enabled, on: on, run)
    }

    private static func note(_ menu: NSMenu, _ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    private static func submenu(_ menu: NSMenu, _ title: String, image: NSImage? = nil) -> NSMenu {
        let sub = Self.menu()
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let image {
            let icon = image.copy() as! NSImage
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
        }
        item.submenu = sub
        menu.addItem(item)
        return sub
    }

    /// The Mac's clipboard, or with CRA_TEST_PASTEBOARD the test copy's own (AppDelegate.pasteboard).
    private static func copy(_ string: String) {
        CopyURL.put(string, on: AppDelegate.pasteboard)
    }

    /// UserDefaults key: "Never show me this again." was ticked on the share warning.
    static let skipsShareWarningKey = "skipsShareLinkWarning"

    /// Arc asks before it makes a share link (AppDialog.shareLink): Copy Link to Folder goes on,
    /// Cancel or Escape stops; ticking "Never show me this again." and going on skips it from then on.
    static func confirmShare(over window: NSWindow?, kind: String = L10n.tr("Folder"), _ share: @escaping () -> Void) {
        guard !UserDefaults.standard.bool(forKey: skipsShareWarningKey), let window = window ?? AppDialog.parentWindow else { share(); return }
        let dialog = AppDialog.shareLink(kind: kind)
        dialog.present(over: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            if dialog.isSuppressed { UserDefaults.standard.set(true, forKey: skipsShareWarningKey) }
            share()
        }
    }

    // MARK: Tab groups

    /// Arc's Tab Group Context Menu: one item, "Remove header" (the tabs stay, loose). On Open folders on cards, the
    /// group's menu as on any group (cardsGroup).
    static func tabGroup(_ id: UUID, list: SpaceListView) -> NSMenu {
        if list.store.settings.folderCards, let item = list.store.item(id) { return cardsGroup(item, list: list) }
        let menu = menu()
        if let item = list.store.item(id) { colorRow(menu, item, list: list) }
        add(menu, L10n.tr("Remove header")) { list.store.removeGroupHeader(id) }
        return menu
    }

    /// A group's menu on Open folders on cards, a folder's, a ⌘-click group's and a Tidy Tabs group's alike: Dia's rows in
    /// Dia's order (TabGroupEdits.menu), opening with Dia's color swatches (colorRow). Rename…, Share Group… and Move to ▸
    /// do what a folder's rows do. Change Icon… opens a tab's Emoji | Icon picker for a group that shows a site's logo or an
    /// icon picked for it (GroupIcon), and the folder symbols for one that shows Arc's folder. New Tab in Group opens ⌘T's
    /// bar for the group, as the + row of its preview does, and the address typed there opens at the group's end. New Group
    /// puts an empty group named Group N at the group's top, its name ready to type (SidebarStore.newGroup(inside:)).
    /// Separate Tabs leaves what the group holds loose in its place. Copy All Links copies what Copy Links does for tabs
    /// picked: each address without trackers, one per line.
    /// Close or Delete archives the group's tabs and removes it.
    private static func cardsGroup(_ item: SidebarItem, list: SpaceListView) -> NSMenu {
        let menu = menu()
        openPinnedFolderItem(menu, item, list: list)
        let group: TabGroupCards.Group = item.isTabGroup ? .tidyTabs : item.isLinkGroup ? .linkGroup : .folder
        addGroupRows(TabGroupEdits.menu(group), to: menu, item, list: list)
        return menu
    }

    /// The rows of a group's menu on cards, `sections` a separator apart.
    private static func addGroupRows(_ sections: [[TabGroupEdits.MenuRow]], to menu: NSMenu, _ item: SidebarItem, list: SpaceListView) {
        let store = list.store, ui = list.ui, actions = list.actions
        let id = item.id, pinned = store.isPinned(id)
        for (i, section) in sections.enumerated() {
            if i > 0 { menu.addItem(.separator()) }
            for row in section {
                switch row {
                case .color: colorRow(menu, item, list: list)
                case .rename: add(menu, L10n.tr("Rename…")) { ui.renamingID = id }
                case .changeIcon:
                    let showsIcon = GroupIcon.picksLikeATab(item, item: { store.item($0) }, cards: true,
                                                           siteIcons: store.settings.siteIconsOnFolders,
                                                           makerIcon: { SpaceListView.makerIcon($0, group: id, store: store) != nil })
                    add(menu, L10n.tr("Change Icon…")) { if showsIcon { list.showGroupIconPicker(id) } else { list.showFolderIconPicker(id) } }
                case .pin:
                    // A Blank Window has no Pinned to go to, and a live folder in a group never moves into Today.
                    let enabled = pinned ? TabGroupEdits.canUnpin(id, item: { store.item($0) }) : !store.isBlank(space: store.spaceID(ofItem: id))
                    add(menu, pinned ? L10n.tr("Unpin") : L10n.tr("Pin"), enabled: enabled) {
                        if pinned { store.unpinGroup(id) } else { store.pinGroup(id) }
                    }
                case .newTabInGroup: add(menu, action: "newTabInGroup", L10n.tr("New Tab in Group")) { actions.newTabInGroup(id) }
                case .newGroup:
                    add(menu, L10n.tr("New Group"), enabled: store.newGroupPlace(inside: id) != nil) {
                        if let made = store.newGroup(inside: id) { ui.renamingID = made }
                    }
                case .separateTabs: add(menu, L10n.tr("Separate Tabs")) { store.separateTabs(id) }
                case .duplicate:
                    let favicons = list.favicons
                    add(menu, L10n.tr("Duplicate")) { store.duplicateGroup(id, window: ui.windowID, copyIcon: favicons.copyCustomIcon) }
                case .copyAllLinks:
                    let urls = store.tabs(under: id).compactMap { $0.tab?.url }
                    add(menu, L10n.tr("Copy All Links"), enabled: !urls.isEmpty) {
                        copy(CleanURL.links(urls))
                        actions.showToast(L10n.tr("Copied item links"))
                    }
                case .shareGroup: shareFolderItem(menu, item, list: list)
                case .moveTo: moveToItems(menu, [id], list: list)
                case .remove:
                    add(menu, TabGroupEdits.removeRow(belowLine: !pinned, cards: true)) {
                        actions.closeGroup(id, TabGroupEdits.closesWhole(belowLine: !pinned, cards: true))
                    }
                }
            }
        }
    }

    // MARK: Tabs

    /// Arc 1.173.1's tab menu, read live 19 Nov 2026 (#600), on Today, pinned and folder rows:
    /// Copy Link, Share ▸ | Change Icon…, Rename…, Mute, Customize Page… (the open tab), Edit Pinned
    /// Page ▸ (pinned) | Add/Open in Split View, Duplicate, Move to ▸ | Archive Tab (⌥ Archive Other
    /// Tabs), Archive Tabs Below (⌥ Archive Tabs Above) on Today, Remove Pin on a pinned tab.
    static func tab(_ m: TabRowModel, list: SpaceListView) -> NSMenu {
        let store = list.store, ui = list.ui, actions = list.actions
        let id = m.id
        let menu = menu()
        let picks = ui.group(for: id, in: store)
        if picks.count > 1, picks.contains(id) { return picked(picks, clicked: id, list: list) }
        guard let item = store.item(id), let tab = item.tab else { return menu }
        let open = store.isSelected(id, window: ui.windowID)
        add(menu, action: "copyURL", L10n.tr("Copy Link")) {
            let result = CleanURL.Copy([tab.url])
            copy(result.text)
            actions.showToast(result.confirmation)
        }
        let web = URL(string: CleanURL.withoutTrackers(tab.url)).flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil }
        if let web { SharePicker.addMenu(to: menu, url: web) }
        // Arc's Share on an easel copied an arc.net link; Cra's carries the easel after its # (EaselShare).
        if let easel = Easel.id(fromURL: tab.url) {
            let toast = list.actions.showToast
            add(menu, L10n.tr("Share Easel…")) { EaselShare.share(easel, over: list.sidebarBrowserWindow ?? list.window, toast: toast) }
            add(menu, "Export Easel…") { [weak list] in
                guard let window = list?.window else { return }
                EaselExportPanel.show(over: window, document: easel, theme: store.focusedSpace(window: ui.windowID).theme)
            }
        }
        menu.addItem(.separator())
        add(menu, "Change Icon…") { [weak list] in list?.showTabIconPicker(id) }
        add(menu, action: "renameTab", L10n.tr("Rename…")) { ui.renamingID = id }
        muteItem(menu, id, tab, ui: ui, store: store, actions: actions)
        // Not in Arc's tab menu (View ▸ Cast there): Cra's, on Victor's call after an X DM (22 Nov 2026).
        if web != nil { add(menu, action: "cast", L10n.tr("Cast…")) { actions.performAction("castTab:\(id.uuidString)") } }
        if web != nil, let sid = store.spaceID(ofItem: id, window: ui.windowID), let space = store.space(sid) {
            SpaceMenu.addEngines(to: menu, tab: id, space: space, store: store, actions: actions)
        }
        // Cra's own (Max ▸ Notify Me): for this row's page, which is not always the open one.
        if PageWatchCommand.offered(url: tab.url, incognito: store.isIncognito(item: id)) {
            add(menu, action: PageWatchCommand.id, L10n.tr("Notify Me When This Page Changes…")) { actions.performAction("notifyMe:\(id.uuidString)") }
        }
        if open, web?.host != nil { add(menu, L10n.tr("Customize Page…")) { actions.performAction("newBoost") } }
        menu.addItem(.separator())
        // Arc: "Add Split View" on the open tab, "Open in Split View" on any other.
        if open {
            add(menu, action: "addSplitView", L10n.tr("Add Split View")) { actions.performAction("addSplitView") }
        } else if store.selectedTabID(window: ui.windowID) != nil, store.isInSpace(id, store.focusedSpaceID(window: ui.windowID)) {
            add(menu, L10n.tr("Open in Split View")) { actions.performAction("openInSplit:\(id.uuidString)") }
        }
        add(menu, action: "duplicateTab", L10n.tr("Duplicate")) { store.duplicateTab(id, window: ui.windowID) }
        if store.settings.folderCards { groupItems(menu, id, list: list) }
        moveToItems(menu, [id], list: list)
        containerItems(menu, [id], list: list)
        // On cards every folder is a group, and Move to Group ▸ lists each folder Move to Folder ▸ does, Today's groups
        // too, so the menu has only Dia's Move to Group ▸.
        if !store.settings.folderCards {
            moveToFolderItems(menu, id, list: list)
            newHeaderItem(menu, [id], list: list)
        }
        menu.addItem(.separator())
        // Not in Arc (Zen's Unload Tab; asked on X, Victor 5 Dec 2026): dimmed while the tab has no live page (TabUnload).
        add(menu, action: "unloadTab", L10n.tr("Unload Tab"), enabled: TabUnload.isEnabled(awake: ui.awakeTabIDs.contains(id))) {
            actions.performAction("unloadTab:\(id.uuidString)")
        }
        if m.pinned {
            // Arc's Remove Pin archives the tab (StorableArchiveItems, reason manual).
            add(menu, L10n.tr("Remove Pin")) { store.archiveTab(id, reason: .manual, window: ui.windowID) }
        } else {
            // On cards the row shows ⌘W's key and does what ⌘W does, so a group whose last tab it is goes too.
            let cards = store.settings.folderCards
            let archive = add(menu, action: "closeTab", L10n.tr("Archive Tab")) { cards ? actions.closeTabAsCommandW(id) : actions.closeTab(id) }
            alternate(add(menu, L10n.tr("Archive Other Tabs"), enabled: store.hasTodayTabs(above: id) || store.hasTodayTabs(below: id)) {
                store.archiveOtherTabs(id, window: ui.windowID)
            }, of: archive)
            let below = add(menu, L10n.tr("Archive Tabs Below"), enabled: store.hasTodayTabs(below: id)) { store.archiveTabsBelow(id, window: ui.windowID) }
            alternate(add(menu, L10n.tr("Archive Tabs Above"), enabled: store.hasTodayTabs(above: id)) { store.archiveTabsAbove(id, window: ui.windowID) }, of: below)
        }
        return menu
    }

    /// Mute / Unmute. Arc dims Mute while the tab makes no sound (#600): it is on while the page
    /// plays, and Unmute while the tab is muted.
    static func muteItem(_ menu: NSMenu, _ id: UUID, _ tab: TabData, ui: SidebarUIState, store: SidebarStore, actions: SidebarActions) {
        add(menu, action: "muteTab", tab.muted ? L10n.tr("Unmute") : L10n.tr("Mute"), enabled: tab.muted || ui.audibleTabIDs.contains(id)) {
            actions.setTabMuted(id, !tab.muted)
        }
    }

    /// Arc's ⌥ row: shown in place of `primary` while ⌥ is held.
    private static func alternate(_ item: NSMenuItem, of primary: NSMenuItem) {
        item.keyEquivalent = primary.keyEquivalent
        item.keyEquivalentModifierMask = primary.keyEquivalentModifierMask.union(.option)
        item.isAlternate = true
    }

    /// On Open folders on cards, after Duplicate as in Dia's tab menu: New Group with Tab, a group in the tab's place
    /// holding it, with its name ready to type, and Move to Group ▸, the space's groups with ✓ on the tab's own
    /// (TabGroupEdits). New Group with Tab has no key unless a person gives it one in Settings ▸ Shortcuts.
    private static func groupItems(_ menu: NSMenu, _ id: UUID, list: SpaceListView) {
        let store = list.store, ui = list.ui
        add(menu, action: "newGroupWithTab", L10n.tr("New Group with Tab"), enabled: store.newGroupPlace(with: id) != nil) {
            if let group = store.newGroup(with: id) { ui.renamingID = group }
        }
        let groups = store.groupsToMoveTo(id)
        let sub = submenu(menu, L10n.tr("Move to Group"))
        menu.items.last?.isEnabled = !groups.isEmpty
        let own = store.item(id)?.parentID
        for group in groups {
            // A group with no name is named as the sidebar draws it (SpaceListView): Untitled for a Tidy Tabs group,
            // Folder for a folder.
            let title = store.item(group).map { $0.title ?? ($0.isTabGroup ? L10n.tr("Untitled") : L10n.tr("Folder")) } ?? L10n.tr("Folder")
            add(sub, title, on: group == own) {
                guard group != own else { return }
                store.moveTabToGroup(id, group: group)
            }
        }
    }

    /// Move to Container ▸ (#1535, not in Arc; Firefox's and Ardia's tab containers): No Container, then each container with
    /// its colour, ✓ on the tab's, then New Container. The page loads again in the container's own cookies and storage.
    /// Only in a space on Default (Discussion #1749): in a space on a profile it is dimmed with the reason under it
    /// (SpaceContainerRule.menuRow), and incognito has none.
    private static func containerItems(_ menu: NSMenu, _ ids: [UUID], list: SpaceListView) {
        let store = list.store
        let rows = ids.map { store.containerMenuRow(item: $0) }
        guard rows.contains(.offered) else { return }
        offeredContainerItems(menu, ids, list: list)
    }

    private static func offeredContainerItems(_ menu: NSMenu, _ ids: [UUID], list: SpaceListView) {
        let store = list.store
        let sub = submenu(menu, L10n.tr("Move to Container"))
        let own = ids.first.flatMap { store.container(ofItem: $0)?.id }
        // The space's profile's containers (#2012); New Container makes one for that profile.
        let offered = ids.first.map { store.containersForMenu(item: $0) } ?? []
        let profileID = ids.first.flatMap { store.spaceID(ofItem: $0) }.flatMap { store.space($0)?.profileID }
        add(sub, L10n.tr("No Container"), on: own == nil) { store.moveTabs(ids, to: nil, offered: offered) }
        sub.addItem(.separator())
        for c in offered {
            MenuItems.add(sub, c.name, on: c.id == own, image: containerDot(c.color)) { store.moveTabs(ids, to: c, offered: offered) }
        }
        sub.addItem(.separator())
        add(sub, L10n.tr("New Container")) {
            let used = Set(store.tabContainers.map(\.color))
            let color = TabContainer.Color.allCases.first { !used.contains($0) } ?? .blue
            let c = store.addContainer(name: L10n.tr("Container \(offered.count + 1)"), color: color, profileID: profileID)
            store.setContainer(c.id, forTabs: ids)
        }
    }

    /// A container's colour as a menu row's dot.
    static func containerDot(_ color: TabContainer.Color, size: CGFloat = 12) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            NSColor(hex: color.hex).setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 1.5, dy: 1.5)).fill()
            return true
        }
    }

    /// Arc's Move to ▸: every space, ✓ on the tab's own, ──, New Space… (which takes the tabs along).
    private static func moveToItems(_ menu: NSMenu, _ ids: [UUID], list: SpaceListView) {
        let store = list.store, ui = list.ui, actions = list.actions
        let sub = submenu(menu, L10n.tr("Move to"))
        let own = ids.first.flatMap { store.spaceID(ofItem: $0, window: ui.windowID) }
        for s in store.orderedSpaces {
            MenuItems.add(sub, space: s, on: s.id == own) {
                guard s.id != own else { return }
                ProfileMoveDialog.ask(ids, toSpace: s.id, in: store, over: list.window) {
                    for id in ids { store.moveTab(id, toSpace: s.id, window: ui.windowID) }
                }
            }
        }
        sub.addItem(.separator())
        add(sub, L10n.tr("New Space…")) { actions.newSpaceWith(ids) }
    }

    /// Move to Folder ▸ on a tab (discussion #987, Victor's call, 1 Dec 2026; Arc's tab menu only had Move to for
    /// spaces, Zen's has this): the folders of the tab's space, each nested one indented under its parent
    /// (FolderMoveTarget.menu), the one it's in ticked, then New Folder with the tab in it, named in place
    /// (TabGroupEdits.moveToRow). On cards Move to Group ▸ (groupItems) takes its place.
    private static func moveToFolderItems(_ menu: NSMenu, _ id: UUID, list: SpaceListView) {
        let store = list.store, ui = list.ui, cards = store.settings.folderCards
        guard let space = store.spaceID(ofItem: id).flatMap(store.space) else { return }
        let sub = submenu(menu, TabGroupEdits.moveToRow(cards: cards))
        let moving = store.splitContaining(id)?.id ?? id
        let current = store.item(moving)?.parentID
        for target in FolderMoveTarget.menu(in: space, children: { store.children(of: $0) }) {
            let row = add(sub, target.name, on: target.folderID == current) {
                guard target.folderID != current else { return }
                _ = store.moveTabToFolder(id, folder: target.folderID, window: ui.windowID)
            }
            row.indentationLevel = target.depth
        }
        if !sub.items.isEmpty { sub.addItem(.separator()) }
        add(sub, TabGroupEdits.moveToNewRow(cards: cards)) { ui.renamingID = store.createFolder(with: [moving], window: ui.windowID)?.id }
    }

    private static func newHeaderItem(_ menu: NSMenu, _ ids: [UUID], list: SpaceListView) {
        let store = list.store, ui = list.ui
        guard store.tabsForNewHeader(ids) != nil else { return }

        add(menu, L10n.plural("New Header with %lld Items", one: "New Header with %lld Item", ids.count)) {
            guard let window = list.window ?? AppDialog.parentWindow else { return }
            let dialog = AppDialog(title: L10n.tr("New Tab Header"), actions: [DialogAction(L10n.tr("Create")), .cancel],
                                   input: "", placeholder: L10n.tr("Header name"), requiresInput: true)
            dialog.present(over: window) { response in
                guard response == .alertFirstButtonReturn else { return }
                if store.createTabHeader(named: dialog.input ?? "", with: ids) != nil {
                    ui.clearPicks()
                }
            }
        }
    }

    /// The menu on a tab that is one of several picked with ⌘/⇧-click (#356): Arc's rows for every
    /// pick at once, from PickedTabsMenu. `ids` are the picks in sidebar order, `clicked` the row.
    static func picked(_ ids: [UUID], clicked: UUID, list: SpaceListView) -> NSMenu {
        let store = list.store, ui = list.ui, actions = list.actions
        let menu = menu()
        let tabs = ids.compactMap { id in store.item(id)?.tab.map { (id, $0) } }
        let folders = ids.filter { store.item($0)?.isFolder == true }
        // Copy Links and Share take a picked folder's tabs too (#1972).
        let links = ids.flatMap { id in store.item(id)?.isFolder == true ? store.tabs(under: id).compactMap(\.tab) : store.item(id)?.tab.map { [$0] } ?? [] }
        let picks = PickedTabsMenu.Picks(count: ids.count, anyEasel: tabs.contains { Easel.id(fromURL: $0.1.url) != nil },
                                         clickedInToday: !store.isPinned(clicked),
                                         allMuted: !tabs.isEmpty && tabs.allSatisfy { $0.1.muted },
                                         anySound: tabs.contains { $0.1.muted || ui.audibleTabIDs.contains($0.0) },
                                         anyInSplit: ids.contains { store.splitContaining($0) != nil },
                                         paneLimit: store.splitPaneLimit, cards: store.settings.folderCards, anyFolder: !folders.isEmpty)
        for (i, section) in PickedTabsMenu.shown(for: picks).enumerated() {
            if i > 0 { menu.addItem(.separator()) }
            for row in section {
                let title = PickedTabsMenu.title(row, for: picks), enabled = PickedTabsMenu.isEnabled(row, for: picks)
                switch row {
                case "copyLinks":
                    // What ⇧⌘C copies with tabs picked (#322): each link without trackers, one per line.
                    add(menu, title, enabled: !links.isEmpty) {
                        copy(CleanURL.links(links.map(\.url)))
                        actions.showToast(L10n.tr("Copied item links"))
                    }
                case "share":
                    // Arc's Share N Items… copied an arc.net folder link ("Copied Folder URL"); Cra's link
                    // carries the picks after its #, as Share Folder… does (FolderShareLink, #357).
                    let link = FolderShareLink.url(for: FolderShareLink.picked(ids.compactMap(store.item)) { store.children(of: $0) })
                    add(menu, title, enabled: link != nil) {
                        guard let link else { return }
                        confirmShare(over: list.sheetWindow) {
                            copy(link)
                            actions.showToast(L10n.tr("Copied Folder URL"))
                        }
                    }
                case "mute":
                    add(menu, title, enabled: enabled) {
                        for (id, _) in tabs {
                            actions.setTabMuted(id, !picks.allMuted)
                        }
                    }
                case "openInSplitView":
                    add(menu, title, enabled: enabled) {
                        guard ids.allSatisfy({ store.isInSpace($0, list.spaceID) && store.splitContaining($0) == nil }),
                              let split = store.createSplit(with: ids, window: ui.windowID) else { return }
                        ui.clearPicks()
                        store.selectTab(store.paneID(for: ids[0], in: split) ?? ids[0], window: ui.windowID)
                    }
                case "duplicate":
                    add(menu, title) { for id in ids { store.duplicateTab(id, window: ui.windowID) } }
                case "moveTo":
                    // Arc: the spaces, the picks' own checked, then New Space… (which takes them along).
                    let sub = submenu(menu, title)
                    let own = store.spaceID(ofItem: ids[0], window: ui.windowID)
                    for s in store.orderedSpaces {
                        MenuItems.add(sub, space: s, on: s.id == own) {
                            guard s.id != own else { return }
                            ProfileMoveDialog.ask(ids, toSpace: s.id, in: store, over: list.window) {
                                for id in PickedTabsMenu.moveOrder(ids.map { ($0, store.isPinned($0)) }) {
                                    store.moveTab(id, toSpace: s.id, window: ui.windowID)
                                }
                                ui.clearPicks()
                            }
                        }
                    }
                    sub.addItem(.separator())
                    add(sub, L10n.tr("New Space…")) { actions.newSpaceWith(ids) }
                case "newFolder" where picks.cards:
                    // On cards Dia's group in the first pick's place, in Today unless every pick is pinned, its name ready
                    // to type, as New Group with Tab makes one.
                    add(menu, title, enabled: store.newGroupPlace(with: ids) != nil) {
                        if let group = store.newGroup(with: ids) { ui.renamingID = group }
                    }
                case "newFolder":
                    add(menu, title, enabled: !store.isBlank(space: list.spaceID)) {
                        guard store.focusedSpaceID(window: ui.windowID) == list.spaceID else { return }
                        store.withPinningWindow(ui.windowID) {
                            if let folder = store.createFolder(with: ids, window: ui.windowID) { ui.renamingID = folder.id }
                        }
                    }
                    newHeaderItem(menu, ids, list: list)
                case "archive":
                    // Arc archives every pick, pinned ones too, without asking; a Today tab goes as ⌘W does, and on cards
                    // takes a group whose last tab it is, as ⌘W over the picks does. With folders picked it is Delete: each
                    // folder goes as its Delete Folder does, its tabs archived (#1972).
                    add(menu, title) {
                        let open = store.selectedTabID(window: ui.windowID)
                        let cards = store.settings.folderCards
                        for id in folders { store.deleteFolder(id) }
                        let tabIDs = ids.filter { !folders.contains($0) && store.item($0) != nil }
                        for id in tabIDs.filter({ $0 != open }) + tabIDs.filter({ $0 == open }) {
                            if store.isPinned(id) {
                                store.archiveTab(id, reason: .manual, window: ui.windowID)
                            } else if cards {
                                actions.closeTabAsCommandW(id)
                            } else {
                                actions.closeTab(id)
                            }
                        }
                        ui.clearPicks()
                    }
                default:
                    // Change Icon… and Archive Tabs Below: dimmed, as Arc draws them for several tabs.
                    add(menu, title, enabled: enabled) {}
                }
            }
        }
        return menu
    }

    static func pinnedURLItems(_ menu: NSMenu, _ id: UUID, navigatedAway: Bool, store: SidebarStore, actions: SidebarActions) {
        let sub = submenu(menu, "Edit Pinned Page")
        add(sub, L10n.tr("Replace Pinned URL with Current"), enabled: navigatedAway) { store.setPinnedHomeToCurrent(id) }
        add(sub, "Edit…") { actions.editPinnedURL(id) }
    }

    // MARK: Folders

    private static func iconColor(_ menu: NSMenu, _ item: SidebarItem, list: SpaceListView) {
        let sub = submenu(menu, L10n.tr("Icon Color"))
        let id = item.id
        for (title, style) in [(L10n.tr("Auto"), FolderIconStyle?.none), (L10n.tr("White"), .white), (L10n.tr("Black"), .black)] {
            add(sub, title, on: item.folderIcon == style) { list.store.setFolderIcon(style, for: id) }
        }
    }

    /// Open folders on cards: Dia's 8 color swatches at the top of a group's menu, then the ring for a color of its own,
    /// a separator under them. The color the group draws is ringed, its own or the one it inherits (GroupColorSwatches);
    /// a pick saves it as the group's own, in a group inside a group too, as Dia allows, and a second click on its own
    /// color removes it (GroupColor.clicked). The ring opens the picker beside the group (showGroupColorPicker). With
    /// cards off the menu has no swatches, as Arc's.
    private static func colorRow(_ menu: NSMenu, _ item: SidebarItem, list: SpaceListView) {
        let store = list.store, id = item.id
        guard store.settings.folderCards else { return }
        let row = NSMenuItem(title: L10n.tr("Color"), action: nil, keyEquivalent: "")
        row.view = GroupColorSwatches(current: GroupColor.drawn(id, cards: true, item: { store.item($0) }), own: item.groupColor,
                                      pick: { store.setGroupColor(GroupColor.clicked($0, own: store.item(id)?.groupColor), for: id) },
                                      custom: { [weak list] in list?.showGroupColorPicker(id) })
        menu.addItem(row)
        menu.addItem(.separator())
    }

    /// Share Folder… on a folder: Arc's copied an arc.net link ("Copied Folder URL"); Cra's link carries the folder after
    /// its #, so nothing is stored anywhere (FolderShareLink, #357). On Open folders on cards it is Share Group…, and its
    /// question and toast say Group too (TabGroupEdits.shareRow).
    private static func shareFolderItem(_ menu: NSMenu, _ item: SidebarItem, list: SpaceListView) {
        let store = list.store, cards = store.settings.folderCards
        let link = FolderShareLink.url(for: FolderShareLink.folder(item) { store.children(of: $0) })
        let toast = list.actions.showToast
        let kind = TabGroupEdits.containerName(cards: cards)
        add(menu, TabGroupEdits.shareRow(cards: cards), enabled: link != nil) {
            guard let link else { return }
            confirmShare(over: list.sheetWindow, kind: kind) {
                copy(link)
                toast(L10n.tr("Copied \(kind) URL"))
            }
        }
    }

    private static func openPinnedFolderItem(_ menu: NSMenu, _ item: SidebarItem, list: SpaceListView) {
        let store = list.store
        guard item.isFolder, PinnedTabOpening.isInPinned(item.id, item: { store.item($0) }) else { return }
        let tabs = PinnedTabOpening.folderTabs(item.id) { store.item($0) }
        add(menu, L10n.tr("Open All in New Tabs"), enabled: !tabs.isEmpty) {
            store.openPinnedFolderInToday(item.id, window: list.ui.windowID)
        }
        menu.addItem(.separator())
    }

    /// Arc's folder menu. On Open folders on cards, the group's menu as on any group (cardsGroup).
    static func folder(_ item: SidebarItem, list: SpaceListView) -> NSMenu {
        if list.store.settings.folderCards { return cardsGroup(item, list: list) }
        let store = list.store, ui = list.ui
        let id = item.id
        let menu = menu()
        // Arc's Share Folder… copied an arc.net link ("Copied Folder URL"); Cra's link carries the
        // folder after its #, so nothing is stored anywhere (FolderShareLink, #357).
        let link = FolderShareLink.url(for: FolderShareLink.folder(item) { store.children(of: $0) })
        let toast = list.actions.showToast
        add(menu, "Share Folder…", enabled: link != nil) {
            guard let link else { return }
            confirmShare(over: list.sidebarBrowserWindow ?? list.window) {
                copy(link)
                toast("Copied Folder URL")
            }
        }
        menu.addItem(.separator())
        if let pasted = SpaceListView.link(on: .general) {
            add(menu, "Paste as New Tab") {
                guard let sid = store.spaceID(ofItem: id, window: ui.windowID), store.item(id)?.isFolder == true else { return }
                store.createTab(url: pasted.url, title: pasted.title, in: sid, select: false, parent: id, index: 0, window: ui.windowID)
                store.setExpanded(id, true, window: list.ui.windowID)
            }
        }
        add(menu, "New Nested Folder…") {
            guard store.item(id)?.isFolder == true else { return }
            let f = store.createFolder(named: L10n.tr("New Folder"), in: id, index: 0, window: list.ui.windowID)
            store.setExpanded(id, true, window: list.ui.windowID)
            ui.renamingID = f.id
        }
        if let sid = store.spaceID(ofItem: id, window: ui.windowID), !store.isStandalone(space: sid) {
            add(menu, "Turn “\(item.displayTitle)” into Space") {
                guard let owner = store.spaceOrder.firstIndex(of: sid) else { return }
                store.turnFolderIntoSpace(id, at: owner + 1, window: ui.windowID)
            }
        }
        let links = store.tabs(under: id).compactMap { child -> (title: String, url: String)? in
            guard let tab = child.tab else { return nil }
            let url = store.hasPage(child.id) || tab.savedURL.isEmpty ? tab.url : tab.savedURL
            guard !url.isEmpty else { return nil }
            return (child.title ?? tab.savedTitle, url)
        }
        add(menu, "Copy All Links", enabled: !links.isEmpty) { copy(links.map(\.url).joined(separator: "\n")) }
        add(menu, "Copy All Links as Markdown", enabled: !links.isEmpty) {
            copy(links.map { "- [\($0.title)](\($0.url))" }.joined(separator: "\n"))
        }
        menu.addItem(.separator())
        add(menu, "Change Icon…") { list.showFolderIconPicker(id) }
        add(menu, "Rename…") { ui.renamingID = id }
        menu.addItem(.separator())
        add(menu, L10n.tr("Duplicate")) { store.duplicateFolder(id) }
        moveToItems(menu, [id], list: list)
        menu.addItem(.separator())
        add(menu, "Delete") { store.deleteFolder(id) }
        return menu
    }

    /// The live folder's menu (Arc: SidebarMenu+ListContextMenu liveFolderContextMenu). On Open folders on cards, Dia's
    /// color swatches above it (colorRow).
    static func liveFolder(_ item: SidebarItem, list: SpaceListView) -> NSMenu {
        let store = list.store, ui = list.ui, actions = list.actions
        let manager = LiveFolderManager.shared
        let id = item.id
        let live = item.liveFolder ?? LiveFolderData()
        let words = live.plugin?.localized
        let menu = menu()
        colorRow(menu, item, list: list)
        let entry = LiveFolderPluginStore.shared.entry(for: live)
        let requests = submenu(menu, entry?.shown.menuTitle ?? item.title ?? L10n.tr("Live Folder"), image: entry?.icon)
        note(requests, manager.refreshing.contains(id) ? L10n.tr("Updating…") : LiveFolderText.lastUpdate(live))
        if let detail = live.plugin?.detailLabel { note(requests, detail) }
        if let intervals = entry?.shown.refreshIntervals, !intervals.isEmpty {
            let sub = submenu(requests, L10n.tr("Fetch Interval"))
            let defaultInterval = entry?.shown.defaultRefreshInterval ?? LiveFolderManager.refreshInterval
            let current = live.effectiveRefreshInterval(default: defaultInterval)
            for seconds in intervals {
                add(sub, LiveFolderRefreshInterval.title(for: seconds), on: abs(current - seconds) < 1) {
                    store.updateLiveFolder(id) { $0.refreshInterval = seconds }
                    manager.refreshStale()
                }
            }
        }
        add(requests, L10n.tr("Refresh")) { manager.refresh(id) }
        if !(entry?.shown.filters ?? []).isEmpty {
            requests.addItem(.separator())
            for filter in entry?.shown.filters ?? [] {
                let on = live.plugin?.filters.contains(filter.id) == true
                add(requests, filter.title, on: on) {
                    store.updateLiveFolder(id) { live in
                        if on { live.plugin?.filters.removeAll { $0 == filter.id } }
                        else { live.plugin?.filters.append(filter.id) }
                    }
                    manager.refresh(id, force: true)
                }
            }
        }
        if let groups = entry?.shown.optionGroups, !groups.isEmpty {
            requests.addItem(.separator())
            for group in groups {
                let selected = live.plugin?.selectedOption(for: group)
                let sub = submenu(requests, group.title)
                for choice in group.choices {
                    add(sub, choice.title, on: selected == choice.id) {
                        store.updateLiveFolder(id) { $0.plugin?.settings[group.id] = choice.id }
                        manager.refresh(id, force: true)
                    }
                }
            }
        }
        let repos = store.liveRepositories(id, fetched: manager.repositories[id])
        if !repos.isEmpty, let groups = entry?.shown.groups {
            requests.addItem(.separator())
            let sub = submenu(requests, groups.title)
            note(sub, groups.description)
            sub.addItem(.separator())
            for repo in repos {
                let shown = !live.filter.isRepositoryHidden(repo)
                add(sub, repo, on: shown) {
                    store.updateLiveFolder(id) { l in
                        l.filter.setRepository(repo, hidden: shown)
                    }
                    manager.refresh(id, force: true)
                }
            }
        }
        // Arc's Single Sign-On ▸ Required (toggleSSO, after Repositories): off, organisations behind SSO stop
        // holding the folder back (#1279). Shown while some do, and while it's off so it can go back on.
        if let toggle = entry?.shown.signInSwitch, let plugin = live.plugin,
           !plugin.signInRequired || plugin.snapshot?.warning != nil || plugin.snapshot?.actions.isEmpty == false {
            requests.addItem(.separator())
            let sub = submenu(requests, toggle.title)
            if let message = toggle.note { note(sub, message) }
            let required = plugin.signInRequired
            add(sub, toggle.item, on: required) {
                store.updateLiveFolder(id) { $0.plugin?.signInRequired = !required }
                manager.refresh(id, force: true)
            }
        }
        if live.lastError == .notSignedIn, let signIn = words?.signIn {
            requests.addItem(.separator())
            add(requests, signIn.title) { actions.openURL(signIn.url) }
        } else if let plugin = words, !plugin.heldBackActions.isEmpty {
            requests.addItem(.separator())
            if let message = plugin.snapshot?.actionMessage { note(requests, message) }
            for action in plugin.heldBackActions { add(requests, action.title) { actions.openURL(action.url) } }
        }
        menu.addItem(.separator())
        let spaces = submenu(menu, L10n.tr("Move to"))
        for space in store.orderedSpaces {
            let current = store.isInSpace(id, space.id)
            MenuItems.add(spaces, space: space, on: current) {
                guard !current else { return }
                ProfileMoveDialog.ask([id], toSpace: space.id, in: store, over: list.window) {
                    store.moveTab(id, toSpace: space.id, window: ui.windowID)
                }
            }
        }
        menu.addItem(.separator())
        iconColor(menu, item, list: list)
        add(menu, L10n.tr("Rename…")) { ui.renamingID = id }
        add(menu, L10n.tr("Copy All Links as Markdown"), enabled: !item.children.isEmpty) {
            let lines = store.tabs(under: id).compactMap { c in
                c.tab.map { "- " + CleanURL.markdown(title: c.displayTitle, url: $0.liveItemURL ?? $0.url) }
            }
            copy(lines.joined(separator: "\n"))
        }
        menu.addItem(.separator())
        let window = list.sheetWindow
        add(menu, L10n.tr("Delete Live Folder")) { confirmDeleteLiveFolder(item, store: store, in: window) }
        return menu
    }

    /// Arc asks first ("Delete your %@ Live Folder?") and says how to get it back, in its own words.
    static func confirmDeleteLiveFolder(_ item: SidebarItem, store: SidebarStore, in window: NSWindow? = nil) {
        let alert = AppDialog(title: L10n.tr("Delete your \(item.title ?? L10n.tr("Pull Requests")) Live Folder?"),
                              message: L10n.tr("You can restore this folder at any time by right-clicking the sidebar."),
                              actions: [DialogAction(L10n.tr("Delete Folder"), role: .destructive), .cancel])
        let id = item.id
        if let window = window ?? AppDialog.parentWindow {
            alert.present(over: window) { if $0 == .alertFirstButtonReturn { store.deleteFolder(id) } }
        } else if alert.runModal() == .alertFirstButtonReturn {
            store.deleteFolder(id)
        }
    }

    /// Arc asks first, in these words (#2320): nothing brings a cleared archive back.
    static func confirmClearArchive(_ store: SidebarStore, in window: NSWindow? = nil) {
        let alert = AppDialog.archiveClearing()
        if let window = window ?? AppDialog.parentWindow {
            alert.present(over: window) { if $0 == .alertFirstButtonReturn { store.clearArchive() } }
        } else if alert.runModal() == .alertFirstButtonReturn {
            store.clearArchive()
        }
    }

    // MARK: Splits

    static func addLiveFolderPlugins(to menu: NSMenu, space: UUID, store: SidebarStore, window: NSWindow?) {
        let registry = LiveFolderPluginStore.shared
        for entry in registry.entries.values.sorted(by: { $0.package.manifest.name < $1.package.manifest.name }) {
            let existing = store.liveFolders.filter { store.isInSpace($0.id, space) && $0.liveFolder?.plugin?.id == entry.package.manifest.id }
                .sorted { ($0.liveFolder?.plugin?.instanceLabel ?? "") < ($1.liveFolder?.plugin?.instanceLabel ?? "") }
            if entry.presentation.setup == nil {
                add(menu, entry.shownName, enabled: !store.isStandalone(space: space), on: !existing.isEmpty) {
                    if let folder = existing.first { confirmDeleteLiveFolder(folder, store: store, in: window) }
                    else { addPluginFolder(entry, space: space, store: store, window: window) }
                }
            } else {
                for folder in existing {
                    add(menu, folder.liveFolder?.plugin?.instanceLabel ?? entry.shownName, on: true) {
                        confirmDeleteLiveFolder(folder, store: store, in: window)
                    }
                }
                add(menu, entry.shownName + "…", enabled: !store.isStandalone(space: space) && window != nil) {
                    addPluginFolder(entry, space: space, store: store, window: window)
                }
            }
        }

    }

    static func addPluginFolder(_ entry: LiveFolderPluginStore.Entry, space: UUID, store: SidebarStore, window: NSWindow?) {
        let owner = (window?.windowController as? MainWindowController)?.windowID ?? store.activeWindowID
        func create(_ settings: [String: String]) {
            Task {
                do {
                    var configuration = try LiveFolderManager.configuration(entry: entry, settings: settings,
                        filters: entry.presentation.filters.filter(\.enabledByDefault).map(\.id))
                    try await LiveFolderManager.shared.updateSignIn(&configuration, entry: entry)
                    guard let folder = store.createPluginFolder(configuration, title: entry.shown.folderTitle, inSpace: space,
                        legacySource: entry.package.manifest.legacySource) else { return }
                    if let interval = entry.presentation.defaultRefreshInterval {
                        store.updateLiveFolder(folder.id) { $0.refreshInterval = interval }
                    }
                    store.setExpanded(folder.id, true, window: owner)
                    LiveFolderManager.shared.refresh(folder.id, force: true)
                } catch { AppDialog(title: L10n.tr("Could not add live folder"), message: error.localizedDescription).runModal(over: window) }
            }
        }
        guard let setup = entry.shown.setup else { create([:]); return }
        guard let window else { return }
        let dialog = AppDialog(title: setup.title, message: setup.message,
            actions: [DialogAction(L10n.tr("Add Folder")), .cancel], input: "", placeholder: setup.placeholder,
            icon: .none, width: 496, buttonSpacing: 30, buttonOutset: 0)
        dialog.present(over: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let input = (dialog.input ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let address = LiveFolderPluginConfiguration.normalizedAddress(input.isEmpty ? setup.defaultValue : input,
                                                                                   allowQuery: setup.allowQuery == true) else {
                DispatchQueue.main.async { AppDialog(title: setup.invalidTitle, message: setup.invalidMessage).runModal(over: window) }
                return
            }
            create([setup.key: address])
        }
    }

    private static let splitArtwork = Bundle.main.url(forResource: "ARC_ContextMenus", withExtension: "bundle").flatMap(Bundle.init(url:))

    @discardableResult
    private static func addShareSplit(to menu: NSMenu, children: [UUID], store: SidebarStore, actions: SidebarActions, window: NSWindow?) -> NSMenuItem {
        // Arc stores the split on arc.net; Cra's link carries the panes after its #, as Share Folder… does.
        let link = FolderShareLink.url(for: FolderShareLink.picked(children.compactMap(store.item)))
        return add(menu, "Share Split View…") {
            guard let link else { actions.showToast("No web pages to share"); return }
            confirmShare(over: window, kind: "Split View") {
                copy(link)
                actions.showToast("Copied Folder URL")
            }
        }
    }

    /// The pane toolbar's menu, read on Arc 1.174 in both orientations.
    static func splitPane(_ id: UUID, store: SidebarStore, actions: SidebarActions, window: NSWindow?) -> NSMenu? {
        guard store.item(id)?.isTab == true else { return nil }
        let menu = menu()
        func icon(_ name: String, fallback: String) -> NSImage? {
            splitArtwork?.image(forResource: name) ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
        }
        func addDirections(_ orientation: SplitOrientation, enabled: Bool = true) {
            for side in PaneSplitDirection.allCases where side.axis == orientation {
                let item = add(menu, side.title, enabled: enabled) {
                    actions.addAdjacentPane(id, side.before, side.axis)
                }
                item.image = icon("icon-split-add-" + side.rawValue.lowercased(), fallback: "plus")
            }
        }
        guard let split = store.splitContaining(id), let index = split.children.firstIndex(of: id) else {
            addDirections(.horizontal)
            menu.addItem(.separator())
            addDirections(.vertical)
            return menu
        }
        let vertical = split.split?.orientation == .vertical
        let tree = split.split?.arrangement
        let frames = tree?.geometry(ids: split.children, size: window?.contentView?.bounds.size ?? CGSize(width: 1200, height: 800)).layout.frames
        let axes: [SplitOrientation] = tree == nil ? [vertical ? .vertical : .horizontal] : [.horizontal, .vertical]
        for axis in axes {
            for before in [true, false] {
                let direction = axis == .vertical ? (before ? "Up" : "Down") : (before ? "Left" : "Right")
                let side = axis == .vertical ? (before ? "top" : "bottom") : direction.lowercased()
                let neighbor: UUID?
                if let frames {
                    neighbor = SplitArrangement.neighbor(of: id, along: axis, before: before, ids: split.children, frames: frames)
                } else {
                    let next = before ? index - 1 : index + 1
                    neighbor = split.children.indices.contains(next) ? split.children[next] : nil
                }
                let item = add(menu, "Move " + direction, enabled: neighbor != nil) {
                    if let neighbor { store.swapPanes(id, neighbor, in: split.id) }
                }
                item.image = icon("icon-split-move-" + side, fallback: "arrow." + direction.lowercased())
            }
        }
        menu.addItem(.separator())
        addDirections(.horizontal, enabled: split.children.count < store.splitPaneLimit)
        addDirections(.vertical, enabled: split.children.count < store.splitPaneLimit)
        menu.addItem(.separator())
        add(menu, "Separate Tab from Split") { actions.separatePane(id) }.image =
            icon(vertical ? "icon-separate-from-split-menu-bottom" : "icon-separate-from-split", fallback: "arrow.down.left")
        add(menu, vertical ? "Convert to Horizontal Split View" : "Convert to Vertical Split View") {
            store.flipSplitOrientation(split.id)
        }.image = icon(vertical ? "icon-split-horizontal" : "icon-split-vertical", fallback: vertical ? "rectangle.split.2x1" : "rectangle.split.1x2")
        menu.addItem(.separator())
        addShareSplit(to: menu, children: split.children, store: store, actions: actions, window: window).image =
            icon(vertical ? "icon-split-share-vertical" : "icon-split-share-horizontal", fallback: "square.and.arrow.up")
        return menu
    }

    /// Arc 1.173.1's split menu, read live 19 Nov 2026 (#600): Share Split View… | Separate All Tabs,
    /// Add Tab…, Convert to Vertical/Horizontal Split View | Tab Options, a submenu per pane | Reset
    /// Name and Icon (named or with an icon), Change Icon…, Rename… | Duplicate, Move to ▸ | in Today
    /// Archive Item (⌥ Archive Other Tabs) and Archive Tabs Below (⌥ Archive Tabs Above), pinned
    /// Archive Item and Close while it's open. It is pinned with Pin Tab (⌘D) or by dragging.
    static func split(_ m: SplitRowModel, list: SpaceListView) -> NSMenu {
        split(m.id, panes: m.cells.map { ($0.id, $0.title) }, open: m.selected, store: list.store, ui: list.ui, actions: list.actions,
              window: list.sidebarBrowserWindow ?? list.window, changeIcon: { [weak list] in list?.showSplitIconPicker(m.id) })
    }

    /// A split's menu, from its sidebar row or its favorite tile. `changeIcon` shows the icon picker
    /// where the split is drawn. A favorite tile gives its own last rows (`favoriteRows`), and its icon and name rows come
    /// right after Share, both where a page's favorite has them.
    static func split(_ id: UUID, panes: [(id: UUID, title: String)], open: Bool, store: SidebarStore, ui: SidebarUIState,
                      actions: SidebarActions, window: NSWindow? = nil, changeIcon: @escaping () -> Void,
                      favoriteRows: ((NSMenu) -> Void)? = nil) -> NSMenu {
        let menu = menu()
        let children = panes.map(\.id)
        addShareSplit(to: menu, children: children, store: store, actions: actions, window: window)
        menu.addItem(.separator())
        if favoriteRows != nil { splitIconAndName(menu, id, store: store, ui: ui, actions: actions, changeIcon: changeIcon) }
        add(menu, L10n.tr("Separate All Tabs")) { store.separateAll(id) }
        // Arc greys it out while the split is closed (no pane to add next to).
        add(menu, action: "addSplitView", L10n.tr("Add Tab…"), enabled: open && children.count < store.splitPaneLimit) {
            if let first = children.first {
                actions.focusPane(first)
                actions.performAction("addSplitView")
            }
        }
        add(menu, action: "flipSplitOrientation",
            store.item(id)?.split?.orientation == .vertical ? L10n.tr("Convert to Horizontal Split View") : L10n.tr("Convert to Vertical Split View")) {
            store.flipSplitOrientation(id)
        }
        menu.addItem(.separator())
        note(menu, L10n.tr("Tab Options"))
        for c in panes {
            paneItems(submenu(menu, c.title), c.id, store: store, ui: ui, actions: actions)
        }
        menu.addItem(.separator())
        if favoriteRows == nil { splitIconAndName(menu, id, store: store, ui: ui, actions: actions, changeIcon: changeIcon) }
        add(menu, L10n.tr("Duplicate")) { store.duplicateSplit(id, window: ui.windowID) }
        let spaces = submenu(menu, L10n.tr("Move to"))
        for s in store.orderedSpaces {
            let current = store.isInSpace(id, s.id)
            MenuItems.add(spaces, space: s, on: current) {
                guard !current else { return }
                ProfileMoveDialog.ask([id], toSpace: s.id, in: store, over: nil) {
                    store.moveTab(id, toSpace: s.id, window: ui.windowID)
                }
            }
        }
        spaces.addItem(.separator())
        add(spaces, L10n.tr("New Space…")) { actions.newSpaceWith([id]) }
        menu.addItem(.separator())
        let archive = add(menu, L10n.tr("Archive Item")) { store.archiveTabs(children, reason: .manual, window: ui.windowID) }
        if store.isPinned(id) {
            if open, let pane = children.first { add(menu, L10n.tr("Close")) { actions.closeTab(pane) } }
        } else if let pane = children.first {
            alternate(add(menu, L10n.tr("Archive Other Tabs"), enabled: store.hasTodayTabs(above: pane) || store.hasTodayTabs(below: pane)) {
                store.archiveOtherTabs(pane, window: ui.windowID)
            }, of: archive)
            let below = add(menu, L10n.tr("Archive Tabs Below"), enabled: store.hasTodayTabs(below: pane)) { store.archiveTabsBelow(pane, window: ui.windowID) }
            alternate(add(menu, L10n.tr("Archive Tabs Above"), enabled: store.hasTodayTabs(above: pane)) { store.archiveTabsAbove(pane, window: ui.windowID) }, of: below)
        }
        favoriteRows?(menu)
        return menu
    }

    /// A split's Reset Name and Icon (named or with an icon), Change Icon… and Rename…, and the line under them. A favorite
    /// tile has Reset after Change Icon…, where a page's favorite has Use Site Icon.
    private static func splitIconAndName(_ menu: NSMenu, _ id: UUID, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions,
                                         changeIcon: @escaping () -> Void) {
        let favorite = store.isFavorite(id)
        if favorite { add(menu, L10n.tr("Change Icon…")) { changeIcon() } }
        // Arc's way back to the panes from a renamed split or one with an icon.
        if store.item(id)?.title != nil || store.item(id)?.split?.icon != SpaceIcon.none {
            add(menu, L10n.tr("Reset Name and Icon")) { store.resetSplitNameAndIcon(id) }
        }
        if !favorite { add(menu, L10n.tr("Change Icon…")) { changeIcon() } }
        // A favorite split's tile has no name to edit in place: Arc's Rename Tab… dialog (#1372).
        if TabRenameDialog.asks(isFavorite: favorite) {
            add(menu, L10n.tr("Rename…")) { actions.performAction("renameFavorite:\(id.uuidString)") }
        } else {
            add(menu, L10n.tr("Rename…")) { ui.renamingID = id }
        }
        menu.addItem(.separator())
    }

    /// One pane's submenu under "Tab Options" (Arc: childItem(id, …)): Separate from Split View |
    /// Share ▸, Mute (dimmed while silent), Copy Link, Copy link as Markdown | Archive Item.
    private static func paneItems(_ menu: NSMenu, _ id: UUID, store: SidebarStore, ui: SidebarUIState, actions: SidebarActions) {
        guard let tab = store.item(id)?.tab else { return }
        // No shortcut glyphs: every pane has this submenu, and the keys act on the focused one.
        add(menu, L10n.tr("Separate from Split View")) { store.separateFromSplit(id) }
        menu.addItem(.separator())
        if let url = SerializedURL.parse(CleanURL.withoutTrackers(tab.url)), url.scheme?.hasPrefix("http") == true {
            SharePicker.addMenu(to: menu, url: url)
        }
        add(menu, tab.muted ? L10n.tr("Unmute") : L10n.tr("Mute"), enabled: tab.muted || ui.audibleTabIDs.contains(id)) {
            actions.setTabMuted(id, !tab.muted)
        }
        add(menu, L10n.tr("Copy Link")) { copy(CleanURL.withoutTrackers(tab.url)) }
        add(menu, L10n.tr("Copy link as Markdown")) {
            copy(CleanURL.markdown(title: store.item(id)?.displayTitle ?? tab.savedTitle, url: tab.url))
        }
        menu.addItem(.separator())
        add(menu, L10n.tr("Archive Item")) { store.archiveTab(id, reason: .manual, window: ui.windowID) }
    }

    // MARK: The list

    static func spaceList(_ list: SpaceListView) -> NSMenu {
        let store = list.store, actions = list.actions
        let space = list.spaceID
        let menu = menu()
        // Arc's sidebar menu starts with the space's look, as the header's does (#170).
        if let s = store.space(space) {
            if let header = list.header, !store.hidesSpaceHeader(space) {
                add(menu, "Change Space Icon…") { [weak header] in if let header { actions.changeSpaceIcon(s, header) } }
                add(menu, "Rename Space…") { [weak header] in header?.beginRename() }
            }
            add(menu, "Edit Theme Color…") { actions.editSpaceTheme(s) }
            menu.addItem(.separator())
        }
        add(menu, action: "newTab", "New Tab") { actions.openCommandBar(.newTab) }
        add(menu, action: "newFolder") { actions.performAction("newFolder") }
        let liveFolders = submenu(menu, "Live Folders")
        addLiveFolderPlugins(to: liveFolders, space: space, store: store, window: list.sidebarBrowserWindow ?? list.window)
        menu.addItem(.separator())
        if let s = store.space(space), !store.children(of: s.todayContainerID).isEmpty {
            add(menu, action: "clearToday") { list.actions.clearToday(space) }
        }
        if let s = store.space(space) {
            add(menu, action: "editSpace") { actions.editSpace(s) }
        }
        // With the header hidden (one space), its menu items live here.
        if store.hidesSpaceHeader(space) {
            add(menu, "Show Space Header") { store.settings.showSpaceHeaderOnSingleSpace = true }
        }
        return menu
    }
}
