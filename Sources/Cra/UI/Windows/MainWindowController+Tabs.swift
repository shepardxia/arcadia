import AppKit
import CraEngine
import ObjectiveC
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Tabs: closing, Back and Forward, Arc's window commands (docs/arc-parity.md) and the ⌃Tab switcher.
/// Split from MainWindowController.swift so that an edit compiles this part, not all of it (docs/development.md).
extension MainWindowController {
    // MARK: Tabs

    /// cra://debug?devtoolsjs=…: run script in the current tab's DevTools frontend.
    func debugRunInDevTools(_ script: String) { currentBrowser?.executeJavaScript(script, inDevTools: true) }

    func closeCurrentTab() {
        // ⌘W with tabs picked in the sidebar takes all of them. As in Arc (SidebarClose.commandW),
        // a Today tab among them archives them all, pinned ones too; otherwise they all keep
        // their place and unload.
        // Picked folders stay (#1972): ⌘W closes tabs.
        let picked = sidebarUI.multiSelection.filter { store.item($0)?.isTab == true }
        let ids = picked.isEmpty ? selectedTabID.map { [$0] } ?? [] : Array(picked)
        guard !ids.isEmpty else { return }
        sidebarUI.clearPicks()
        let action = SidebarClose.commandW(anyToday: ids.contains { !store.isPinned($0) })
        // The open tab goes last so closing it doesn't hop through tabs about to close.
        let open = selectedTabID
        // One ⇧⌘T or ⌘Z then brings back all of them, each at its place, with the open one in front and all of them picked,
        // as the ⌘W found them (ReopenClosedPicks).
        if action == .archive {
            store.keepClosedPicks(ids.flatMap { store.isPinned($0) ? store.paneTabIDs(for: $0) : [$0] }, front: open)
        }
        for id in ids.filter({ $0 != open }) + ids.filter({ $0 == open }) {
            if action == .keep || !store.isPinned(id) {
                closeTab(id, asking: true, commandW: true)
            } else {
                // A pinned split goes as one, as it closes as one.
                for p in store.paneTabIDs(for: id) { store.archiveTab(p, reason: .manual, window: windowID) }
            }
        }
    }

    /// Back (⌘[, the toolbar, the Go menu) on tab `id`, the one in front by default: the page's
    /// own history, else a tab a link opened closes and the tab it came from shows again, as
    /// Arc's navigateBackToReferrer (GitHub #273).
    func goBack(_ id: UUID? = nil) {
        guard let id = id ?? browsers.visibleTabID, let b = browsers.runtime(for: id)?.browser else { return }
        switch store.backStep(id, canGoBack: b.canGoBack, window: windowID) {
        case .history:
            b.goBack()
        case .close(let referrer):
            store.closeToReferrer(id, referrer: referrer, window: windowID)
        case .none:
            break
        }
    }

    /// A ⌘-click or a middle click on Reload (the sidebar's ↻ or a toolbar's) duplicates tab `id` right after it, in the
    /// background, or in front with ⇧ too, as Chrome does (#1149); false when it was a plain click, which reloads. Logs
    /// "reload: duplicated <address> in the background|in front".
    func duplicateIfReloadClickAsks(_ id: UUID?) -> Bool {
        guard let id, let e = NSApp.currentEvent else { return false }
        let action = ReloadClick.action(commandHeld: e.modifierFlags.contains(.command), shiftHeld: e.modifierFlags.contains(.shift),
                                        byMouse: e.type == .leftMouseUp || e.type == .leftMouseDown,
                                        middleButton: e.isMiddleClick)
        guard case .duplicate(let select) = action, let copy = store.duplicateTab(id, window: windowID, select: select) else { return false }
        CraLog.note("reload: duplicated \(copy.tab?.url ?? "-") \(select ? "in front" : "in the background")")
        return true
    }

    /// Whether the Back or Forward being pressed now was ⌘-clicked (#797): a click, not ⌘[.
    var commandClicked: Bool {
        guard let e = NSApp.currentEvent else { return false }
        return BackForwardMenu.opensNewTab(commandHeld: e.modifierFlags.contains(.command),
                                           byMouse: e.type == .leftMouseUp || e.type == .leftMouseDown)
    }

    /// ⌘-click on Back or Forward (#797): the nearest page that way in tab `tab`'s history (the tab in
    /// front by default) opens in a new tab that comes to the front, where new tabs go, opened from
    /// `tab`; `tab` stays on its page, as in Arc. Logs "history new tab: <direction> <address>".
    func openHistoryInNewTab(_ direction: BackForwardMenu.Direction, from tab: UUID? = nil) {
        let peek = tab == nil ? sidebarPeek : nil
        guard let id = peek?.peekSourceTab ?? tab ?? browsers.visibleTabID,
              let b = peek == nil ? browsers.runtime(for: id)?.browser : peek?.browser,
              let space = store.spaceID(ofItem: id, window: windowID) else { return }
        let profile = store.profileID(space: space)
        let fromPeek = peek != nil
        let selectionAtClick = selectedTabID
        let navigation = b.navigationStarts
        b.sendDevToolsMethod("Page.getNavigationHistory", params: "{}") { [weak self, weak b] result, _ in
            MainActor.assumeIsolated {
                guard let self, !self.isTornDown, !self.isPutAway, let b, b.navigationStarts == navigation,
                      (fromPeek ? self.sidebarPeek?.browser === b : self.browsers.runtime(for: id)?.browser === b),
                      self.store.isInSpace(id, space),
                      self.store.profileID(space: space) == profile, let result, let page = BackForwardMenu.newTabPage(history: result, direction: direction) else { return }
                let select = self.focusedSpaceID == space && self.selectedTabID == selectionAtClick &&
                    (fromPeek || self.browsers.visibleTabIDs.contains(id))
                let tab = self.store.createTab(url: page.url, title: page.title, in: space,
                                               select: select, window: self.windowID, referrer: id)
                if !select { self.browsers.loadBehind(tab.id) }
                guard !b.isIncognito else { return }
                CraLog.note("history new tab: \(direction == .back ? "back" : "forward") \(page.url)")
            }
        }
    }

    /// A page of tab `id`'s history in a new tab that comes to the front, where new tabs go, opened from
    /// `id`, which stays on its page: ⌘-click on Back or Forward (#797) or on a row of their menu.
    private func openHistoryPage(_ page: BackForwardMenu.Row, _ direction: BackForwardMenu.Direction, from id: UUID) {
        store.createTab(url: page.url, title: page.title, in: store.spaceID(ofItem: id), select: true, window: windowID, referrer: id)
        CraLog.note("history new tab: \(direction == .back ? "back" : "forward") \(page.url)")
    }

    /// Right-click or hold Back or Forward (#416): the pages that way in tab `tab`'s history (a
    /// split pane's, or the tab in front), in Arc's menu under the button; a row goes straight to
    /// its page, or with ⌘ held opens it in a new tab in front, as ⌘-click on the button does (#797).
    /// Chromium's history comes over DevTools, so the main thread never waits for it.
    func showBackForwardMenu(tab: UUID?, direction: BackForwardMenu.Direction, anchor: NSView, swipe: HistorySwipeMenu? = nil) {
        // The sidebar's ← → while its address field shows a Peek: the Peek's history (#648).
        let peek = tab == nil ? sidebarPeek : nil
        guard let id = peek?.peekSourceTab ?? tab ?? browsers.visibleTabID,
              let b = peek == nil ? browsers.runtime(for: id)?.browser : peek?.browser else { return }
        let forPeek = peek != nil
        let navigation = b.navigationStarts
        let currentPage = { [weak self, weak b] () -> CraBrowser? in
            guard let self, let b, b.navigationStarts == navigation else { return nil }
            if forPeek { return self.sidebarPeek?.browser === b ? b : nil }
            if tab == nil, self.sidebarPeek != nil || self.browsers.visibleTabID != id { return nil }
            guard self.browsers.visibleTabIDs.contains(id), self.browsers.runtime(for: id)?.browser === b else { return nil }
            return b
        }
        historyMenuRequest &+= 1
        let request = historyMenuRequest
        ArcTooltipController.shared.dismiss()
        b.sendDevToolsMethod("Page.getNavigationHistory", params: "{}") { [weak self, weak anchor] result, _ in
            MainActor.assumeIsolated {
                guard let self, self.historyMenuRequest == request, currentPage() != nil, let anchor, let parent = anchor.window, let result else { return }
                let rows = swipe == nil ? BackForwardMenu.rows(history: result, direction: direction)
                                         : HeldHistorySwipe.rows(history: result, direction: direction)
                CraLog.note("back-forward menu: \(direction == .back ? "back" : "forward"), \(rows.count) rows")
                guard !rows.isEmpty else { return }
                let favicons = self.app.favicons
                let items = rows.map { row in
                    let key = FaviconKey.sectionKey(for: row.url)
                    return BackForwardMenuItem(title: row.title, icon: favicons.image(forKey: key), flip: favicons.glyphIsDark(forKey: key) == true)
                }
                let colors = SidebarCreationMenuColors.forSpace(self.store.focusedSpace(window: self.windowID).theme)
                let menu = BackForwardMenuView(items: items, colors: colors) { [weak self] index in
                    guard let self else { return }
                    self.backForwardMenu.close()
                    guard let index, self.historyMenuRequest == request, let b = currentPage() else { return }
                    if tab != nil, self.selectedTabID != id { self.store.selectTab(id, window: self.windowID) }
                    b.sendDevToolsMethod("Page.navigateToHistoryEntry", params: "{\"entryId\":\(rows[index].entryID)}") { _, error in
                        if let error { CraLog.note("back-forward menu: \(error)") }
                    }
                }
                if let swipe {
                    swipe.present(menu)
                    return
                }
                menu.onNewTab = { [weak self] index in
                    guard let self else { return }
                    self.backForwardMenu.close()
                    guard let page = BackForwardMenu.newTabPage(history: result, entryID: rows[index].entryID) else { return }
                    self.openHistoryPage(page, direction, from: id)
                }
                let rect = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
                let screen = parent.screen?.visibleFrame ?? rect.insetBy(dx: -1000, dy: -1000)
                let place = BackForwardMenu.Layout.placement(button: rect, screen: screen, rows: items.count)
                menu.arrowX = place.tailX
                self.backForwardMenu.present(menu, frame: place.frame, from: anchor, systemShadow: false)
            }
        }
    }

    /// Back and Forward's history menu is Arc's ArcMenu, the + menu's, coloured from the space for the Mac's
    /// appearance (#416, #822).
    func backForwardMenuColors() -> SidebarCreationMenuColors {
        SidebarCreationMenuColors(ArcMenuTones(theme: store.focusedSpace(window: windowID).theme.shown, dark: SystemAppearance.shared.isDark))
    }

    /// cra://debug?arcMenus=<label> (#822): the fill and title colour the capture menu, Back's history menu and the
    /// sidebar's ••• menu open with, as sRGB hex, and the Mac's appearance.
    func debugArcMenuColors(_ label: String) -> String {
        func hex(_ c: NSColor) -> String {
            let s = c.usingColorSpace(.sRGB) ?? c
            return String(format: "#%02X%02X%02X", Int(s.redComponent * 255 + 0.5), Int(s.greenComponent * 255 + 0.5), Int(s.blueComponent * 255 + 0.5))
        }
        let capture = CaptureMenu(png: Data(), easels: [], choose: { _, _ in }).debugColors
        let back = backForwardMenuColors()
        let more = (shell.sidebarHost as? SidebarView)?.moreMenuColors()
        return "arc menus \(label): capture=\(hex(capture.fill)) captureInk=\(hex(capture.ink))"
            + " history=\(hex(back.fill)) historyInk=\(hex(back.ink))"
            + " more=\(more.map { hex($0.fill) } ?? "-") moreInk=\(more.map { hex($0.ink) } ?? "-")"
            + " dark=\(SystemAppearance.shared.isDark ? 1 : 0)"
    }

    /// cra://debug?historyMenu=<label> (#416): the history menu's rows, width, the tail's offset
    /// from the button's centre and the gap from the button's bottom to the tail's tip, in points.
    func backForwardMenuReadout(_ label: String) -> String {
        guard let menu = backForwardMenu.content as? BackForwardMenuView, let frame = menu.menuScreenFrame,
              let anchor = backForwardMenu.anchor, let parent = anchor.window else { return "history menu \(label): closed" }
        let button = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let m = BackForwardMenu.Layout.margin
        return "history menu \(label): rows=\(menu.rowCount) width=\(Int(frame.width - 2 * m)) tail=\(Int((frame.minX + menu.arrowX - button.midX).rounded()))"
            + " gap=\(Int((button.minY - frame.maxY + m).rounded())) selected=\(menu.selected ?? -1)"
    }

    /// The tab whose page `event` landed on: a Chromium page in its own host window, or the pane
    /// under the point for a page in this window (an embedded Chromium page, whose view lives in
    /// the pane card and not its host window, or an Easel or WebKit page). A swipe goes to the
    /// page under the pointer, which in Split View needn't be the focused pane. nil anywhere else
    /// (the sidebar, a panel).
    func pageTab(under event: NSEvent) -> UUID? {
        guard let target = event.window else { return nil }
        return browsers.visibleTabIDs.first { id in
            guard let browser = browsers.runtime(for: id)?.browser else { return false }
            if let host = browser.hostWindow, host === target { return true }
            let embedded = browser.hostWindow.flatMap { EmbeddedPages.isHost($0) ? EmbeddedPages.pageViews(of: $0)?.last : nil }
            let view = embedded ?? browser.containerView
            return view.window === target && view.bounds.contains(view.convert(event.locationInWindow, from: nil))
        }
    }

    /// A two-finger swipe back over tab `id`'s page, which has nothing behind it, so Chromium's
    /// swipe asks Cra (ChromiumHistorySwipe, GitHub #370): what Back does there, a link's tab
    /// closing to the tab it came from. nil when the swipe shouldn't start.
    func swipeBackClose(_ id: UUID) -> (() -> Void)? {
        guard let browser = browsers.runtime(for: id)?.browser,
              case .close(let referrer) = store.backStep(id, canGoBack: browser.canGoBack, swipe: true, window: windowID) else { return nil }
        return { [weak self, weak browser] in
            guard let self, let browser, selectedTabID == id, browsers.runtime(for: id)?.browser === browser,
                  store.backStep(id, canGoBack: browser.canGoBack, swipe: true, window: windowID) == .close(returnTo: referrer) else { return }
            store.closeToReferrer(id, referrer: referrer, window: windowID)
        }
    }

    /// Whether Back does anything on tab `id` showing `browser` (Arc: canNavigateBack).
    func canNavigateBack(_ id: UUID?, _ browser: CraBrowser?) -> Bool {
        guard let id, let browser else { return false }
        return store.backStep(id, canGoBack: browser.canGoBack, window: windowID) != .none
    }

    /// Today tabs are archived. Pinned tabs and favorites stay; they unload
    /// and return to their pinned page (Arc's close-on-pinned behaviour). A Favorite is only deselected, unless
    /// `fromItsMenu` (its right-click menu's Close Tab) or its page is making sound, as in Arc (#740, #803).
    ///
    /// `asking` (the user's ⌘W, the row's ✕, a menu's Close Tab): a page that wants to keep the user is asked
    /// first, Chrome's "Leave site?", as in Arc (measured 30 Nov 2026, Arc 1.174): the tab stays until Leave, and
    /// Cancel keeps it and shows it (#944). Its beforeunload, pagehide and unload run either way, so a site that
    /// writes its sign-in back as it goes stays signed in (#705). A page with nothing to ask closes at once.
    /// Archiving, auto-archive, a space or window closing, quitting, agents and AppleScript never ask.
    ///
    /// `commandW` (the user's ⌘W, or on cards Archive Tab in a Today tab's menu, which shows ⌘W's key): on Open folders on
    /// cards a Today tab takes the groups whose last tab it was, as in Dia (SidebarStore.archiveTabClosedWithCommandW).
    ///
    /// `audibleWhenAsked`: whether the tab's pages made sound at the ⌘W, for the close that follows the question. Asking
    /// runs the page's unload, which stops its sound, so a Favorite playing sound read as silent afterwards and was only
    /// deselected, its video still playing (#803, from b0d2b4b03 in 0.1.60).
    func closeTab(_ id: UUID, fromItsMenu: Bool = false, asking: Bool = false, commandW: Bool = false,
                  audibleWhenAsked: Bool? = nil) {
        guard let item = store.item(id), item.isTab else { return }
        if asking {
            let audible = isAudible(id)
            if askPagesBeforeClosing(pagesClosing(id, fromItsMenu: fromItsMenu), then: { window in
                window.closeTab(id, fromItsMenu: fromItsMenu, commandW: commandW, audibleWhenAsked: audible)
            }) { return }
        }
        if store.isPinned(id) {
            let panes = store.paneTabIDs(for: id)
            let wasSelected = selectedTabID.map(panes.contains) ?? false
            let audible = audibleWhenAsked ?? isAudible(id)
            let away = panes.filter { p in store.item(p)?.tab.map { !$0.savedURL.isEmpty && $0.url != $0.savedURL } ?? false }
            // A silent Favorite is only deselected: its page keeps running, and a click on it shows it as it was (#740).
            // Away from its pinned page, it goes back there in the background and stays loaded (#804).
            // One playing sound unloads like a pinned tab, so a video in it stops (#803).
            switch CloseSuccessor.pinnedClose(isFavorite: store.isFavorite(id), fromItsMenu: fromItsMenu,
                                              audible: audible, awayFromPinnedPage: !away.isEmpty) {
            case .deselectKeepingPage, .deselectGoingHome:
                store.favoritesClosedWithCmdW.formUnion(panes)
                if wasSelected, let selected = selectedTabID {
                    // The page stays loaded, so undo only needs to reselect the Favorite in its Space.
                    store.recordClosedPinnedTab(selected, sourceSpaceID: focusedSpaceID)
                    store.selectTab(store.closeSuccessor(ofDeselectedFavorite: id, window: windowID), window: windowID)
                }
                for p in away { resetPinnedTab(p) }
                CraLog.note(away.isEmpty ? "close tab: favorite deselected, its page kept" : "close tab: favorite deselected, back to its pinned page")
                return
            case .unloadToPinnedPage:
                break
            }
            // A pinned page can be selected in two windows. Closing it here leaves the
            // other window's live document, including form edits and navigation history, intact.
            if let other = app.mainWindows.first(where: { candidate in
                candidate !== self && !candidate.isTornDown &&
                    candidate.selectedTabID.map(panes.contains) == true
            }) {
                if wasSelected, let selected = selectedTabID {
                    store.recordClosedPinnedTab(selected, sourceSpaceID: focusedSpaceID)
                    store.selectTab(store.closeSuccessor(ofPinned: id, window: windowID), window: windowID)
                }
                for pane in panes {
                    dropPeeks(from: pane)
                    if let runtime = browsers.release(pane) { other.browsers.adopt(runtime) }
                }
                other.refresh()
                return
            }
            if audible, store.isFavorite(id) { CraLog.note("close tab: favorite playing sound unloaded") }
            // A pinned split closes as one: every pane unloads and goes back to its page.
            for p in store.closePinnedTab(id, wasOpen: wasSelected, window: windowID) {
                for w in app.mainWindows { w.browsers.unload(p); w.dropPeeks(from: p) }
                // Back on its pinned page, it loads from the server when clicked again, as in Arc (#1476).
                if let home = store.item(p)?.tab?.url, PageHistoryStore.shared.load(p, profileDirectory: store.profileDirectoryName(item: p))?.goesWithPinnedClose(home: home) == true {
                    PageHistoryStore.shared.forget(p)
                    CraLog.note("close tab: pinned page's history dropped, it loads fresh when opened")
                }
            }
            // Arc goes back to the tab shown before this one if its page is still loaded, and
            // otherwise shows nothing (CloseSuccessor). The panes were just unloaded, so they
            // don't count.
            if wasSelected { store.selectTab(store.closeSuccessor(ofPinned: id, window: windowID), window: windowID) }
        } else if commandW {
            store.archiveTabClosedWithCommandW(id)
        } else {
            store.archiveTab(id, reason: .manual, window: windowID)
        }
    }

    /// The tabs whose pages `closeTab(id)` would close: a Today tab's, or a pinned tab's panes when it unloads
    /// (a Favorite ⌘W only deselects keeps its page). Only pages that are loaded.
    /// Whether tab `id`'s page, or a pane of its split when it is pinned, makes sound now (its speaker, #962's hold included).
    private func isAudible(_ id: UUID) -> Bool {
        let panes = store.isPinned(id) ? store.paneTabIDs(for: id) : [id]
        return panes.contains { app.runtime(for: $0)?.isAudible == true }
    }

    private func pagesClosing(_ id: UUID, fromItsMenu: Bool) -> [UUID] {
        let pinned = store.isPinned(id)
        let panes = pinned ? store.paneTabIDs(for: id) : [id]
        let audible = isAudible(id)
        let away = panes.contains { p in store.item(p)?.tab.map { !$0.savedURL.isEmpty && $0.url != $0.savedURL } ?? false }
        let unloads = pinned && CloseSuccessor.pinnedClose(isFavorite: store.isFavorite(id), fromItsMenu: fromItsMenu,
                                                           audible: audible, awayFromPinnedPage: away) == .unloadToPinnedPage
        return TabCloseQuestion.pages(tab: id, pinned: pinned, unloads: unloads, panes: panes, loaded: { self.app.runtime(for: $0) != nil })
    }

    /// A group's ✕ or Close/Delete on cards: every loaded page in it is asked first, as for ⌘W (#944), then the group
    /// and its tabs go (SidebarStore.deleteFolder). Cancel on one keeps the group and all its tabs.
    func closeGroupAsking(_ id: UUID, closing: Bool) {
        let pages = store.tabs(under: id).map(\.id).filter { app.runtime(for: $0) != nil }
        if askPagesBeforeClosing(pages, then: { $0.store.deleteFolder(id, closing: closing) }) { return }
        store.deleteFolder(id, closing: closing)
    }

    func clearToday(_ spaceID: UUID? = nil, fromSidebar: Bool = false) {
        let sid = spaceID ?? focusedSpaceID
        let tabs = store.todayClearing(sid, playing: sidebarUI.audibleTabIDs, windowID: windowID)
        guard !tabs.isEmpty else { return }
        // The last press can now close the page on screen. Give it the same "Leave site?"
        // protection as the tab's own close button, without changing bulk Clear.
        // On a Spaces card that space's own tab, the one it shows, though another space is in front (#1612).
        if tabs.count == 1, let last = tabs.first, last == store.selectedTabID(in: sid, window: windowID),
           askPagesBeforeClosing([last], then: { window in
               guard window.store.todayClearing(sid, playing: window.sidebarUI.audibleTabIDs, windowID: window.windowID) == [last] else { return }
               window.store.clearToday(sid, playing: window.sidebarUI.audibleTabIDs, windowID: window.windowID)
               if fromSidebar { window.focusChromeAfterSidebarClear() }
           }) { return }
        store.clearToday(sid, playing: sidebarUI.audibleTabIDs, windowID: windowID)
        if fromSidebar { focusChromeAfterSidebarClear() }
    }

    /// The click was on browser UI, so the page must not get the next ⌘Z just because
    /// Clear left it visible. A normal click back in the page gives it its keys again.
    private func focusChromeAfterSidebarClear() {
        guard let window else { return }
        // Clear can reveal a different page (such as the last-used pinned tab). Lay
        // that page out now without giving it focus, before the store observer does it.
        if selectedTabID != browsers.visibleTabID { refresh(focusPageOnSelectionChange: false) }
        embedFocusTab = nil
        // The floating sidebar need not take key, and the renderer can be in a child window.
        if window.isVisible, NSApp.isActive, !window.isKeyWindow { window.makeKey() }
        window.makeFirstResponder(nil)
    }

    /// The row's ✕ on a tab it archives (#944): its page is asked first, as for ⌘W.
    func archiveTabAsking(_ id: UUID) {
        let pages = app.runtime(for: id) == nil ? [] : [id]
        if askPagesBeforeClosing(pages, then: { $0.store.archiveTab(id, reason: .manual) }) { return }
        store.archiveTab(id, reason: .manual)
    }

    /// Asks `pages` one after another whether they may go (BrowserManager.askBeforeClosing, #944); `close` runs once
    /// every one has let its page go. Cancel on one stops there: its tab stays and is shown. False when there was no
    /// page to ask: the caller closes at once. True also when the first page is already being asked (a second ⌘W
    /// before "Leave site?" is up): the first question's answer closes it. `asked`: a page's question is up.
    @discardableResult
    private func askPagesBeforeClosing(_ pages: [UUID], asked: @escaping () -> Void = {}, then close: @escaping (MainWindowController) -> Void) -> Bool {
        guard let page = pages.first else { return false }
        let rest = Array(pages.dropFirst())
        guard let manager = app.mainWindows.first(where: { $0.browsers.runtime(for: page) != nil })?.browsers else {
            return askPagesBeforeClosing(rest, asked: asked, then: close)
        }
        let browser = manager.runtime(for: page)?.browser
        let start = manager.askBeforeClosing(page, asked: asked) { [weak self, weak app, weak manager, weak browser] outcome in
            // The requesting window can close or hand the page to another window while the sheet is up.
            var target = self
            if let owner = app?.mainWindows.first(where: { $0.browsers === browser?.delegate }),
               owner.browsers !== manager || target?.isTornDown != false {
                target = owner
            }
            guard let target, !target.isTornDown else { return }
            switch outcome {
            case .stayed:
                CraLog.note("close tab: the page asked, Cancel keeps the tab")
                target.store.closeCanceled(page)
                if target.store.item(page) != nil { target.store.selectTab(page, window: target.windowID) }
            case .closed, .forced:
                if !target.askPagesBeforeClosing(rest, asked: asked, then: close) { close(target) }
            }
        }
        switch start {
        case .asking: return true
        case .alreadyAsking:
            asked()
            return true
        case .noPage: return askPagesBeforeClosing(rest, asked: asked, then: close)
        }
    }

    /// The space's open tabs, the latest first, a split as one card (#554). A pinned tab that was
    /// closed (unloaded) isn't open: ⌃Tab doesn't list it, nor a pinned split none of whose panes is open,
    /// nor a Favorite closed with ⌘W whose page kept running (#784, as in Arc).
    private func openRecentCards(limit: Int, allSpaces: Bool = false) -> [RecentTabOrder.Card] {
        let recent = allSpaces ? store.recentCardsInAllSpaces(limit: .max, window: windowID)
            : store.recentCards(in: focusedSpaceID, limit: .max, window: windowID)
        return Array(recent.lazy.filter { [self] card in
            card.panes.contains {
                RecentTabOrder.listsPane(selected: $0 == selectedTabID, pinned: store.isPinned($0), loaded: app.runtime(for: $0) != nil,
                                         closedWithCmdW: store.favoritesClosedWithCmdW.contains($0),
                                         closing: closingFromSwitcher.contains($0))
            }
        }.prefix(limit))
    }

    /// Unload Tab (TabUnload; Cra's own, Zen's, asked on X, Victor 5 Dec 2026): the tab's page closes now, in every window
    /// that holds it, as a pinned tab's ⌘W closes it, but the tab stays on its page: opened again, it loads that page with
    /// its back and forward list (PageHistory). A split's panes go together. The open tab first hands over to the newest
    /// tab shown before that is still loaded, else to none. A page that asks before it closes isn't asked (Zen doesn't).
    func unloadTab(_ id: UUID) {
        guard store.item(id)?.isTab == true else { return }
        let panes = store.paneTabIDs(for: id)
        let holders = app.mainWindows.filter { w in panes.contains { w.browsers.runtime(for: $0) != nil } }
        guard !holders.isEmpty else { return }
        let wasSelected = selectedTabID.map(panes.contains) ?? false
        if wasSelected { store.selectTab(store.unloadSuccessor(of: id, window: windowID), window: windowID) }
        for p in panes {
            for w in holders { w.browsers.unload(p); w.dropPeeks(from: p) }
        }
        CraLog.note("unload tab: \(panes.count) page\(panes.count == 1 ? "" : "s") closed\(wasSelected ? ", the open tab handed over" : "")")
    }

    func resetPinnedTab(_ id: UUID) {
        guard let home = store.resetPinnedTab(id, window: windowID) else { return }
        app.runtime(for: id)?.browser.loadURL(home)
    }

    /// Arc's ⌘-click on the favicon of a pinned tab away from its page ("Separate From Pinned
    /// Tab", GitHub #139): the page moves to a new Today tab at the top, the pinned tab goes back
    /// to its page and stays open.
    /// Open Tab in Little Window (#2161): the tab's page in a Little Window, in the tab's space, profile and
    /// container; the tab stays. An incognito tab's opens in a normal one, as Arc's ⌥⌘-click does: no Little
    /// Window is incognito, so it takes nothing from the incognito space.
    func openTabInLittleWindow(_ id: UUID) {
        guard let url = store.item(id)?.tab?.url, !url.isEmpty else { return }
        CraLog.note("open tab in little window")
        if isIncognito {
            app.openLittleWindow(url: url)
            return
        }
        app.openLittleWindow(url: url, space: store.spaceID(ofItem: id, window: windowID), fromTab: id)
    }

    func separatePinnedTab(_ id: UUID) {
        guard let t = store.item(id)?.tab, store.isPinned(id), t.url != t.savedURL else { return }
        separatePageIntoToday(id, tab: t)
    }

    /// Arc's ⌘-click on a Favorite (#801, Arc 1.174.2 measured 25 Nov 2026): its page moves to a new Today
    /// tab at the top, in the background and saved read, never visited; the Favorite stays open, back on its
    /// pinned page. Even at home, the existing document moves and the Favorite opens a fresh page.
    func separateFavorite(_ id: UUID) {
        guard let t = store.item(id)?.tab, store.isFavorite(id) else { return }
        separatePageIntoToday(id, tab: t)
        CraLog.note("favorite separated: page to a new Today tab at the top, favorite \(t.url != t.savedURL ? "back on its pinned page" : "kept")")
    }

    /// Edit Pinned URL… (#54): Arc's dialog with the pinned URL. A page showing the old
    /// pinned URL loads the new one; one navigated away stays where it is.
    func editPinnedURL(_ id: UUID) {
        guard let window, let tab = store.item(id)?.tab, store.isPinned(id), tab.liveItemURL == nil else { return }
        DialogPanel.present(over: window) { [weak self] close in
            EditPinnedURLDialog(url: tab.savedURL, onSave: { url in
                close()
                guard let self, let before = self.store.item(id)?.tab, self.store.setPinnedURL(id, to: url),
                      before.url == before.savedURL, before.url != url else { return }
                self.app.runtime(for: id)?.browser.loadURL(url)
            }, onCancel: close)
        }
    }

    func cycleTab(_ delta: Int) {
        let tabs = store.shortcutTabs(in: focusedSpaceID, window: windowID)
        guard !tabs.isEmpty else { return }
        let index = selectedTabID.flatMap(tabs.firstIndex(of:)) ?? (delta > 0 ? -1 : 0)
        store.selectTab(tabs[(index + delta + tabs.count) % tabs.count], window: windowID)
    }

    /// View ▸ Zoom In / Zoom Out (⌘+ ⌘−): Chrome's next step, and Arc's toast names it ("125%", #856).
    func zoom(in zoomIn: Bool) {
        guard let label = currentBrowser?.zoomStep(in: zoomIn) else { return }
        showToast(label)
    }

    /// View ▸ Zoom to Actual Size (⌘0), with Arc's "100%" toast (#856).
    func resetPageZoom() {
        guard let label = currentBrowser?.resetZoomShowing() else { return }
        showToast(label)
    }

    /// cra://debug?pageScale=<factor> pinches the front page to that scale (as a trackpad pinch does);
    /// pageScale=read:<label> logs "page scale <label>: <visualViewport.scale> zoom level: <n>".
    func debugPageScale(_ value: String) {
        guard let b = currentBrowser else { return CraLog.note("page scale: no page") }
        if let factor = Double(value) {
            b.sendDevToolsMethod("Emulation.setPageScaleFactor", params: #"{"pageScaleFactor":\#(factor)}"#) { _, error in
                CraLog.note("page scale set \(factor)\(error.map { ": \($0)" } ?? "")")
            }
            return
        }
        let label = value.hasPrefix("read:") ? String(value.dropFirst(5)) : value
        b.sendDevToolsMethod("Runtime.evaluate", params: #"{"expression":"window.visualViewport.scale","returnByValue":true}"#) { result, error in
            let object = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let scale = ((object?["result"] as? [String: Any])?["value"] as? NSNumber)?.doubleValue
            DispatchQueue.main.async {
                CraLog.note("page scale \(label): \(scale.map { String(format: "%.2f", $0) } ?? "? \(error ?? "")") zoom level: \(b.zoomLevel())")
            }
        }
    }

    /// Send To… an easel: the capture goes on it, under what is there, and its tab comes forward
    /// (a new one when it has none open).
    private func sendCapture(_ png: Data, toEasel id: UUID, source: Easel.Capture? = nil, in little: LittleWindowController? = nil) {
        guard EaselFiles.add(picture: png, to: id, source: source) else {
            showEaselCaptureFailure(png, in: little)
            return
        }
        CraLog.note("capture sent to an easel, which now holds \(EaselFiles.current(id).items.count) items")
        let url = Easel(id: id).url
        // Prefer the copy in this Space. Standalone windows can only select their
        // own tabs, even if the same Easel is open elsewhere.
        let local = store.visibleTabs(in: focusedSpaceID).first { $0.tab?.url == url }
        let tab = local ?? store.profileTabs(window: windowID).first { $0.tab?.url == url }
        if let tab {
            // An easel open in a tab took the capture on its canvas (EaselFiles.add): unloading it
            // would save what it showed before over the file. One asleep opens from the file.
            if EaselFiles.canvas(for: id) == nil { browsers.unload(tab.id) }
            store.selectTab(tab.id, window: windowID)
            refresh()
        } else {
            _ = store.createTab(url: url, title: EaselFiles.load(id).title, select: true, window: windowID)
        }
    }

    /// Testing without the pointer (cra://debug?captureToEasel=1): the visible page captured and
    /// the capture menu's New Easel chosen.
    func debugCaptureToEasel(send: Bool = false) {
        currentBrowser?.captureScreenshot(params: #"{"format":"png"}"#) { [weak self] shot, _ in
            MainActor.assumeIsolated {
                let o = shot.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                let png = (o?["data"] as? String).flatMap { Data(base64Encoded: $0) }
                // send: Send To… the easel edited last, as if picked from its menu.
                // A capture of the whole visible page, so it can go live like a dragged one.
                guard let self, let b = self.currentBrowser, let png,
                      let rt = self.browsers.visibleRuntime, let rect = self.pageScreenRect(rt) else { self?.captureFinished(.newEasel, png); return }
                let area = CGRect(origin: .zero, size: rect.size)
                self.captureSource(b, rect: area, page: rect.size) { [weak self] source in
                    if send, let last = EaselFiles.all().first { self?.sendCapture(png, toEasel: last.id, source: source); return }
                    self?.captureFinished(.newEasel, png, in: nil, source: source)
                }
            }
        }
    }

    /// Where a capture came from, for an easel (Arc's WebCard): the page's address and title, its
    /// CSS viewport and scroll, and the captured area in CSS pixels, read from the page.
    func captureSource(_ b: CraBrowser, rect: CGRect, page: CGSize, done: @escaping (Easel.Capture?) -> Void) {
        let url = b.currentURL, title = b.currentTitle
        guard Easel.webAddress(url) != nil else { done(nil); return }
        // Without the page's answer the capture keeps its address and title, and can't go live.
        let plain = Easel.Capture(url: url, title: title.isEmpty ? nil : title, image: "", captured: Date())
        var answered = false
        let finish: (Easel.Capture) -> Void = { capture in
            guard !answered else { return }
            answered = true
            done(capture)
        }
        // Chromium holds a page's answers back while its next address hasn't responded ("Still
        // waiting for … to respond"), so the capture waited for ever and no easel was made. The
        // picture is already taken: after the deadline it goes on without the page's scroll.
        DispatchQueue.main.asyncAfter(deadline: .now() + ContentCapture.sourceAnswerWait) {
            if !answered { CraLog.note("capture: the page didn't say where it is scrolled, sent without") }
            finish(plain)
        }
        let navigation = b.navigationStarts
        let script = """
        (() => {
          const v = window.visualViewport;
          return [scrollX, scrollY, innerWidth, innerHeight, v?.offsetLeft ?? 0, v?.offsetTop ?? 0, v?.scale ?? 1];
        })()
        """
        let params = (try? JSONSerialization.data(withJSONObject: ["expression": script, "returnByValue": true])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        b.evaluate(inIsolatedWorld: PageScript.world, params: params) { result, _ in
            let metrics = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                .flatMap { ($0["result"] as? [String: Any])?["value"] as? [Double] }
            DispatchQueue.main.async {
                guard !answered, b.navigationStarts == navigation, b.currentURL == url,
                      let v = metrics, v.count == 7, v.allSatisfy(\.isFinite),
                      page.width > 0, v[2] > 0, v[3] > 0, v[6] > 0 else { finish(plain); return }
                // The live card restores the layout viewport. Its crop includes the pan inside
                // that viewport and reverses the magnification used by the original screenshot.
                let cssPerPoint = v[2] / page.width / v[6]
                finish(Easel.Capture(url: url, title: plain.title, image: "", captured: plain.captured,
                                     viewport: .init(v[2], v[3]), scroll: .init(v[0], v[1]),
                                     area: .init(x: v[4] + rect.minX * cssPerPoint, y: v[5] + rect.minY * cssPerPoint,
                                                 width: rect.width * cssPerPoint, height: rect.height * cssPerPoint)))
            }
        }
    }

    /// The capture menu's choice, once the overlay is down.
    func captureFinished(_ action: CaptureOverlay.Action?, _ png: Data?, in peek: LittleWindowController? = nil,
                         from: (browser: CraBrowser, rect: CGRect, page: CGSize)? = nil) {
        if action?.goesToAnEasel == true, let from, let png {
            captureSource(from.browser, rect: from.rect, page: from.page) { [weak self] source in
                self?.captureFinished(action, png, in: peek, source: source)
            }
            return
        }
        captureFinished(action, png, in: peek, source: nil)
    }

    func captureFinished(_ action: CaptureOverlay.Action?, _ png: Data?, in little: LittleWindowController?, source: Easel.Capture?) {
        if let little {
            if little.canCapturePage, action != nil || NSApp.isActive { little.focusPage() }
        } else if action != nil || NSApp.isActive, window?.isVisible == true {
            window?.makeKey()
            currentBrowser?.setFocused(true)
        }
        switch action {
        case .copy?:
            guard let png else { return }
            PageCommands.copyCapture(png, from: little as PageCommandHost? ?? self)
            if let little { little.showToast("Screenshot Copied to Clipboard") } else { showToast("Screenshot Copied to Clipboard") }
        case .save?:
            guard let png else { return }
            if let little, let window = little.window { PageCommands.saveCapture(png, over: window, host: little) }
            else { saveCapture(png) }
        case .message?:
            if let png { sendCaptureViaMessages(png, in: little) }
        case .newEasel?:
            guard let png else { return }
            guard let easel = EaselFiles.create(withPicture: png, source: source) else {
                showEaselCaptureFailure(png, in: little)
                return
            }
            _ = store.createTab(url: easel.url, title: easel.title, select: true, window: windowID)
            revealForLittleWindowEasel(from: little)
        case .sendToEasel(let id)?:
            guard let png else { return }
            sendCapture(png, toEasel: id, source: source, in: little)
            revealForLittleWindowEasel(from: little)
        case .retake?:
            capturePage(in: little)
        case .edit?, nil:
            // Edit stays in the capture (its editor); it never ends the mode.
            break
        }
    }

    /// The capture menu's Copy: the capture on the clipboard (the test copy's own with CRA_TEST_PASTEBOARD).
    func copyCaptureImage(_ png: Data) { PageCommands.copyCapture(png, from: self) }

    /// Save to Library put a capture in Library ▸ Media or took it out (#2154): Media shows that folder, and an open Media
    /// page reads it again (its first capture makes the folder, which nothing watched yet).
    func libraryCapturesChanged() {
        let folders = MediaLibrary.showingCaptures(store.settings.mediaFolders)
        if folders != store.settings.mediaFolders { store.settings.mediaFolders = folders }
        MediaScanner.shared.foldersChanged()
    }

    /// Arc's "Send via iMessage…": Messages' compose window with the capture attached, over the capture, which stays up
    /// until that window has gone (`done`, #2154).
    func sendCaptureViaMessages(_ png: Data, in peek: LittleWindowController? = nil, from window: NSWindow? = nil, done: @escaping () -> Void = {}) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Cra Captures", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(PageCommands.captureFileName())
        guard (try? png.write(to: url)) != nil, let service = NSSharingService(named: .composeMessage),
              service.canPerform(withItems: [url]) else {
            showCaptureToast(L10n.tr("Messages Isn't Available"), in: peek)
            done()
            return
        }
        CaptureShare.perform(service, items: [url], from: window ?? peek?.window ?? self.window, done: done)
    }

    // MARK: Arc parity (docs/arc-parity.md)

    /// Arc's Window ▸ Stay On Top: the window floats over other apps' windows.
    var staysOnTop: Bool { store.window(windowID).stayOnTop }
    func toggleStayOnTop() {
        store.updateWindow(windowID) { $0.stayOnTop.toggle() }
        applyStayOnTop()
    }

    /// Arc's Reveal Tab in Sidebar / Reveal Current Tab (⌃Space): the sidebar comes out with the
    /// open tab's folders and pinned section open, and scrolls to it. A hidden sidebar slides out over the
    /// page as at the window's edge, without docking, holds about 3 s with the pointer elsewhere, and a
    /// second ⌃Space slides it back, as in Arc 1.175 (#1094; it used to dock, and the page reflowed).
    func revealSelectedTab() {
        guard let id = selectedTabID else { return }
        if !sidebarVisible, let floating = floatingSidebar, floating.isShown,
           FloatingSidebarKeepOut.revealPressSlidesBack(revealOut: floatingOpenedByKey) {
            floating.hide(animated: true)
            return
        }
        store.revealInSidebar(store.splitContaining(id)?.id ?? id, window: windowID)
        if sidebarUI.libraryPage != nil { closeLibrary() }
        if !sidebarVisible {
            if let floating = floatingSidebar {
                slideFloatingSidebarOutByKey(floating, why: "Reveal Current Tab")
            } else {
                toggleSidebar()
            }
        }
        let ui = sidebarUI, space = focusedSpaceID
        DispatchQueue.main.async { SpaceListView.jumpToSelected(for: ui, space: space) }
    }

    /// A key slides the floating sidebar out (⌃Space, or ⌘S over a full-screen page): it holds about 3 s with the
    /// pointer elsewhere, then the pointer decides; Esc or a click outside it sends it back (#1094, #1171).
    func slideFloatingSidebarOutByKey(_ floating: FloatingSidebarController, why: String) {
        let at = Date()
        floatingRevealedAt = at
        floatingOpenedByKey = true
        floating.show(why: why)
        // When the hold runs out, the pointer decides, still or not (#1094).
        DispatchQueue.main.asyncAfter(deadline: .now() + FloatingSidebarKeepOut.revealHold + 0.05) { [weak self, weak floating] in
            guard self?.floatingRevealedAt == at else { return }
            floating?.lookAtPointer()
        }
    }

    /// Arc's Switch to Split View 1–4 (⌃⇧1…4): the n-th pane of the open split.
    func selectSplitPane(_ n: Int) {
        guard let current = selectedTabID else { return }
        let panes = store.paneTabIDs(for: current)
        guard panes.count > 1, n >= 1, n <= panes.count else { return }
        store.selectTab(panes[n - 1], window: windowID)
    }

    /// Chrome's extensions page, as the Site Control Center's Manage Extensions… opens it.
    func openExtensionsPage() { openTab("chrome://extensions") }

    /// Arc's Open Extensions (⌘E): the Site Control Center, as if its sliders were clicked.
    func openSiteControls() { showSiteControlsFromTheirButton() }

    /// Arc's Tabs ▸ Reset all tabs in this Space: every pinned tab away from its page goes back.
    func resetAllPinnedTabs() {
        guard !isStandalone else { return }
        for t in pinnedTabsAway { resetPinnedTab(t.id) }
    }

    /// The focused space's pinned tabs away from their saved page, folders included, Favorites not:
    /// what Reset all tabs in this Space takes back.
    private var pinnedTabsAway: [SidebarItem] {
        store.tabs(under: store.focusedSpace(window: windowID).pinnedContainerID).filter { t in
            t.tab.map { $0.url != $0.savedURL } == true
        }
    }

    /// What the Tabs menu's rows can act on in this window's focused space (CraCore TabsMenu, #622).
    func tabsMenuFacts(littleWindowInFront: Bool) -> TabsMenu.Facts {
        let selection: TabsMenu.Facts.Selection = switch selectedTabID.flatMap({ store.rootContainer(of: $0) }) {
        case .favorites: .favorite
        case .pinned: .pinned
        case .today: .today
        case nil: .none
        }
        // Counted only as far as the rules look (one tab, another tab) and stopped at the first
        // clearable Today row: AppKit checks every row on each menu check, at any sidebar size.
        let count = store.visibleTabCount(in: focusedSpaceID, upTo: 2, window: windowID, including: selectedTabID)
        return TabsMenu.Facts(selection: selection, tabs: count,
                              clearableToday: store.todayHasClearable(playing: sidebarUI.audibleTabIDs, windowID: windowID),
                              resettablePinned: !pinnedTabsAway.isEmpty,
                              window: isBlank ? .blank : isIncognito ? .incognito : .normal,
                              littleWindowInFront: littleWindowInFront, makingSpace: sidebarUI.spaceCreation != nil,
                              cards: store.settings.folderCards)
    }

    /// Arc's Edit ▸ Copy URL as Quote, Save Page As and the page captures, on the open tab (PageCommands).
    func copyURLAsQuote() { PageCommands.copyURLAsQuote(self) }
    func savePageAs() { PageCommands.savePageAs(self) }
    func installPageAsApp() { PageCommands.installApp(self) }

    func captureFullPage() {
        PageCommands.captureFullPage(self)
    }

    func capturePortrait(anchor: NSView? = nil, quick: Bool = false) {
        PageCommands.capturePortrait(self, anchor: anchor, quick: quick)
    }

    /// The toast's Save: Arc's "Save Capture Image" panel, in Downloads.
    /// The capture menu's Save…: the save panel as a sheet on `sourceWindow` (the capture's, which stays up), `done` once
    /// it has gone (#2154).
    func saveCapture(_ png: Data, over sourceWindow: NSWindow? = nil, done: @escaping () -> Void = {}) {
        guard let window = sourceWindow ?? window else { return done() }
        PageCommands.saveCapture(png, over: window, host: self, done: done)
    }

    // MARK: Tab switcher

    /// ⌃Tab / ⌃⇧Tab: Arc's switcher over recent tabs, every space's as in Arc 1.177 (`allSpaces`, #1526), or the
    /// space's own with "⌃Tab stays in the current Space". ⌃⌥Tab (#467, not in Arc): every space's, each card naming
    /// its space (`labelsSpaces`); Arc's ⌃Tab cards show the page alone.
    func cycleRecentTabs(_ delta: Int, event: NSEvent?, allSpaces: Bool = false, labelsSpaces: Bool? = nil) {
        let theme = focusedSpace.theme
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if !tabSwitcher.isOpen {
            tabSwitcher.isDark = dark
            tabSwitcher.highlight = theme.switcherHighlight(dark: dark)
            tabSwitcher.palette = theme.palette
            closingFromSwitcher = []
        }
        tabSwitcher.cycle(delta, current: selectedTabID, event: event) { [weak self] in
            self?.tabSwitcherItems(allSpaces: allSpaces, labelsSpaces: labelsSpaces ?? allSpaces) ?? []
        }
        // The pages on screen are the freshest thumbnails there are: retake them for their card
        // (every pane of a split on screen).
        guard tabSwitcher.isOpen else { return }
        for current in browsers.visibleTabIDs {
            browsers.captureSnapshot(current) { [weak self] in
                guard let self else { return }
                self.tabSwitcher.updateSnapshot(current, self.app.runtime(for: current)?.snapshot?.switcher)
            }
        }
    }

    func tabSwitcherItems(allSpaces: Bool, labelsSpaces: Bool? = nil) -> [TabSwitcher.Item] {
        openRecentCards(limit: TabSwitcherMetrics.maxItems, allSpaces: allSpaces).compactMap { card in
            let id = card.opens
            guard let it = store.item(id), let tab = it.tab else { return nil }
            let space = (labelsSpaces ?? allSpaces) ? store.spaceID(ofItem: id, window: windowID).flatMap(store.space) : nil
            var item = TabSwitcher.Item(id: id, title: it.displayTitle, iconKey: tab.iconKey, snapshot: app.runtime(for: id)?.snapshot?.switcher,
                                        space: space.map { TabSwitcher.SpaceLabel(title: $0.title, icon: SpaceMenuIcon.image(for: $0)) })
            if card.isSplit {
                let split = store.item(card.id)?.split
                item.arrangement = split?.arrangement
                item.orientation = split?.orientation ?? .horizontal
                let factors = SplitPaneLayout.normalizedFactors(ids: card.panes, stored: split?.widthFactors ?? [:])
                item.panes = card.panes.compactMap { pid in
                    guard let p = store.item(pid), let t = p.tab else { return nil }
                    return TabSwitcher.Pane(id: pid, title: p.displayTitle, iconKey: t.iconKey, snapshot: app.runtime(for: pid)?.snapshot?.switcher,
                                            width: factors[pid] ?? 1 / CGFloat(card.panes.count))
                }
            }
            return item
        }
    }

    /// ⌘W in the switcher (#2473, Arc's too): the card's tab closes as ⌘W on the tab itself closes it, a pinned tab back to
    /// its page and a Favorite only deselected. A split is one card, so all its panes close. Its card is gone at once
    /// (`closingFromSwitcher`), so letting go of ⌃ before the page is gone never goes back to it. A page that asks
    /// "Leave site?" closes the switcher, which would be in front of the question.
    func closeSwitcherCard(_ card: TabSwitcher.Item) {
        let panes = card.panes.isEmpty ? [card.id] : card.panes.map(\.id)
        closingFromSwitcher.formUnion(panes)
        // One pane of a pinned split closes them all (closeTab). The pane picking the card goes to is last, so closing a
        // split on screen doesn't hop through its panes.
        let tabs = store.isPinned(card.id) ? [card.id] : panes.filter { $0 != card.id } + [card.id]
        let audible = tabs.filter(isAudible)
        var pages: [UUID] = []
        for page in tabs.flatMap({ pagesClosing($0, fromItsMenu: false) }) where !pages.contains(page) { pages.append(page) }
        CraLog.note("tab switcher: closing a card of \(panes.count) tab\(panes.count == 1 ? "" : "s")")
        let close: (MainWindowController) -> Void = { [weak self] window in
            // One ⇧⌘T brings all a split's tabs back.
            if tabs.count > 1 { window.store.keepClosedPicks(tabs, front: window.selectedTabID.flatMap { tabs.contains($0) ? $0 : nil }) }
            for id in tabs { window.closeTab(id, commandW: true, audibleWhenAsked: audible.contains(id)) }
            self?.closingFromSwitcher.subtract(panes)
        }
        let asked: () -> Void = { [weak self] in
            self?.closingFromSwitcher.subtract(panes)
            self?.tabSwitcher.cancel()
        }
        if !askPagesBeforeClosing(pages, asked: asked, then: close) { close(self) }
    }

    /// Centred on the whole window, like Arc (sidebar included).
    func showTabSwitcherPanel() {
        guard let window else { return }
        if tabSwitcherPanel.parent !== window { window.addChildWindow(tabSwitcherPanel, ordered: .above) }
        positionTabSwitcherPanel(in: window)
        tabSwitcherPanel.orderFront(nil)
        // The pages on screen are the freshest thumbnails there are: retake them for their card
        // (every pane of a split on screen).
        for current in browsers.visibleTabIDs where tabSwitcher.items.contains(where: { card in
            card.id == current || card.panes.contains { $0.id == current }
        }) {
            browsers.captureSnapshot(current) { [weak self] in
                guard let self else { return }
                self.tabSwitcher.updateSnapshot(current, self.browsers.runtime(for: current)?.snapshot?.switcher)
            }
        }
    }

    func hideTabSwitcherPanel() {
        guard let panel = tabSwitcherPanelIfLoaded else { return }
        if panel.parent != nil { window?.removeChildWindow(panel) }
        panel.orderOut(nil)
    }
}
