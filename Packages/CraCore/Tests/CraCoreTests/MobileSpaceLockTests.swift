import CraCore
import Foundation
import Testing

/// The Mac's locked spaces on the phone (Discussion #929).
struct MobileSpaceLockTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A Mac's sidebar with a locked "Secret" and an open "Work", a pinned tab, a folder with one and a Today tab in each.
    private struct Mac {
        var document = SidebarDocument.fresh()
        var secret: UUID { document.spaces[0].id }
        var work: UUID { document.spaces[1].id }

        init() {
            document.spaces[0].title = "Secret"
            document.spaces[0].locked = true
            let id = UUID()
            let boxes = [SidebarItem.container(.favorites(spaceID: id)), .container(.pinned(spaceID: id)), .container(.today(spaceID: id))]
            document.items += boxes
            document.spaces.append(Space(id: id, title: "Work", emoji: "💼", theme: SpaceTheme.presets[0], favoritesContainerID: boxes[0].id,
                                         pinnedContainerID: boxes[1].id, todayContainerID: boxes[2].id, createdAt: Date(timeIntervalSince1970: 0)))
            document.spaceOrder.append(id)
            for space in document.spaces {
                let name = space.title.lowercased()
                let pinned = SidebarItem.tab("https://\(name).example/pinned", title: "\(space.title) pinned", parent: space.pinnedContainerID)
                var folder = SidebarItem.folder("\(space.title) folder", parent: space.pinnedContainerID)
                let inside = SidebarItem.tab("https://\(name).example/inside", title: "\(space.title) inside", parent: folder.id)
                folder.children = [inside.id]
                let today = SidebarItem.tab("https://\(name).example/today", title: "\(space.title) today", parent: space.todayContainerID)
                document.items += [pinned, folder, inside, today]
                for i in document.items.indices {
                    if document.items[i].id == space.pinnedContainerID { document.items[i].children = [pinned.id, folder.id] }
                    if document.items[i].id == space.todayContainerID { document.items[i].children = [today.id] }
                }
            }
        }
    }

    private func lock(_ mac: Mac, open: Bool = false) -> MobileSpaceLock {
        var lock = MobileSpaceLock()
        lock.read(mac.document)
        if open {
            lock.go(to: .space(mac.secret), at: now)
            lock.unlock(mac.secret, at: now)
        }
        return lock
    }

    private func tab(_ name: String, space: UUID? = nil, incognito: Bool = false) -> MobileTab {
        MobileTab(url: "https://\(name).example/", title: name, lastActive: now, isIncognito: incognito, space: space)
    }

    // MARK: When it locks

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func leavingCraLocksEverySpace() {
        let mac = Mac()
        var lock = lock(mac, open: true)
        #expect(lock.locked.isEmpty)
        lock.leaveApp()
        #expect(lock.locked == [mac.secret])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func anotherSpaceLocksItAtOnce() {
        let mac = Mac()
        var lock = lock(mac, open: true)
        lock.go(to: .space(mac.secret), at: now)
        #expect(lock.locked.isEmpty, "its own tabs, and the sheet on it, keep it open")
        lock.go(to: .space(mac.work), at: now)
        #expect(lock.locked == [mac.secret])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func elsewhereItHasFifteenMinutes() {
        let mac = Mac()
        var lock = lock(mac, open: true)
        #expect(lock.nextLock == nil, "nothing is due while it is on screen")
        let later = now.addingTimeInterval(3600)
        lock.go(to: .elsewhere, at: later)
        #expect(lock.nextLock == later.addingTimeInterval(15 * 60), "counted from when it was left")
        lock.lockAway(at: later.addingTimeInterval(15 * 60 - 1))
        #expect(lock.locked.isEmpty)
        // Back in time, the count starts over.
        lock.go(to: .space(mac.secret), at: later.addingTimeInterval(15 * 60 - 1))
        #expect(lock.locked.isEmpty && lock.nextLock == nil)
        lock.go(to: .elsewhere, at: later.addingTimeInterval(3600))
        // Back too late, with the timer late too: it asks.
        lock.go(to: .space(mac.secret), at: later.addingTimeInterval(3600 + 15 * 60))
        #expect(lock.locked == [mac.secret])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func aLockFollowsTheMac() {
        var mac = Mac()
        var lock = lock(mac, open: true)
        mac.document.spaces[1].locked = true
        lock.read(mac.document)
        #expect(lock.locked == [mac.work], "one added holds at once, and the open one stays open")
        mac.document.spaces[0].locked = false
        mac.document.spaces[1].locked = false
        lock.read(mac.document)
        #expect(lock.locked.isEmpty && lock.withLock.isEmpty)
        mac.document.spaces[0].locked = true
        lock.read(mac.document)
        #expect(lock.locked == [mac.secret], "a lock taken off and put on again asks again")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func onlyASpaceWithALockOpens() {
        let mac = Mac()
        var lock = lock(mac)
        lock.unlock(mac.work, at: now)
        mac.document.spaces.forEach { #expect(lock.locked.contains($0.id) == ($0.id == mac.secret)) }
        #expect(!lock.covers(spaces: [], row: [], searching: true))
    }

    // MARK: What it hides

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func theSheetKeepsItsNameAndIconOnly() throws {
        let mac = Mac()
        let shown = MobileSpaces.spaces(in: mac.document, openFolders: Set(mac.document.items.map(\.id)), newTab: true, locked: lock(mac).locked)
        #expect(shown.map(\.title) == ["Secret", "Work"])
        #expect(shown[0].isLocked && shown[0].rows.isEmpty && shown[0].emoji == mac.document.spaces[0].emoji)
        #expect(!shown[1].isLocked && shown[1].rows.count == 6)
        let open = MobileSpaces.spaces(in: mac.document, locked: lock(mac, open: true).locked)
        #expect(!open[0].isLocked && open[0].rows.count == 4)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func searchAndTheRowsUnderItLeaveItsTabsOut() {
        let mac = Mac()
        let hidden = lock(mac).visible(mac.document)
        #expect(MobileSuggestions.macSites(in: hidden).allSatisfy { $0.space == mac.work })
        #expect(MobileRecentTabs.rows(open: [], archived: [], mac: hidden).map(\.title) == ["Work pinned", "Work inside"])
        let open = lock(mac, open: true).visible(mac.document)
        #expect(open == mac.document)
        // What a row opens is its space's, so it locks with it.
        let row = MobileSuggestions.rows(typed: "secret", completions: [], sites: MobileSuggestions.macSites(in: open)).first
        #expect(row?.space == mac.secret)
        #expect(MobileRecentTabs.rows(open: [], archived: [], mac: open).first?.space == mac.secret)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func thePinMenuSaysNothingOfWhatIsInIt() throws {
        let mac = Mac()
        let url = "https://secret.example/pinned"
        #expect(try #require(MobilePinMenu.menu(for: url, in: mac.document)).isPinned)
        let menu = try #require(MobilePinMenu.menu(for: url, in: lock(mac).visible(mac.document)))
        #expect(menu.spaces.map(\.title) == ["Secret", "Work"], "it can still be pinned to")
        #expect(!menu.isPinned)
        #expect(menu.folders.map(\.space.title) == ["Work"])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func itsTabsStayOutOfEveryList() {
        let mac = Mac()
        let secret = tab("secret", space: mac.secret), work = tab("work", space: mac.work), plain = tab("plain"), page = tab("page")
        var document = MobileTabsDocument(tabs: [plain, work, secret, page], selected: page.id,
                                          archived: [tab("old", space: mac.secret), tab("older")])
        let locked = lock(mac)
        #expect(locked.hides(secret) && !locked.hides(work) && !locked.hides(plain))
        let shown = document.visible(with: locked)
        #expect(shown.suggestedTabs.map(\.title).sorted() == ["older", "page", "plain", "work"])
        #expect(!shown.exportText.contains("secret"))
        #expect(shown.archived.map(\.title) == ["older"])
        #expect(shown.tabToSwitchTo(forPinned: secret.url, incognito: false) == nil)
        #expect(document.buttonPreview.map(\.title) == ["secret", "work"])
        #expect(document.buttonPreview(with: locked).map(\.title) == ["work", "plain"], "the button and the flick up pass over it")
        document.selected = secret.id
        #expect(document.buttonPreview(with: locked).map(\.title) == ["work", "plain"], "on a locked tab, the ones to its left")
        #expect(document.rowTabs.count == 4, "the tab switcher still has its card")
        #expect(document.visible(with: lock(mac, open: true)) == document)
    }

    /// A tab from no space, or another one, whose address is edited to a page of a space with a lock locks with that space.
    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func aPageOfItLoadedInAnotherTabLocksToo() {
        let mac = Mac()
        let lock = lock(mac, open: true)
        #expect(lock.space(of: nil, loadingFrom: mac.secret) == mac.secret)
        #expect(lock.space(of: mac.work, loadingFrom: mac.secret) == mac.secret)
        #expect(lock.space(of: nil, loadingFrom: mac.work) == nil)
        #expect(lock.space(of: mac.secret, loadingFrom: mac.work) == mac.secret)
        #expect(lock.space(of: mac.secret, loadingFrom: nil) == mac.secret)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func theSheetOpensOnTheLockedSpaceOfTheTab() {
        let mac = Mac()
        let lock = lock(mac, open: true)
        #expect(lock.sheetOpens(on: tab("a", space: mac.secret)) == mac.secret)
        #expect(lock.sheetOpens(on: tab("b", space: mac.work)) == nil)
        #expect(lock.sheetOpens(on: nil) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func theAppSwitcherIsCoveredOverIt() {
        let mac = Mac()
        let secret = tab("secret", space: mac.secret), work = tab("work", space: mac.work)
        for lock in [lock(mac), lock(mac, open: true)] {
            #expect(lock.covers(spaces: [mac.secret], row: [], searching: false))
            #expect(!lock.covers(spaces: [mac.work], row: [], searching: false))
            #expect(lock.covers(spaces: [mac.work], row: [work, secret], searching: false))
            #expect(!lock.covers(spaces: [], row: [work], searching: false))
        }
        #expect(lock(mac, open: true).covers(spaces: [], row: [], searching: true), "the search lists its tabs")
        #expect(!lock(mac).covers(spaces: [], row: [], searching: true))
    }

    // MARK: What is saved

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func aTabsSpaceAndTheLocksAreSaved() throws {
        let space = UUID()
        var document = MobileTabsDocument(tabs: [tab("a", space: space), tab("b"), tab("c", space: space, incognito: true)])
        document.archive(document.tabs[0].id)
        document.lockedSpaces = [space]
        let saved = try JSONDecoder().decode(MobileTabsDocument.self, from: JSONEncoder().encode(document.forDisk))
        #expect(saved.archived.map(\.space) == [space] && saved.tabs.map(\.space) == [nil])
        #expect(MobileSpaceLock(withLock: saved.lockedSpaces).hides(saved.archived[0]), "locked before the Mac's sidebar is read")
        document.restore(document.archived[0].id, now: now)
        #expect(document.selectedTab?.space == space)
    }

    /// A `tabs.json` from before, and one whose new values a later build changed, both open with their tabs.
    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func olderAndNewerTabFilesOpen() throws {
        let id = UUID().uuidString
        for extra in ["", #","space":5"#] {
            let tab = #"{"id":"\#(id)","url":"https://a.example/","lastActive":0\#(extra)}"#
            let json = #"{"tabs":[\#(tab)],"archived":[]\#(extra.isEmpty ? "" : #","lockedSpaces":"all""#)}"#
            let document = try JSONDecoder().decode(MobileTabsDocument.self, from: Data(json.utf8))
            #expect(document.tabs.count == 1 && document.tabs[0].space == nil && document.lockedSpaces.isEmpty)
        }
    }

    // MARK: Send Tabs to Your Mac

    @Test(.bug("https://github.com/crabrowser/cra/issues/929")) func aTabGoesToItsOwnSpaceOrNowhere() throws {
        let mac = Mac()
        let secret = tab("secret", space: mac.secret)
        var today = MobileMacToday()
        today.looked(at: mac.work)
        func leave(_ tab: MobileTab, macSpaces: [UUID]) -> PhonePins.Request? {
            today.leaving(.init(tab: tab.id, url: tab.url, title: tab.title, incognito: false), sendsAll: true, origin: nil,
                          lockedTo: lock(mac).ownSpace(of: tab), macPages: [], macSpaces: macSpaces, search: MobileSearch(.google), now: now)
        }
        #expect(leave(secret, macSpaces: [mac.work]) == nil, "not to the space last looked at")
        #expect(today.sent.isEmpty, "and it is sent later, once its space is there")
        #expect(try #require(leave(secret, macSpaces: [mac.work, mac.secret])).spaceID == mac.secret)
        #expect(try #require(leave(tab("plain"), macSpaces: [mac.secret, mac.work])).spaceID == mac.work)
    }
}
