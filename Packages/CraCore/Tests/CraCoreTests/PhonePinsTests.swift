import CraCore
import Foundation
import Testing

/// Arc Search's "Pin to Space:" from the iPhone: the requests a phone writes beside the sync bundle, what a Mac does
/// with them, and what the phone shows while they wait (#829).
struct PhonePinsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 24 * 3600

    /// "Work" with a pinned tab, a folder "Docs" holding a folder "Specs", a live folder and a Today tab; and "Play".
    struct Sidebar {
        var doc = SidebarDocument.fresh()
        let work: Space
        var play: Space
        let mail: SidebarItem
        let docs: SidebarItem
        let specs: SidebarItem
        let live: SidebarItem
        let story: SidebarItem

        init() {
            work = doc.spaces[0]
            mail = .tab("https://mail.example/", title: "Mail", parent: work.pinnedContainerID)
            docs = .folder("Docs", parent: work.pinnedContainerID)
            specs = .folder("Specs", parent: docs.id)
            var l = SidebarItem.folder("PRs", parent: work.pinnedContainerID)
            l.liveFolder = LiveFolderData()
            live = l
            story = .tab("https://news.example/story", title: "Story", parent: work.todayContainerID)
            doc.items += [mail, docs, specs, live, story]
            let id = UUID()
            let boxes = [SidebarItem.container(.favorites(spaceID: id)), .container(.pinned(spaceID: id)), .container(.today(spaceID: id))]
            doc.items += boxes
            play = Space(id: id, title: "Play", emoji: "🎮", theme: work.theme, favoritesContainerID: boxes[0].id,
                         pinnedContainerID: boxes[1].id, todayContainerID: boxes[2].id, createdAt: Date())
            doc.spaces.append(play)
            doc.spaceOrder.append(id)
            set(children: [mail.id, docs.id, live.id], of: work.pinnedContainerID)
            set(children: [specs.id], of: docs.id)
            set(children: [story.id], of: work.todayContainerID)
        }

        mutating func set(children: [UUID], of id: UUID) {
            doc.items[doc.items.firstIndex { $0.id == id }!].children = children
        }

        func children(of id: UUID) -> [UUID] { doc.items.first { $0.id == id }!.children }
    }

    func pin(_ url: String, in space: UUID, folder: UUID? = nil, ago: TimeInterval = 60) -> PhonePins.Request {
        .pin(url: url, title: "Page", spaceID: space, folderID: folder, at: now.addingTimeInterval(-ago))
    }

    // MARK: A Mac carries out the requests

    /// GitHub #1670: a Mac on CloudKit reads the phone's file in its mirror and in the Documents container
    /// (CloudSyncRoute.phonePinsFolders), so it can see one request twice. It is carried out once.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1670"))
    func aRequestReadFromTwoFoldersIsCarriedOutOnce() {
        let s = Sidebar()
        let request = pin("https://phone.example/a", in: s.work.id)
        let plan = PhonePins.plan([request, request], in: s.doc, handled: [], now: now)
        #expect(plan.handled == [request.id])
        #expect(plan.steps.count == 1)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func aPinLandsAtTheEndOfTheSpacesPinnedTabsAsTheRequestsTab() throws {
        let s = Sidebar()
        let request = pin("https://phone.example/a", in: s.work.id)
        let plan = PhonePins.plan([request], in: s.doc, handled: [], now: now)
        #expect(plan.handled == [request.id])
        guard case .add(let item)? = plan.steps.first, plan.steps.count == 1 else { Issue.record("one tab to add"); return }
        #expect(item.id == request.id, "the tab takes the request's id, so two Macs make the same tab")
        #expect(item.parentID == s.work.pinnedContainerID)
        #expect(item.createdAt == request.createdAt)
        #expect(item.tab?.url == "https://phone.example/a" && item.tab?.savedURL == "https://phone.example/a" && item.tab?.savedTitle == "Page")
        var doc = s.doc
        PhonePins.apply(plan.steps[0], to: &doc)
        #expect(doc.items.first { $0.id == s.work.pinnedContainerID }!.children == [s.mail.id, s.docs.id, s.live.id, request.id],
                "phone pins land at the bottom of the pinned tabs, as in Arc")
        #expect(PhonePins.plan([request], in: s.doc, handled: [], now: now) == plan, "the same requests make the same tab on every Mac")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func aPinGoesIntoItsFolderOrElseTheSpace() {
        let s = Sidebar()
        func parent(_ request: PhonePins.Request) -> UUID? {
            guard case .add(let item)? = PhonePins.plan([request], in: s.doc, handled: [], now: now).steps.first else { return nil }
            return item.parentID
        }
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: s.docs.id)) == s.docs.id)
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: s.specs.id)) == s.specs.id, "a folder inside a folder")
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: UUID())) == s.work.pinnedContainerID, "a folder deleted on the Mac")
        #expect(parent(pin("https://a.example/", in: s.play.id, folder: s.docs.id)) == s.play.pinnedContainerID, "another Space's folder")
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: s.live.id)) == s.work.pinnedContainerID, "a live folder fills itself")
        #expect(parent(pin("https://a.example/", in: s.work.id, folder: s.story.id)) == s.work.pinnedContainerID, "a tab is no folder")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func aRequestIsHandledOnceAndSomeWithNothingToDo() {
        var s = Sidebar()
        let done = pin("https://a.example/", in: s.work.id)
        #expect(PhonePins.plan([done], in: s.doc, handled: [done.id], now: now) == PhonePins.Plan(), "handled here or listed by a manifest")
        let old = pin("https://a.example/", in: s.work.id, ago: PhonePins.lifetime + 1)
        #expect(PhonePins.plan([old], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [old.id]), "too old: dropped")
        let gone = pin("https://a.example/", in: UUID())
        #expect(PhonePins.plan([gone], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [gone.id]), "its Space was deleted")
        let twice = pin("https://mail.example/", in: s.work.id)
        #expect(PhonePins.plan([twice], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [twice.id]), "pinned there already")
        for address in ["file:///etc/passwd", "javascript:alert(1)", "cra://settings", "data:text/html,hi", "https://"] {
            let odd = pin(address, in: s.work.id)
            #expect(PhonePins.plan([odd], in: s.doc, handled: [], now: now).steps.isEmpty, "only web pages: \(address)")
        }
        // Another Mac carried it out, and its bundle is applied here: the tab is there.
        let other = pin("https://b.example/", in: s.work.id)
        var item = SidebarItem.tab("https://b.example/", parent: s.work.pinnedContainerID)
        item.id = other.id
        s.doc.items.append(item)
        #expect(PhonePins.plan([other], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [other.id]))
        // A blank window's space is this Mac's alone.
        s.doc.spaces[1].standaloneWindowID = UUID()
        let blank = pin("https://c.example/", in: s.play.id)
        #expect(PhonePins.plan([blank], in: s.doc, handled: [], now: now).steps.isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func anUnpinArchivesOnlyAPinnedTab() {
        let s = Sidebar()
        let unpin = PhonePins.Request.unpin(tabID: s.mail.id, at: now)
        #expect(PhonePins.plan([unpin], in: s.doc, handled: [], now: now) == PhonePins.Plan(steps: [.unpin(s.mail.id)], handled: [unpin.id]))
        let today = PhonePins.Request.unpin(tabID: s.story.id, at: now)
        #expect(PhonePins.plan([today], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [today.id]), "a Today tab isn't pinned")
        let folder = PhonePins.Request.unpin(tabID: s.docs.id, at: now)
        #expect(PhonePins.plan([folder], in: s.doc, handled: [], now: now).steps.isEmpty, "never a folder")
        // Pinned, unpinned, pinned again: in the order the phone made them.
        let first = pin("https://a.example/", in: s.work.id, ago: 30)
        let away = PhonePins.Request.unpin(tabID: first.id, at: now.addingTimeInterval(-20))
        let again = pin("https://a.example/", in: s.work.id, ago: 10)
        let plan = PhonePins.plan([again, away, first], in: s.doc, handled: [], now: now)
        #expect(plan.steps.count == 3 && plan.steps[1] == .unpin(first.id))
        if case .add(let item) = plan.steps[2] { #expect(item.id == again.id) } else { Issue.record("pinned again") }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func aMacsHandledListKeepsWhatItAndManifestsHandled() {
        let a = UUID(), b = UUID(), c = UUID()
        let list = PhonePins.handledList([a: now.addingTimeInterval(-PhonePins.remembered - 1), b: now.addingTimeInterval(-day)],
                                         adding: [c, b], listed: [b: now.addingTimeInterval(-2 * day)], now: now)
        #expect(list == [b: now.addingTimeInterval(-2 * day), c: now], "the oldest date stays; past `remembered` it goes")
        #expect(PhonePins.remembered > PhonePins.lifetime, "a request a Mac forgot can't be carried out again")
    }

    // MARK: The phone

    @Test func aPinPickedBeforeItsCheckmarkAppearsKeepsOneRequest() {
        let s = Sidebar(), url = "https://example.org/"
        let first = pin(url, in: s.work.id)
        var pins = PhonePins(requests: [first])
        func pick(_ space: UUID, _ folder: UUID? = nil, existing: UUID? = nil) -> Bool {
            pins.toggle(url: url, title: "Page", spaceID: space, folderID: folder, existing: existing, now: now, in: s.doc, handled: [])
        }
        let checked = pick(s.work.id)
        #expect(checked && pins.requests == [first])
        _ = pick(s.work.id, UUID())
        #expect(pins.requests == [first])
        _ = pick(s.work.id, s.docs.id)
        _ = pick(s.work.id, s.docs.id)
        _ = pick(s.play.id)
        #expect(pins.requests.count == 3)
        let unchecked = pick(s.work.id, existing: first.id)
        #expect(!unchecked)
        #expect(!pins.requests.contains { $0.action == .pin && $0.spaceID == s.work.id && $0.folderID == nil })
        #expect(pins.requests.last?.action == .unpin && pins.requests.last?.tabID == first.id)
        _ = pick(s.work.id)
        #expect(pins.requests.last?.action == .pin && pins.requests.last?.id != first.id)

        let expired = pin(url, in: s.work.id, ago: PhonePins.lifetime + 1)
        pins = PhonePins(requests: [expired])
        _ = pick(s.work.id)
        #expect(pins.requests.last?.id != expired.id && pins.requests.last?.createdAt == now)

        pins = PhonePins(requests: [first])
        pins.toggle(url: url, title: "Page", spaceID: s.work.id, folderID: nil, existing: nil, now: now, in: s.doc, handled: [first.id])
        #expect(pins.requests.last?.id != first.id && pins.requests.last?.createdAt == now)
    }

    @Test func pickingAPageAgainAfterUnpinningTheMacsCopyAddsItBack() throws {
        let s = Sidebar(), url = "https://mail.example/"
        let first = pin(url, in: s.work.id, ago: 60)
        var pins = PhonePins(requests: [first])
        pins.toggle(url: url, title: "Mail", spaceID: s.work.id, folderID: nil, existing: s.mail.id, now: now)
        let later = now.addingTimeInterval(1)
        let shown = pins.applied(to: s.doc, handled: [], now: later)
        #expect(!shown.items.contains { $0.id == s.mail.id || $0.id == first.id })
        pins.toggle(url: url, title: "Mail", spaceID: s.work.id, folderID: nil, existing: nil, now: later, in: s.doc, handled: [])
        #expect(pins.requests.map(\.action) == [.pin, .unpin, .pin])
        let last = try #require(pins.requests.last)
        let projected = pins.applied(to: s.doc, handled: [], now: later)
        let menu = try #require(MobilePinMenu.menu(for: url, in: projected))
        #expect(menu.spaces.first?.pinnedTab == last.id)
        let added = try #require(projected.items.first { $0.id == last.id })
        let plan = PhonePins.plan(pins.requests, in: s.doc, handled: [], now: later)
        #expect(plan.steps == [.unpin(s.mail.id), .add(added)])
        #expect(plan.handled == pins.requests.map(\.id))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func thePhoneShowsItsPinsWhileTheyWait() {
        let s = Sidebar()
        var pins = PhonePins()
        let a = pins.toggle(url: "https://a.example/", title: "A", spaceID: s.play.id, folderID: nil, existing: nil, now: now)
        let b = pins.toggle(url: "https://b.example/", title: "B", spaceID: s.work.id, folderID: s.docs.id, existing: nil, now: now)
        let mail = pins.toggle(url: "https://mail.example/", title: "Mail", spaceID: s.work.id, folderID: nil, existing: s.mail.id, now: now)
        #expect(a && b && !mail)
        let shown = pins.applied(to: s.doc, handled: [], now: now)
        #expect(shown.items.first { $0.id == s.play.pinnedContainerID }!.children == [pins.requests[0].id])
        #expect(shown.items.first { $0.id == s.docs.id }!.children == [s.specs.id, pins.requests[1].id])
        #expect(!shown.items.contains { $0.id == s.mail.id }, "the unpinned tab is gone at once")
        // A Mac carried out the pin to Play and lists the rest as handled.
        var mac = s.doc
        if case .add(let item)? = PhonePins.plan([pins.requests[0]], in: mac, handled: [], now: now).steps.first {
            PhonePins.apply(.add(item), to: &mac)
        }
        #expect(pins.pending(document: mac, handled: [], now: now).map(\.id) == pins.requests.dropFirst().map(\.id), "a pin done is dropped")
        #expect(pins.pending(document: mac, handled: Set(pins.requests.map(\.id)), now: now).isEmpty, "a manifest lists them")
        #expect(pins.pending(document: nil, handled: [], now: now.addingTimeInterval(PhonePins.lifetime + 1)).isEmpty, "too old")
        // An unpin waits for a Mac even when the phone's copy doesn't hold the tab: a Mac may have pinned it since.
        let unpin = pins.requests[2]
        #expect(pins.pending(document: SidebarDocument.fresh(), handled: [], now: now).contains(unpin))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func unpinningAWaitingPinTakesItBackAndAsksAMacToo() {
        let s = Sidebar()
        var pins = PhonePins()
        pins.toggle(url: "https://a.example/", title: "A", spaceID: s.work.id, folderID: nil, existing: nil, now: now)
        let id = pins.requests[0].id
        pins.toggle(url: "https://a.example/", title: "A", spaceID: s.work.id, folderID: nil, existing: id, now: now)
        #expect(pins.requests.count == 1 && pins.requests[0].action == .unpin && pins.requests[0].tabID == id,
                "no Mac pins it now, and one that did unpins it")
        pins.toggle(url: "https://a.example/", title: "A", spaceID: s.work.id, folderID: nil, existing: id, now: now)
        #expect(pins.requests.count == 1, "asked once")
        #expect(pins.applied(to: s.doc, handled: [], now: now) == s.doc)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func thePinMenuListsSpacesAndFoldersWithWhereThePageIs() throws {
        var s = Sidebar()
        let menu = try #require(MobilePinMenu.menu(for: "https://mail.example/", in: s.doc))
        #expect(menu.spaces.map(\.title) == [s.work.title, "Play"])
        #expect(menu.spaces.map(\.pinnedTab) == [s.mail.id, nil])
        #expect(menu.isPinned)
        #expect(menu.folders.map(\.space.title) == [s.work.title], "Play has no folders")
        #expect(menu.folders[0].folders.map(\.title) == ["Docs", "Docs › Specs"], "the live folder is left out")
        #expect(MobilePinMenu.menu(for: "https://other.example/", in: s.doc)?.isPinned == false)
        #expect(MobilePinMenu.menu(for: "data:text/html,hi", in: s.doc) == nil, "only web pages")
        s.doc.spaces[1].standaloneWindowID = UUID()
        #expect(MobilePinMenu.menu(for: "https://mail.example/", in: s.doc)?.spaces.count == 1, "never a blank window's space")
        // In a folder: checked there, not in the Space.
        var pins = PhonePins()
        pins.toggle(url: "https://d.example/", title: "D", spaceID: s.work.id, folderID: s.specs.id, existing: nil, now: now)
        let shown = try #require(MobilePinMenu.menu(for: "https://d.example/", in: pins.applied(to: s.doc, handled: [], now: now)))
        #expect(shown.spaces[0].pinnedTab == nil && shown.folders[0].folders[1].pinnedTab == pins.requests[0].id)
    }

    // MARK: Tabs left on the phone, in the Mac's Today (u/VonkOne, Reddit 14 Dec 2026)

    func today(_ url: String, tab: UUID, in space: UUID, ago: TimeInterval = 60) -> PhonePins.Request {
        .today(tabID: tab, url: url, title: "Left", spaceID: space, at: now.addingTimeInterval(-ago))
    }

    /// A tab left on the phone lands at the top of the Space's Today as the phone's tab (two Macs make the one tab),
    /// dated when it was left so Archive Today Tabs counts from then; done once, and not in a Space that is gone.
    @Test func aLeftTabLandsAtTheTopOfTheSpacesToday() throws {
        let s = Sidebar()
        let tab = UUID()
        let request = today("https://phone.example/read", tab: tab, in: s.work.id, ago: 120)
        let plan = PhonePins.plan([request], in: s.doc, handled: [], now: now)
        #expect(plan.handled == [request.id])
        guard case .today(let item)? = plan.steps.first else { Issue.record("no step"); return }
        #expect(item.id == tab && item.parentID == s.work.todayContainerID)
        #expect(item.tab?.url == "https://phone.example/read" && item.tab?.savedTitle == "Left")
        #expect(item.tab?.timeLastActiveAt == now.addingTimeInterval(-120) && item.createdAt == now.addingTimeInterval(-120))
        var doc = s.doc
        PhonePins.apply(plan.steps[0], to: &doc)
        #expect(doc.items.first { $0.id == s.work.todayContainerID }!.children == [tab, s.story.id], "on top of Today")
        #expect(PhonePins.plan([request], in: doc, handled: [], now: now).steps.isEmpty, "another Mac made it already")
        var gone = s.doc
        gone.spaces.removeAll { $0.id == s.work.id }
        #expect(PhonePins.plan([request], in: gone, handled: [], now: now).steps.isEmpty)
        #expect(PhonePins.plan([today("about:blank", tab: UUID(), in: s.work.id)], in: s.doc, handled: [], now: now).steps.isEmpty)
    }

    /// A page the Space has already, pinned or in Today (a Mac tab the phone opened), isn't added again.
    @Test func aPageTheSpaceHasIsNotAddedAgain() {
        let s = Sidebar()
        for url in ["https://mail.example/", "https://news.example/story"] {
            #expect(PhonePins.plan([today(url, tab: UUID(), in: s.work.id)], in: s.doc, handled: [], now: now).steps.isEmpty, "\(url)")
        }
        #expect(PhonePins.plan([today("https://mail.example/", tab: UUID(), in: s.play.id)], in: s.doc, handled: [], now: now).steps.count == 1,
                "another Space doesn't have it")
    }

    /// Left again on another page, the Mac's Today tab follows, while it is still in a Today and still on the page the
    /// phone sent before: a page browsed to on the Mac, or a tab pinned there since, is left alone.
    @Test func anUpdateFollowsOnlyAnUntouchedTodayTab() throws {
        let s = Sidebar()
        let tab = UUID()
        let first = today("https://phone.example/a", tab: tab, in: s.work.id, ago: 120)
        let update = PhonePins.Request.update(tabID: tab, url: "https://phone.example/b", title: "B", fromURL: "https://phone.example/a",
                                              at: now.addingTimeInterval(-60))
        let plan = PhonePins.plan([update, first], in: s.doc, handled: [], now: now)
        #expect(plan.handled == [first.id, update.id], "oldest first")
        #expect(plan.steps.count == 2)
        #expect(plan.steps.last == .update(tab, url: "https://phone.example/b", title: "B"))
        var doc = s.doc
        for step in plan.steps { PhonePins.apply(step, to: &doc) }
        #expect(doc.items.first { $0.id == tab }?.tab?.url == "https://phone.example/b")
        #expect(doc.items.first { $0.id == tab }?.tab?.savedTitle == "B")

        var browsed = s.doc
        PhonePins.apply(plan.steps[0], to: &browsed)
        let index = browsed.items.firstIndex { $0.id == tab }!
        browsed.items[index].data = .tab(TabData(url: "https://mac.example/elsewhere"))
        #expect(PhonePins.plan([update], in: browsed, handled: [], now: now).steps.isEmpty, "browsed on the Mac")

        var pinned = s.doc
        PhonePins.apply(plan.steps[0], to: &pinned)
        pinned.items[pinned.items.firstIndex { $0.id == s.work.todayContainerID }!].children.removeAll { $0 == tab }
        pinned.items[pinned.items.firstIndex { $0.id == s.work.pinnedContainerID }!].children.append(tab)
        pinned.items[pinned.items.firstIndex { $0.id == tab }!].parentID = s.work.pinnedContainerID
        #expect(PhonePins.plan([update], in: pinned, handled: [], now: now).steps.isEmpty, "pinned on the Mac since")
        #expect(PhonePins.plan([update], in: s.doc, handled: [], now: now).steps.isEmpty, "closed on the Mac: not made again")
    }

    /// On the phone a Today request waits until its tab is in the Mac's sidebar, an update until the tab shows its page;
    /// meanwhile the phone's Spaces sheet shows them done.
    @Test func thePhoneWaitsForTodayTabsAndShowsThem() {
        let s = Sidebar()
        let tab = UUID()
        var pins = PhonePins()
        pins.requests = [today("https://phone.example/a", tab: tab, in: s.work.id, ago: 120)]
        #expect(pins.pending(document: s.doc, handled: [], now: now).count == 1)
        let shown = pins.applied(to: s.doc, handled: [], now: now)
        #expect(shown.items.first { $0.id == s.work.todayContainerID }!.children.first == tab)
        #expect(pins.pending(document: shown, handled: [], now: now).isEmpty, "done once the tab is there")
        pins.requests.append(.update(tabID: tab, url: "https://phone.example/b", title: "B", fromURL: "https://phone.example/a", at: now))
        #expect(pins.pending(document: shown, handled: [], now: now).map(\.action) == [.update])
        let after = pins.applied(to: s.doc, handled: [], now: now)
        #expect(after.items.first { $0.id == tab }?.tab?.url == "https://phone.example/b")
        #expect(pins.pending(document: after, handled: [], now: now).isEmpty)
    }

    /// The file with Today requests: they read and save as the phone wrote them, and a kind this Cra doesn't know is
    /// left out (as a Cra before Today tabs leaves these out, keeping the file's pins).
    @Test func todayRequestsReadAndSave() throws {
        let (loaded, recorded) = try ModelFixtureTests.load("phone-pins-today.json", as: PhonePins.self)
        #expect(loaded == recorded)
        #expect(loaded.requests.map(\.action) == [.today, .update])
        #expect(loaded.requests[1].fromURL == "https://en.wikipedia.org/wiki/Crab")
        let saved = try ModelFixtureTests.encoder.encode(loaded)
        #expect(String(decoding: saved, as: UTF8.self)
            == String(decoding: try ModelFixtureTests.data("recorded", "phone-pins-today.json"), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: A long press on a tab in the phone's Spaces (#2866)

    @Test(.bug("https://github.com/crabrowser/cra/issues/2866"))
    func removingATabOnThePhoneUnpinsItOrArchivesATodayTab() {
        let s = Sidebar()
        var pins = PhonePins()
        pins.remove(tabID: s.mail.id, in: s.doc, now: now)
        pins.remove(tabID: s.story.id, in: s.doc, now: now)
        #expect(pins.requests.map(\.action) == [.unpin, .archive])
        #expect(pins.requests[1].fromURL == "https://news.example/story")
        let plan = PhonePins.plan(pins.requests, in: s.doc, handled: [], now: now)
        #expect(plan.steps == [.unpin(s.mail.id), .archive(s.story.id)])
        let shown = pins.applied(to: s.doc, handled: [], now: now)
        #expect(!shown.items.contains { $0.id == s.mail.id || $0.id == s.story.id }, "gone from the phone at once")
        #expect(shown.items.first { $0.id == s.work.todayContainerID }!.children.isEmpty)
        // It waits for a Mac to say so: the phone's copy of the sidebar can be an old one.
        #expect(pins.pending(document: shown, handled: [], now: now).count == 2)
        #expect(pins.pending(document: s.doc, handled: Set(pins.requests.map(\.id)), now: now).isEmpty)
        // Asked twice, and for what isn't a tab: nothing more.
        let before = pins
        pins.remove(tabID: s.mail.id, in: s.doc, now: now)
        pins.remove(tabID: s.story.id, in: s.doc, now: now)
        pins.remove(tabID: s.docs.id, in: s.doc, now: now)
        pins.remove(tabID: UUID(), in: s.doc, now: now)
        #expect(pins == before)
    }

    /// The Mac went on to another page in that Today tab, or pinned it, before the phone's request came: it stays.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2866"))
    func aTodayTabUsedOnTheMacSinceIsKept() {
        var s = Sidebar()
        let request = PhonePins.Request.archive(tabID: s.story.id, fromURL: "https://news.example/story", at: now)
        var moved = s.doc
        let i = moved.items.firstIndex { $0.id == s.story.id }!
        moved.items[i].data = .tab(TabData(url: "https://news.example/next", title: "Next"))
        #expect(PhonePins.plan([request], in: moved, handled: [], now: now) == PhonePins.Plan(handled: [request.id]))
        s.set(children: [], of: s.work.todayContainerID)
        s.set(children: [s.story.id], of: s.work.pinnedContainerID)
        s.doc.items[s.doc.items.firstIndex { $0.id == s.story.id }!].parentID = s.work.pinnedContainerID
        #expect(PhonePins.plan([request], in: s.doc, handled: [], now: now) == PhonePins.Plan(handled: [request.id]))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2866"))
    func aNameGivenOnThePhoneIsTheTabsOnTheMac() {
        let s = Sidebar()
        var pins = PhonePins()
        pins.rename(tabID: s.mail.id, to: "  Post  ", in: s.doc, now: now)
        pins.rename(tabID: s.story.id, to: "Read", in: s.doc, now: now)
        #expect(PhonePins.plan(pins.requests, in: s.doc, handled: [], now: now).steps == [.rename(s.mail.id, "Post"), .rename(s.story.id, "Read")])
        let shown = pins.applied(to: s.doc, handled: [], now: now)
        #expect(shown.items.first { $0.id == s.mail.id }?.title == "Post")
        #expect(pins.pending(document: shown, handled: [], now: now).isEmpty, "done once the Mac's sidebar has the name")
        // Named again while the first waits: the last name only. Emptied: the page's own title comes back.
        pins.rename(tabID: s.mail.id, to: "Letters", in: shown, now: now)
        #expect(pins.requests.filter { $0.tabID == s.mail.id }.map(\.title) == ["Letters"])
        pins.rename(tabID: s.mail.id, to: " ", in: shown, now: now)
        let named = PhonePins(requests: pins.requests).applied(to: shown, handled: [], now: now)
        #expect(named.items.first { $0.id == s.mail.id }!.title == nil)
        // A folder, a tab that is gone, and a name past the limit.
        let folder = PhonePins.Request.rename(tabID: s.docs.id, title: "X", at: now)
        let gone = PhonePins.Request.rename(tabID: UUID(), title: "X", at: now)
        #expect(PhonePins.plan([folder, gone], in: s.doc, handled: [], now: now).steps.isEmpty)
        let long = PhonePins.Request.rename(tabID: s.mail.id, title: String(repeating: "a", count: 5000), at: now)
        #expect(PhonePins.plan([long], in: s.doc, handled: [], now: now).steps
            == [.rename(s.mail.id, String(repeating: "a", count: PhonePins.maximumTitleLength))])
    }

    /// A pin made on the phone and not yet on a Mac can be named and removed as well.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2866"))
    func aWaitingPinIsNamedAndRemovedToo() {
        let s = Sidebar()
        var pins = PhonePins()
        pins.toggle(url: "https://phone.example/a", title: "A", spaceID: s.work.id, folderID: nil, existing: nil, now: now)
        let id = pins.requests[0].id
        var shown = pins.applied(to: s.doc, handled: [], now: now)
        pins.rename(tabID: id, to: "Mine", in: shown, now: now)
        shown = pins.applied(to: s.doc, handled: [], now: now)
        #expect(shown.items.first { $0.id == id }?.title == "Mine")
        pins.remove(tabID: id, in: shown, now: now)
        #expect(!pins.applied(to: s.doc, handled: [], now: now).items.contains { $0.id == id })
        #expect(!pins.requests.contains { $0.action == .pin }, "the pin is taken back")
    }

    /// The rows that get the menu: tabs, in folders too, not a live folder's, which fills itself.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2866"))
    func theMenuIsOnTabsOnly() {
        var s = Sidebar()
        let inDocs = SidebarItem.tab("https://a.example/", title: "In Docs", parent: s.docs.id)
        let inLive = SidebarItem.tab("https://b.example/", title: "A PR", parent: s.live.id)
        s.doc.items += [inDocs, inLive]
        s.set(children: [s.specs.id, inDocs.id], of: s.docs.id)
        s.set(children: [inLive.id], of: s.live.id)
        let rows = MobileSpaces.spaces(in: s.doc, openFolders: [s.docs.id, s.live.id], newTab: true)[0].rows
        #expect(Set(rows.filter(\.isEditable).map(\.title)) == ["Mail", "In Docs", "Story"])
        #expect(rows.contains { $0.title == "A PR" })
    }

    /// The menu or the rename box can be open as the tab's Space locks, or the Mac takes the tab away.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2866"))
    func aTabInALockedSpaceIsNotEdited() {
        var s = Sidebar()
        let space = s.doc.spaces[0].id
        #expect(MobileSpaces.canEdit(s.mail.id, in: MobileSpaces.spaces(in: s.doc)))
        #expect(!MobileSpaces.canEdit(s.mail.id, in: MobileSpaces.spaces(in: s.doc, locked: [space])))
        #expect(!MobileSpaces.canEdit(s.docs.id, in: MobileSpaces.spaces(in: s.doc)), "a folder")
        let mail = s.mail.id
        s.doc.items.removeAll { $0.id == mail }
        #expect(!MobileSpaces.canEdit(s.mail.id, in: MobileSpaces.spaces(in: s.doc)), "gone on the Mac")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2866"))
    func removeAndNameRequestsReadAndSave() throws {
        let (loaded, recorded) = try ModelFixtureTests.load("phone-pins-changes.json", as: PhonePins.self)
        #expect(loaded == recorded)
        #expect(loaded.requests.map(\.action) == [.archive, .rename])
        let saved = try ModelFixtureTests.encoder.encode(loaded)
        #expect(String(decoding: saved, as: UTF8.self)
            == String(decoding: try ModelFixtureTests.data("recorded", "phone-pins-changes.json"), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: The file

    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func onlyAPhonesOwnNamesAreRead() {
        #expect(PhonePins.fileName(device: "0A1B-2C") == "phone-pins-0A1B-2C.json")
        #expect(PhonePins.isFileName("phone-pins-0A1B-2C.json"))
        for name in ["phone-pins-.json", "phone-pins-../x.json", "phone-pins-a/b.json", "phone-pins-a.json.tmp", "sidebar.json",
                     "phone-pins-\(String(repeating: "a", count: 65)).json", "phone-pins-ä.json"] {
            #expect(!PhonePins.isFileName(name), "\(name)")
        }
        #expect(PhonePins.fileName(placeholder: ".phone-pins-AB.json.icloud") == "phone-pins-AB.json")
        #expect(PhonePins.fileName(placeholder: ".sidebar.json.icloud") == nil)
    }

    /// The file as a phone writes it: a newer phone's request this Cra can't read is left out, never the whole file,
    /// and a manifest from an older Cra, without the handled list, still reads.
    @Test(.bug("https://github.com/crabrowser/cra/issues/829"))
    func theFileAndTheManifestRead() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let (loaded, recorded) = try ModelFixtureTests.load("phone-pins.json", as: PhonePins.self)
        #expect(loaded == recorded)
        #expect(loaded.requests.map(\.action) == [.pin, .unpin])
        #expect(try ModelFixtureTests.roundTrips(loaded))
        let saved = try ModelFixtureTests.encoder.encode(loaded)
        #expect(String(decoding: saved, as: UTF8.self) == String(decoding: try ModelFixtureTests.data("recorded", "phone-pins.json"), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines))

        let id = UUID()
        let manifest = SyncManifest(device: "Studio", deviceID: "studio", writtenAt: now, files: [:], phonePins: [id: now])
        let read = try decoder.decode(SyncManifest.self, from: ModelFixtureTests.encoder.encode(manifest))
        #expect(read == manifest && read.phonePinsHandled == [id: now])
        let older = #"{"version":1,"device":"Mini","deviceID":"mini","writtenAt":"2026-11-01T10:00:00Z","files":{}}"#
        #expect(try decoder.decode(SyncManifest.self, from: Data(older.utf8)).phonePinsHandled.isEmpty)
    }
}
