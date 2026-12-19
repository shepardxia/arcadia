import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The command bar: opening it, what it suggests, and what a commit does.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: Command bar

    /// `fromSidebarAddress`: a click on the sidebar's address, which opens Arc's panel hanging from it
    /// (#663); ⌘L and the rest keep the centred bar.
    /// Arc's ⌥⌘G (gptMessage, #828): the ⌘T bar scoped to ChatGPT, or the plain bar with the switch off.
    func newChatGPTMessage() {
        let scope = { [weak self] in
            guard let self, self.commandBar.isOpen,
                  ChatGPTCommandBar.newMessage(enabled: self.store.settings.chatGPTInCommandBar) == .scopedToChatGPT else { return }
            self.commandBar.openScoped(to: ChatGPTCommandBar.site)
        }
        openCommandBar(.newTab)
        // With New tab opens ▸ Home Page the bar opens on the New Tab's box a turn later: scoped then.
        if homeTabBarPending { afterHomeTabBar = scope } else { scope() }
    }

    /// `group`: the group whose + row opened the bar (Open folders on cards); its new tab goes at the group's end.
    func openCommandBar(_ mode: CommandBarMode, fromSidebarAddress: Bool = false, group: UUID? = nil) {
        guard let window else { return }
        // The bar takes the popup's focus, which closes it: its row then closes it rather than opening it again (#1654).
        if !commandBar.isOpen { popupUnderCommandBar = ExtensionPopupWindow.shownExtensionID }
        // The bar takes over from the sidebar's address field edited in place (#344).
        (shell.sidebarHost as? SidebarView)?.endAddressEditing()
        // A click on the address that closed the bar leaves it closed (Arc, GitHub #88).
        if mode == .editURL, NSApp.currentEvent?.type == .leftMouseUp,
           commandBarClosingClick.isClosingClick(lastMouseDown: ProcessInfo.processInfo.systemUptime
                - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)) {
            return
        }
        // Settings ▸ Tabs ▸ "New tab opens": Home Page makes a New Tab that shows the home page, and the bar opens on its
        // box once it is on screen.
        let newTab = HomePage.newTab(opens: store.settings.newTabOpens, homeShown: homeShown,
                                     forGroup: group != nil, standalone: isStandalone)
        if mode == .newTab, !fromSidebarAddress, newTab == .homeTab {
            // A bar open elsewhere goes first: what's asked of the new one (a ChatGPT scope, a query) waits for it.
            if commandBar.isOpen { commandBar.close() }
            openHomeTab()
            return
        }
        // An empty split pane gets Arc's "Search or Enter URL…" bar; the result fills the pane.
        let fillingEmptyPane = selectedTab?.isEmptyTab == true
        commandBarPaneID = mode == .editURL && selectedTabID.flatMap(store.splitContaining) != nil ? selectedTabID : nil
        let prefill = mode == .editURL && !fillingEmptyPane ? selectedTab?.tab?.url : nil
        let effectiveMode: CommandBarMode = (mode == .editURL && (selectedTab == nil || fillingEmptyPane)) ? .newTab : mode
        commandBarAnchor = fromSidebarAddress ? (shell.sidebarHost as? SidebarView)?.addressFrameOnScreen : nil
        commandBar.compact = commandBarAnchor != nil
        // Arc's ⌘L on a page that shows the developer bar edits it in place, the suggestions across the card; with "Show
        // suggestions under the toolbar’s address" on, any toolbar's does, and a click on its address (ToolbarAddressPanel).
        let devBar = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.addressBarOnScreen
        commandBarOverDeveloperBar = ToolbarAddressPanel.opens(editingURL: effectiveMode == .editURL && !fromSidebarAddress && prefill != nil,
                                                               barShown: devBar != nil, developer: devBar?.developer == true,
                                                               enabled: store.settings.suggestionsUnderToolbarAddress)
        // On the home page the bar opens on its box (CraCore HomePage), except from the sidebar's address, and except ⌘T from
        // a folder's + row: Arc's bar over it (the page's own box and keys still open its search).
        let arcBarOverPage = mode == .newTab && !homeSearchFromPage && newTab == .bar
        // A window just shown (an incognito or Blank Window with Home Page) asks for the bar before its page is laid out:
        // the box has no frame yet, and Arc's bar floated over the page (Victor, 15 Dec 2026). Lay it out first.
        if homeShown, homePage.boxOnScreen == nil { window.contentView?.layoutSubtreeIfNeeded() }
        commandBarOnHome = homeShown && !fromSidebarAddress && !commandBarOverDeveloperBar && homePage.boxOnScreen != nil && !arcBarOverPage
        // One presentation at a time. The panel takes over from the page's own search when that is open: left open, the
        // panel's close went to it and the panel stayed on screen over the page that loaded (Victor, 11 Dec 2026; scenario
        // home-page-switch-to-command-bar). The page's search takes over from a panel on screen (the sidebar address's,
        // then ⌘T or ⌘L): the panel goes.
        if !commandBarOnHome, homePage.searching { homePage.endSearch() }
        if commandBarOnHome, commandPanel?.isVisible == true { orderOutCommandPanel() }
        if commandBarOnHome { homeSearchWaits = false }
        commandBar.developer = commandBarOverDeveloperBar ? devBar.map {
            CommandBarDeveloperInput(glyphCenterX: $0.glyphCenterX - $0.bar.minX, textX: $0.textX - $0.bar.minX, glyph: $0.glyph,
                                     glyphTint: $0.tint, topRadius: $0.cardRadius, inputHeight: $0.bar.height, font: $0.font)
        } : nil
        commandBar.theme = focusedSpace.theme.shown
        commandBar.focusedSpaceID = focusedSpaceID
        commandBar.engine.context = (focusedSpaceID, store.profileID(space: focusedSpaceID), isIncognito)
        let editedTab = mode == .editURL || fillingEmptyPane ? selectedTabID : nil
        let editProfile = commandBar.engine.context?.profile
        commandBar.targetIsCurrent = { [weak self] in
            guard let editedTab else { return true }
            guard let self, self.selectedTabID == editedTab else { return false }
            return self.store.profileID(space: self.focusedSpaceID) == editProfile
        }
        commandBar.open(mode: effectiveMode, prefill: prefill)
        // Arc draws the New Tab row as the active one while the bar makes a new tab; the
        // sidebar scrolls to it (SpaceListView.revealActiveRow). A group's new tab goes elsewhere.
        sidebarUI.newTabPlaceholderActive = effectiveMode == .newTab && !fillingEmptyPane && group == nil
        // On the home page the bar is the page's own search: its field and rows drawn in the page, no panel.
        if commandBarOnHome {
            commandBar.attached = false
            if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
            // ⌘T on the home page is a new tab's page: it plays in again, as one opened fresh does.
            if mode == .newTab, !homeSearchFromPage, group == nil { homePage.appear(first: true) }
            takeKeysFromFloatingSidebar()
            homePage.beginSearch(commandBar)
            return
        }
        // Centred in the window, also when opened from the toolbar; from the sidebar's address, Arc's
        // panel over the top of the sidebar, as wide as the address (#663).
        commandBar.attached = false
        if let anchor = commandBarAnchor {
            let address = (prefill ?? "") as NSString
            let textWidth = address.size(withAttributes: [.font: NSFont.systemFont(ofSize: CGFloat(SidebarAddressPanel.fontSize), weight: .medium)]).width
            commandBar.panelWidth = CGFloat(SidebarAddressPanel.width(textWidth: Double(textWidth), available: Double(window.frame.maxX - anchor.minX)))
        }
        // The panel keeps no appearance of its own, so it follows macOS like the menus, sheets and
        // popovers (#171): Arc's bar is dark over a light space while the Mac runs dark (#187).
        commandHost.applyBeforeShowing()
        positionCommandPanel()
        commandBarOpenedAt = Date()
        if !HitchMonitor.background { NSApp.activate(ignoringOtherApps: true) }
        // Key immediately (typing never waits); CommandBarView fades itself in.
        commandPanel.show(in: window)
        observeCommandBar()
    }

    private func observeCommandBar() {
        guard !commandObserving else { return }
        commandObserving = true
        withObservationTracking {
            _ = commandBar.rowPlaces
            _ = commandBar.isOpen
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.commandObserving = false
                guard let self, self.commandBar.isOpen else { return }
                self.positionCommandPanel()
                self.observeCommandBar()
            }
        }
    }

    func positionCommandPanel() {
        guard let window else { return }
        if commandBarOverDeveloperBar, let bar = (shell.focusedCard?.toolbarHost as? PaneToolbarView)?.addressBarOnScreen?.bar {
            // Its top on the bar's, the card's width; the rows drop across the page (#663 follow-up, ToolbarAddressPanel).
            let h = CGFloat(ToolbarAddressPanel.height(rows: commandBar.rowPlaces, barHeight: Double(bar.height)))
            commandPanel.setFrame(NSRect(x: bar.minX, y: bar.maxY - h, width: bar.width, height: h), display: true)
            return
        }
        if let opened = commandBarAnchor {
            // Its top left on the address field's, where the field is now; the rows hang below (#663).
            let anchor = (shell.sidebarHost as? SidebarView)?.addressFrameOnScreen ?? opened
            let h = CGFloat(SidebarAddressPanel.height(rows: commandBar.rowPlaces))
            commandPanel.setFrame(NSRect(x: anchor.minX, y: anchor.maxY - h, width: commandBar.panelWidth, height: h), display: true)
            return
        }
        if commandBarOnHome, let box = homePage.boxOnScreen {
            // Its field on the home page's box; the rows hang below it, over the row of sites.
            let h = CommandBarView.height(forRows: commandBar.rowPlaces)
            commandPanel.setFrame(NSRect(x: box.minX, y: box.maxY - h, width: box.width, height: h), display: true)
            return
        }
        let h = CommandBarView.height(forRows: commandBar.rowPlaces)
        let wf = window.frame
        if let id = commandBarPaneID, let card = shell.card(for: id) {
            let w = min(CraMetrics.commandBarWidth, wf.width - 80)
            let pane = window.convertToScreen(card.convert(card.bounds, to: nil))
            let margin = min(80, max(0, (wf.width - w) / 2))
            let x = min(max(wf.minX + margin, pane.midX - w / 2), wf.maxX - w - margin)
            // Arc positions the field relative to the pane's share of the window.
            // In a stacked half split it moves a quarter of the window height.
            var centerY = wf.midY
            let area = shell.contentContainer.bounds
            if shell.arrangement != nil || shell.splitOrientation == .vertical, area.height > 0 {
                let divider = shell.arrangement != nil || shell.paneIDs.last == id ? 0 : SplitPaneLayout.Constants.gap
                let slotMidY = card.frame.midY - divider / 2
                centerY = wf.minY + (slotMidY - area.minY) / area.height * wf.height
            }
            let top = min(wf.maxY - 10, max(wf.minY + h + 10, centerY + 174.5))
            commandPanel.setFrame(NSRect(x: x, y: top - h, width: w, height: h), display: true)
            commandShadow.place(under: commandPanel, inside: window)
            return
        }
        // Arc switches from 10 pt to 80 pt side margins at a window width of 766 pt.
        // Results hang below a fixed field as their count changes.
        let margin: CGFloat = wf.width < CraMetrics.commandBarWidth ? 10 : 80
        let w = min(CraMetrics.commandBarWidth, wf.width - 2 * margin)
        let top = wf.midY + 169
        commandPanel.setFrame(NSRect(x: wf.midX - w / 2, y: top - h, width: w, height: h), display: true)
        commandShadow.place(under: commandPanel, inside: window)
    }

    /// The bar's panel off screen, back at its own level.
    func orderOutCommandPanel() {
        guard let panel = commandPanel else { return }
        if panel.parent != nil { window?.removeChildWindow(panel) }
        panel.orderOut(nil)
        panel.level = .floating
    }

    func hideCommandPanel() {
        defer { homeBarClosed(escaped: commandBar.closingByEscape, typed: commandBar.query) }
        // Over the developer bar: a click into the page leaves what was typed on the bar, as Arc's does (#1736).
        if commandBarOverDeveloperBar, let bar = shell.focusedCard?.toolbarHost as? PaneToolbarView {
            let ending: DeveloperAddressEdit.Ending = commandBar.closing == .pick ? .commit : commandBar.closingByEscape ? .cancel : .blur
            bar.developerPanelClosed(ending, text: commandBar.query)
        }
        sidebarUI.newTabPlaceholderActive = false
        if homePage.searching {
            homePage.endSearch()
            // The page's search has no panel; one on screen anyway goes as well, never left over the page.
            guard commandPanel?.isVisible == true else {
                commandBarLostKeysTo = nil
                commandBarEmptyPane = nil
                return
            }
        }
        orderOutCommandPanel()
        // Add Split View's empty pane goes with a bar dismissed without a pick, as in Arc (#1226); a pick fills it.
        let emptyPane = commandBarEmptyPane
        commandBarEmptyPane = nil
        let stillEmpty = emptyPane.map { store.item($0)?.isEmptyTab == true && store.splitContaining($0) != nil } ?? false
        if let pane = EmptyPaneBar.paneToClose(openedFor: emptyPane, closing: commandBar.closing, stillEmpty: stillEmpty) {
            closeSplitPane(pane)
            refresh()
        }
        // Lost to another window (a click in window 2 while ⌘L was open in window 1), the keys stay
        // there: taking them back went on sending typing to this window's page (#429).
        let lostTo = commandBarLostKeysTo
        commandBarLostKeysTo = nil
        let closing: CommandBarClosing = lostTo.map { .lostKeys(to: $0) } ?? .byBar
        if closing.barsWindowTakesKeys { focusAfterCommandBar() }
    }

    /// Another app came to the front with the bar open: it stays with what was typed (#551, as in Arc),
    /// below the other app's windows rather than floating over them.
    private func commandBarWaitsForCra() {
        if NSApp.isActive { commandPanel.makeKeyAndOrderFront(nil); return }
        commandPanel.waitsBehindOtherApps(over: window)
    }

    /// Cra stopped being the active app with the bar open: it waits under the app now in front (#551), whatever became
    /// of its keys. Waiting hung on the panel losing them, and at times it didn't, or took them back as Cra left (the
    /// 0.6 s grace after ⌘T): the bar stayed floating over the other app (Discord, nyx).
    func commandBarCraLeft() {
        guard commandBar.isOpen, let panel = commandPanel, panel.isVisible, panel.level != .normal else { return }
        CraLog.note("command bar: Cra left with the bar open; it waits for Cra")
        panel.waitsBehindOtherApps(over: window)
    }

    /// Cra is in front again: the bar that waited takes the keys back. A click that brought Cra back
    /// closes it, as any click outside the bar does; the clicked window takes the keys before the
    /// panel could lose them, so it never hears of that click otherwise.
    func commandBarCraCameBack() {
        guard commandBar.isOpen, let panel = commandPanel else { return }
        if CommandBarClosing.keysOnCraBack(barInPage: commandBarOnHome && homePage.searching) == .pageField {
            if let field = homePage.search?.field, field.currentEditor() == nil { window?.makeFirstResponder(field) }
            return
        }
        panel.level = .floating
        if let e = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(e.type), e.window !== panel {
            commandBarLostTheKeys()
            return
        }
        if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
    }

    /// The bar's panel lost the keys, or a click went past it: a click in Cra closes the bar, another
    /// app coming to the front doesn't (CommandBarClosing).
    func commandBarLostTheKeys() {
        let event = NSApp.currentEvent
        let clickAt = event?.type == .leftMouseDown ? event?.timestamp : nil
        commandPanel.keysWent(owns: { [weak self] w in
            guard let self else { return false }
            return w === self.window || self.peeks.contains { $0.peekWindows.contains { $0 === w } }
        }, finish: { [weak self] holder in
            guard let self, self.commandBar.isOpen, !self.commandPanel.isKeyWindow else { return }
            guard CommandBarClosing.closesBar(lostKeysTo: holder) else { self.commandBarWaitsForCra(); return }
            self.commandBarClosingClick.panelClosed(byMouseDownAt: clickAt)
            self.commandBarLostKeysTo = holder
            self.commandBar.close()
        })
    }

    private func focusAfterCommandBar() {
        // ⌘T from a Peek and Escape: the keys go back to the Peek still over its tab (#379).
        if let peek = peeks.first(where: { !$0.isParked && $0.window?.isVisible == true }) {
            peek.window?.makeKeyAndOrderFront(nil)
            peek.focusPage()
            return
        }
        window?.makeKeyAndOrderFront(nil)
        currentBrowser?.setFocused(true)
    }

    func handleCommit(_ s: Suggestion?, typed: String, mode: CommandBarMode) {
        let query = commandBar.query
        commandBar.engine.recordActionSelection(s, query: query, profile: store.profileID(space: focusedSpaceID), window: windowID)
        // address: what opens is an address entered, not a search; counted for the completion (#667).
        func open(_ url: String, address: Bool = false) {
            var url = url, entered = address
            // Another app's address opens that app, with no tab (#604).
            switch AppLinkPrompt.openTyped(url) {
            case .load: break
            case .openApp, .refuse: return
            case .search: url = commandBar.engine.searchURL(typed); entered = false
            }
            store.recordQuerySelection(query: query, target: url, profile: store.profileID(space: focusedSpaceID), window: windowID)
            if entered { store.recordTyped(url: url, profile: store.profileID(space: focusedSpaceID), window: windowID) }
            let fillsEmptyPane = selectedTab?.isEmptyTab == true
            // A pinned tab keeps to its host: another host's address opens a Today tab (Arc).
            let leavesPinned = !fillsEmptyPane && selectedTabID.map(store.isPinned) == true
                && PinnedNavigation.typedURLOpensNewTab(url, from: selectedTab?.tab?.url ?? "")
            if mode == .editURL || fillsEmptyPane, selectedTabID != nil, !leavesPinned {
                loadInSelectedTab(url)
            } else if !isStandalone, s?.keepsSearchProfile != true, let space = store.settings.space(forTypedURL: url), space != focusedSpaceID,
                      store.orderedSpaces.contains(where: { $0.id == space }) {
                // Air Traffic Control routes a typed URL too (#421): the tab opens in the route's
                // space and the window goes there, as in Arc.
                store.createTab(url: url, in: space, window: windowID)
            } else {
                store.createTab(url: url, window: windowID)
            }
        }
        guard let s else {
            if typed.isEmpty { return }
            let address = SuggestionEngine.looksLikeURL(typed)
            open(address ? SuggestionEngine.urlFromInput(typed) : commandBar.engine.searchURL(typed), address: address)
            return
        }
        switch s.kind {
        case .switchToTab(let id),
             .archived(let id) where store.item(id)?.isTab == true && !store.archive.contains(where: { $0.id == id }):
            guard let liveTab = store.item(id)?.tab else {
                // Another window may have archived this exact tab since the results appeared.
                app.restoreArchivedTab(id, from: windowID)
                return
            }
            store.recordQuerySelection(query: query, target: liveTab.url, profile: store.profileID(space: focusedSpaceID), window: windowID)
            // Filling Add Split View's new pane, an open tab comes into the split, as in Arc (#645).
            let empty = selectedTab?.isEmptyTab == true ? selectedTabID : nil
            let sameProfile = empty.map { store.profileDirectoryName(item: $0) == store.profileDirectoryName(item: id) } ?? false
            switch SplitPanePick.of(picked: id, emptyPane: empty, panes: empty.map { store.paneTabIDs(for: $0) } ?? [], sameProfile: sameProfile) {
            case .switchTo:
                app.switchToTab(id, displayedSpace: s.spaceID, from: self)
            case .selectPane(let empty):
                store.selectTab(id, window: windowID)
                closeSplitPane(empty)
            case .join(let empty):
                fillEmptyPane(empty, with: id)
            }
        case .archived(let id):
            app.restoreArchivedTab(id, from: windowID)
        case .navigate:
            let address = TypedURL.navigation(typed: typed, rowURL: s.url, rowIsForTyped: typed == commandBar.query)
            open(address ?? commandBar.engine.searchURL(typed), address: address != nil)
        case .search, .askChatGPT:
            open(s.url ?? commandBar.engine.searchURL(typed))
        case .history, .topDomain:
            open(s.url ?? "", address: true)
        case .command(let id):
            app.perform(id, profile: store.profileID(space: focusedSpaceID), window: windowID)
        case .switchSpace(let id):
            store.focusSpace(id, window: windowID)
        case .moveToSpace(let id):
            moveSelectedTab(toSpace: id)
        case .revealFolder(let id):
            guard store.spaceID(ofItem: id) == focusedSpaceID else { return }
            store.revealInSidebar(id, window: windowID)
            store.setExpanded(id, true, window: windowID)
            if sidebarUI.libraryPage != nil { closeLibrary() }
            if !sidebarVisible { toggleSidebar() }
            sidebarUI.keyboardFocusID = id
            let ui = sidebarUI, space = focusedSpaceID
            DispatchQueue.main.async { SpaceListView.jumpToFolder(id, for: ui, space: space) }
        case .moveToFolder(let id):
            guard let tab = selectedTabID, let folder = store.item(id), folder.isFolder,
                  store.liveFolder(containing: id) == nil, !folder.isTabGroup, store.isInSpace(id, focusedSpaceID) else { return }
            let row = store.splitContaining(tab)?.id ?? tab
            store.moveIntoFolder([row], folder: id, index: nil)
        }
    }

    /// Shift-Return on a search in the bar (Instant Links, #407): the row, the plan and the results go to
    /// the space this window shows.
    func runInstantLinks(_ phrase: String, engine: ChromiumSearchEngine) {
        InstantLinksService.shared.run(phrase: phrase, space: focusedSpaceID, engine: engine, store: store,
                                       host: .init(windowID: windowID, load: { [weak self] id in self?.browsers.ensureRuntime(for: id) }),
                                       asNewTab: sidebarUI.newTabPlaceholderActive)
    }

    /// ⌘Return in the bar (Arc): the row's page in a new background tab, the current tab staying
    /// in front; an open tab's row opens its address again rather than switching (GitHub #85).
    func openInBackground(_ s: Suggestion?, typed: String) -> Bool {
        guard let url = pageURL(s, typed: typed) else { return false }
        store.recordQuerySelection(query: commandBar.query, target: url, profile: store.profileID(space: focusedSpaceID), window: windowID)
        let tab = store.createTab(url: url, select: false, window: windowID)
        store.markUnread(tab.id, false)  // Arc saves these read, unlike a link opened in the background
        // Creating the page takes key from the bar; it takes key back and stays open, as while
        // opening (windowDidResignKey).
        commandBarOpenedAt = Date()
        browsers.loadBehind(tab.id)  // load its title and favicon with the page initially hidden
        toastBackgroundTab(tab.id)
        return true
    }

    /// A tab opened behind the page, from the bar or from a page (#543): with the sidebar out the
    /// list scrolls to the new row, as Arc's and Dia's do (SidebarReveal); hidden, Arc says so in its toast.
    func toastBackgroundTab(_ id: UUID) {
        let space = store.spaceID(ofItem: id)
        if SidebarReveal.showsOpenedTab(sidebarVisible: sidebarVisible, tabSpace: space, shownSpace: focusedSpaceID) {
            SpaceListView.showOpenedTab(id, ui: sidebarUI)
        }
        guard let text = BackgroundTabToast.text(sidebarVisible: sidebarVisible, tabSpace: space, shownSpace: focusedSpaceID,
                                                 tabSpaceTitle: space.flatMap { store.space($0)?.title }) else { return }
        backgroundTabToasts += 1
        CraLog.note("background tab toast \(backgroundTabToasts): \(text)")
        // Still up from the last one: it bumps and now holds this tab too; up with something else, or gone, it starts over.
        let announced = toast.isTappable ? announcedBackgroundTabs + [id] : [id]
        showToast(text) { [weak self] in
            // Arc's toast is a button (#543): it opens the tab it announced, in its space.
            guard let self, let tab = BackgroundTabToast.clickOpens(announced: announced,
                                                                   isOpen: { self.store.item($0)?.isTab == true }) else {
                CraLog.note("background tab toast clicked: nothing to open")
                return
            }
            CraLog.note("background tab toast clicked: \(self.store.item(tab)?.tab?.url ?? "")")
            self.store.selectTab(tab, window: self.windowID)
        }
        announcedBackgroundTabs = announced
    }

    /// Arc's "Tab restored to <space>. Click to view." (TabRestoredToast): a click leaves the Library and shows the
    /// tab in its space, while it is still open (scenario library-restore-stays). Arc's toast is gone once the tab
    /// shows (Arc 1.176, 1 Dec 2026: no toast in the picture of the shown tab; on its own it stays 4.85 s).
    func toastRestoredTab(_ id: UUID) {
        let title = store.spaceID(ofItem: id).flatMap { store.space($0)?.title } ?? ""
        showToast(TabRestoredToast.text(spaceTitle: title)) { [weak self] in
            guard let self, let tab = self.store.item(id), tab.isTab else {
                CraLog.note("restored tab toast clicked: nothing to open")
                return
            }
            CraLog.note("restored tab toast clicked: \(tab.tab?.url ?? "")")
            self.toast.dismiss()
            self.closeLibrary()
            // A Blank Window shows only its own tabs (SidebarStore.selectTab refuses a space's there): the tab shows in a
            // normal window, as Restore showed it before.
            guard self.isStandalone, let space = self.store.spaceID(ofItem: id) else {
                self.store.selectTab(id, window: self.windowID)
                return
            }
            let normal = self.app.useNormalWindow(forSpace: space)
            self.store.selectTab(id, window: normal.windowID)
            normal.showWindow(nil)
        }
    }

    /// cra://debug?clickToast=1: a click on the toast up now, as the pointer's.
    func clickToastForTest() {
        if !toast.testClick() { CraLog.note("toast click: no toast to click") }
    }

    /// cra://debug?stickyToast=<text>&toastAction=<title>: a toast that stays until its ✕, with one button that does
    /// nothing, as Cra's toasts that wait for an answer are (toast-width-cap).
    func showStickyToastForTest(_ text: String, action: String) {
        guard let window else { return }
        let page = shell.webContainer.convert(shell.webContainer.bounds, to: nil)
        protectedVideoPromptUp = false
        toast.show(text, action: ShinyToast.Action(title: action) {}, page: page, in: window, theme: focusedSpace.theme,
                   onClose: {})
        CraLog.note("sticky toast shown: \(text)")
    }

    /// cra://debug?toastShown=<label>: whether a toast is up in this window.
    var toastIsShown: Bool { toast.isShown }
    var toastText: String { toast.text }
    /// cra://debug?toastFrame=<label>: the toast's pill on the screen.
    var toastFrame: NSRect { toast.frame }

    /// ⌥Return in the bar: the row opens as a split pane beside the current tab instead of in its
    /// place, an open tab of this space joining the split as it is. False takes it as Return: no
    /// tab to split, an empty one (the row fills it), a tab in another space, a row with no page.
    func openInSplit(_ s: Suggestion?, typed: String) -> Bool {
        guard let current = selectedTabID, store.item(current)?.isEmptyTab == false else { return false }
        let existing: UUID?
        switch s?.kind {
        case .switchToTab(let id)?, .archived(let id)?:
            existing = store.item(id)?.isTab == true ? id : nil
        default: existing = nil
        }
        let url = pageURL(s, typed: typed)
        guard existing != nil || url != nil else { return false }
        if let id = existing {
            guard id != current, store.isInSpace(id, focusedSpaceID) else { return false }
            if store.paneTabIDs(for: current).contains(id) {
                store.selectTab(id, window: windowID)
                return true
            }
        }
        guard store.paneTabIDs(for: current).count < store.splitPaneLimit else {
            showToast("Cannot Add New Pane")
            return true
        }
        if let id = existing {
            guard let pane = store.insertSplitPane(id, beside: current, window: windowID) else { return false }
            store.selectTab(pane, window: windowID)
            if let url = store.item(pane)?.tab?.url {
                store.recordQuerySelection(query: commandBar.query, target: url, profile: store.profileID(space: focusedSpaceID), window: windowID)
            }
            return true
        }
        guard let url else { return false }
        guard store.addEmptyPane(nextTo: current, url: url, window: windowID) != nil else { return false }
        store.recordQuerySelection(query: commandBar.query, target: url, profile: store.profileID(space: focusedSpaceID), window: windowID)
        refresh()
        return true
    }

    /// The page a row opens anew (⌘Return, ⌥Return), nil for rows that open none.
    private func pageURL(_ s: Suggestion?, typed: String) -> String? {
        let url: String?
        switch s?.kind {
        case nil:
            url = typed.isEmpty ? nil : SuggestionEngine.looksLikeURL(typed) ? SuggestionEngine.urlFromInput(typed) : commandBar.engine.searchURL(typed)
        case .navigate?:
            url = TypedURL.navigation(typed: typed, rowURL: s?.url, rowIsForTyped: typed == commandBar.query) ?? commandBar.engine.searchURL(typed)
        case .search?, .askChatGPT?:
            url = s?.url ?? commandBar.engine.searchURL(typed)
        case .switchToTab(let id)?, .archived(let id)?:
            url = store.item(id)?.tab?.url ?? store.archive.first { $0.id == id }?.item.tab?.url
        case .history?, .topDomain?:
            url = s?.url
        default:
            url = nil
        }
        // Modified Return only creates browser pages. Other schemes go through
        // the ordinary commit, which resolves the handler or searches the input.
        guard let url, !url.isEmpty, AppLinks.kind(of: url) == .page else { return nil }
        return url
    }

    /// The first time a service plays in a WebKit page (docs/protected-media.md): "Spotify plays
    /// with Safari's engine", with Why? (the Site Control Center says what that means). It stays
    /// until its ✕ is pressed, Why? included, so Cra knows it was seen; only then is the service told
    /// for good. Shown once a session per service: one left open shows again next launch. Not with
    /// WebKit as the Web engine: every page is WebKit's then, by the user's own choice.
    func tellAboutProtectedMedia(_ service: String) {
        guard PageEngines.defaultEngine == .chromium, !PageEngines.wasTold(service), !offeredProtectedMedia.contains(service), window?.isVisible == true else { return }
        offeredProtectedMedia.insert(service)
        let told = { PageEngines.told(service) }
        // A moment after the page shows, so it isn't lost in the tab switch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, let window = self.window, let id = self.browsers.visibleTabID,
                  self.sidebarUI.navState(for: id).protectedMedia == service else {
                self?.offeredProtectedMedia.remove(service)
                return
            }
            let page = self.shell.webContainer.convert(self.shell.webContainer.bounds, to: nil)
            self.protectedVideoPromptUp = false
            self.toast.show("\(service) plays with Safari's engine",
                            action: ShinyToast.Action(title: "Why?") { [weak self] in self?.showSiteControlsFromTheirButton() },
                            page: page, in: window, theme: self.focusedSpace.theme, onClose: told)
        }
    }

    /// Arc's toast at the top right of the page (ShinyToast): Cra's confirmations.
    func showToast(_ text: String, subtitle: String? = nil, keyCap: (keys: String, after: String)? = nil, action: ShinyToast.Action? = nil,
                   accessory: ShinyToast.Action? = nil, onTap: (() -> Void)? = nil) {
        guard let window else { return }
        let page = shell.webContainer.convert(shell.webContainer.bounds, to: nil)
        protectedVideoPromptUp = false
        announcedBackgroundTabs.removeAll()
        toast.show(text, subtitle: subtitle, keyCap: keyCap, action: action, accessory: accessory, page: page, in: window, theme: focusedSpace.theme, onTap: onTap)
    }

    /// Settings ▸ AI ▸ Agents ▸ "Show the pill only on pages the agent works in" (MCPServer.pillPerPage, Discussion #1123),
    /// off by default: one pill per window (#579), its face over the other tabs.
    var agentPillPerPage: Bool { MCPServer.shared.pillPerPage }
}
