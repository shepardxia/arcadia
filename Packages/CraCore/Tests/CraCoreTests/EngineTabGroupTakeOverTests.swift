import CraCore
import Foundation
import Testing

/// An extension groups a tab of a sidebar group it made before, which no engine group holds since a relaunch or since Cra
/// closed its pages: the new engine group takes that sidebar group over (`EngineTabGroup.takeOver`).
struct EngineTabGroupTakeOverTests {
    /// Today with the group Agent, orange, made by the extension "claude" and holding a and b, then c loose.
    final class Sidebar {
        var items: [UUID: SidebarItem] = [:]
        var links: [String: EngineTabGroup.Link] = [:]
        let today: UUID, group: UUID, a: UUID, b: UUID, c: UUID

        init(maker: String? = "claude", title: String = "Agent", color: GroupColor? = .orange) {
            var today = SidebarItem.container(.today(spaceID: UUID()))
            var group = SidebarItem.folder(title, parent: today.id)
            group.groupColor = color
            group.groupMaker = maker
            let a = SidebarItem.tab("https://a.example", parent: group.id), b = SidebarItem.tab("https://b.example", parent: group.id)
            let c = SidebarItem.tab("https://c.example", parent: today.id)
            group.children = [a.id, b.id]
            today.children = [group.id, c.id]
            (self.today, self.group, self.a, self.b, self.c) = (today.id, group.id, a.id, b.id, c.id)
            for item in [today, group, a, b, c] { items[item.id] = item }
        }

        func move(_ id: UUID, to parent: UUID, at index: Int? = nil) {
            if let old = items[id]!.parentID { items[old]!.children.removeAll { $0 == id } }
            items[parent]!.children.insert(id, at: index ?? items[parent]!.children.count)
            items[id]!.parentID = parent
        }

        /// The engine tells of its group `id`, and Cra applies it to the sidebar as EngineTabGroups does.
        func hear(_ tabs: [UUID], _ title: String = "", _ color: Int = 0, id: String = "g", maker: String? = "claude") {
            let event = EngineTabGroup.Event(title: title, color: color, tabs: tabs, maker: maker)
            let item: (UUID) -> SidebarItem? = { self.items[$0] }
            if let link = links[id] ?? EngineTabGroup.takeOver(event, linked: Set(links.values.map(\.group)), cards: true, item: item,
                                                               takesGroups: { _ in true }) {
                let update = EngineTabGroup.update(event, link: link, cards: true, item: item, hasPage: { _ in true })
                if let name = update.rename { items[link.group]!.title = name }
                if let color = update.recolor { items[link.group]!.groupColor = color }
                let parent = items[link.group]!.parentID!, at = children(parent).firstIndex(of: link.group)!
                for (n, t) in update.moveOut.enumerated() { move(t, to: parent, at: at + 1 + n) }
                for t in update.moveIn { move(t, to: link.group) }
                if update.separate {
                    for t in children(link.group).reversed() { move(t, to: parent, at: at + 1) }
                    items[parent]!.children.remove(at: at)
                    items[link.group] = nil
                }
                links[id] = update.link
            } else if let made = EngineTabGroup.make(event, cards: true, item: item, takesGroups: { _ in true }, folderTitles: { _ in [] }) {
                var new = SidebarItem.folder(made.name, parent: made.parent)
                new.groupColor = made.color
                new.groupMaker = made.maker
                items[new.id] = new
                items[made.parent]!.children.insert(new.id, at: made.index)
                for t in made.tabs { move(t, to: new.id) }
                links[id] = EngineTabGroup.shared(made.link(group: new.id, event: event), event: event)
            }
        }

        /// What the next look sends the engine, which takes it.
        func send(_ id: String = "g") -> EngineTabGroup.Edit? {
            let (edit, after) = EngineTabGroup.look(links[id]!, linked: Set(links.values.map(\.group)), cards: true,
                                                    item: { self.items[$0] }, hasPage: { _ in true })
            links[id] = after
            return edit
        }

        func children(_ id: UUID) -> [UUID] { items[id]!.children }
    }

    /// Three relaunches, each with the extension grouping its tab again: Agent stays the only group, in its place.
    @Test func afterEachRelaunchTheExtensionsGroupIsStillTheSameOne() {
        let cra = Sidebar()
        for _ in 0..<3 {
            cra.links = [:]
            cra.hear([cra.a])
            cra.hear([cra.a], "Agent", 8)
            #expect(cra.children(cra.today) == [cra.group, cra.c])
            #expect(cra.children(cra.group) == [cra.a, cra.b])
            #expect(cra.links["g"]?.group == cra.group)
            #expect(cra.send() == nil)
        }
        // From here it is as any group of the extension's.
        cra.hear([cra.a], "Done", 4)
        #expect(cra.items[cra.group]?.title == "Done")
        #expect(cra.items[cra.group]?.groupColor == .green)
    }

    /// A group of the person's, one another extension made, one an engine group still holds, and an engine that doesn't
    /// name the extension: the new group goes inside, in the tab's place.
    @Test func anyOtherGroupStillGetsTheNewOneInside() {
        for (maker, event) in [(nil, "claude"), ("other", "claude"), (nil, nil), ("claude", nil)] as [(String?, String?)] {
            let cra = Sidebar(maker: maker)
            cra.hear([cra.a], "Agent", 8, maker: event)
            #expect(cra.children(cra.today) == [cra.group, cra.c])
            #expect(cra.children(cra.group).first == cra.links["g"]?.group)
            #expect(cra.links["g"]?.group != cra.group)
        }
        let cra = Sidebar()
        cra.hear([cra.a], "Agent", 8)
        cra.hear([cra.b], "Second", 1, id: "h")
        #expect(cra.links["g"]?.group == cra.group)
        #expect(cra.children(cra.group) == [cra.a, cra.links["h"]!.group])
    }

    /// The old name and color stay while the new group has no name, and the extension is not told of them. Its first name
    /// wins with its color, here the grey Chrome had picked for the group before it had one.
    @Test func theExtensionsNewNameAndColorWinOnceItNamesItsGroup() {
        let cra = Sidebar(title: "Old task", color: .purple)
        cra.hear([cra.a])
        #expect(cra.items[cra.group]?.title == "Old task")
        #expect(cra.items[cra.group]?.groupColor == .purple)
        #expect(cra.send() == nil)
        cra.hear([cra.a], "Claude")
        #expect(cra.items[cra.group]?.title == "Claude")
        #expect(cra.items[cra.group]?.groupColor == .neutral)
        #expect(cra.send() == nil)
        cra.hear([cra.a], "New task", 4)
        #expect(cra.items[cra.group]?.title == "New task")
        #expect(cra.items[cra.group]?.groupColor == .green)
        #expect(cra.send() == nil)
    }

    /// The same for a group that has its name when Cra first hears of it.
    @Test func aGroupThatComesNamedBringsItsNameAndColor() {
        let cra = Sidebar(title: "Old task", color: .purple)
        cra.hear([cra.a], "Claude")
        #expect(cra.items[cra.group]?.title == "Claude")
        #expect(cra.items[cra.group]?.groupColor == .neutral)
        #expect(cra.send() == nil)
    }

    /// A group with no color of its own, in a red group of the person's, sends nothing either.
    @Test func anOldGroupWithNoColorSendsNone() {
        let cra = Sidebar(color: nil)
        var trip = SidebarItem.folder("Trip", parent: cra.today)
        trip.groupColor = .red
        cra.items[trip.id] = trip
        cra.items[cra.today]!.children.append(trip.id)
        cra.move(cra.group, to: trip.id)
        cra.hear([cra.a])
        #expect(cra.items[cra.group]?.groupColor == nil)
        #expect(cra.send() == nil)
    }

    /// A change of the color shows also when the extension never names its group, and the old name stays.
    @Test func aColorChangeOfAGroupWithNoNameShows() {
        let cra = Sidebar()
        cra.hear([cra.a])
        cra.hear([cra.a, cra.c])
        #expect(cra.items[cra.group]?.groupColor == .orange)
        cra.hear([cra.a, cra.c], "", 4)
        #expect(cra.items[cra.group]?.title == "Agent")
        #expect(cra.items[cra.group]?.groupColor == .green)
        #expect(cra.send() == nil)
    }

    /// What the person changes after the takeover goes to the extension, and the engine telling it back changes nothing: a
    /// color of the person's own stays when the extension names its group and leaves the color.
    @Test func aChangeAfterTheTakeoverGoesToTheExtension() {
        let cra = Sidebar(), teal = GroupColor.custom(0x12A5A8)
        cra.hear([cra.a])
        cra.items[cra.group]!.groupColor = teal
        #expect(cra.send() == .init(color: 7))
        cra.hear([cra.a], "", 7)
        cra.hear([cra.a], "Claude", 7)
        #expect(cra.items[cra.group]?.title == "Claude")
        #expect(cra.items[cra.group]?.groupColor == teal)
        cra.items[cra.group]!.title = "Mine"
        #expect(cra.send() == .init(title: "Mine"))
        cra.hear([cra.a], "Mine", 7)
        #expect(cra.items[cra.group]?.title == "Mine")
        #expect(cra.send() == nil)
    }

    /// The extension ungroups its tab again: only that one goes out, right after Agent, which keeps b, and a folder of the
    /// person's as well. When the extension had grouped all it holds, Agent goes.
    @Test func ungroupingLeavesWhatTheExtensionDidNotGroupInTheGroup() throws {
        let cra = Sidebar()
        cra.hear([cra.a])
        cra.hear([])
        try #require(cra.children(cra.today) == [cra.group, cra.a, cra.c])
        #expect(cra.children(cra.group) == [cra.b])
        #expect(cra.links.isEmpty)
        let folder = SidebarItem.folder("Trip", parent: cra.group)
        cra.items[folder.id] = folder
        cra.items[cra.group]!.children.append(folder.id)
        cra.hear([cra.b])
        cra.hear([])
        try #require(cra.children(cra.today) == [cra.group, cra.b, cra.a, cra.c])
        #expect(cra.children(cra.group) == [folder.id])
        let all = Sidebar()
        all.hear([all.a, all.b])
        all.hear([])
        #expect(all.children(all.today) == [all.a, all.b, all.c])
    }

    /// The person makes a split of two tabs the extension grouped, and the extension ungroups all of them: Agent goes, as it
    /// holds nothing else. With a tab of the person's in the split, Agent stays with it.
    @Test(arguments: [true, false])
    func aSplitOfTheExtensionsTabsKeepsNoGroup(all: Bool) {
        let cra = Sidebar()
        cra.move(cra.c, to: cra.group)
        cra.hear(all ? [cra.a, cra.b, cra.c] : [cra.a, cra.b])
        let split = SidebarItem.split(parent: cra.group)
        cra.items[split.id] = split
        cra.items[cra.group]!.children.append(split.id)
        cra.move(cra.b, to: split.id)
        cra.move(cra.c, to: split.id)
        cra.hear([])
        #expect(cra.children(cra.today) == (all ? [cra.a, split.id] : [cra.group, cra.a]))
        #expect(cra.children(split.id) == [cra.b, cra.c])
    }

    /// A tab of the engine's group outside Agent joins at its end, also when it comes first. One already in Agent, or in a
    /// group of the person's inside it, stays in its place. b, which the extension did not group, stays in Agent and is not
    /// given to the extension.
    @Test func tabsOutsideJoinAndTheOthersStay() {
        let cra = Sidebar()
        var trip = SidebarItem.folder("Trip", parent: cra.group)
        let d = SidebarItem.tab("https://d.example", parent: trip.id)
        trip.children = [d.id]
        cra.items[trip.id] = trip
        cra.items[d.id] = d
        cra.items[cra.group]!.children.append(trip.id)
        cra.hear([cra.c, d.id, cra.a])
        #expect(cra.children(cra.today) == [cra.group])
        #expect(cra.children(cra.group) == [cra.a, cra.b, trip.id, cra.c])
        #expect(cra.children(trip.id) == [d.id])
        #expect(cra.send() == nil)
        // The person's own next move goes to the extension as before.
        cra.move(cra.c, to: cra.today)
        #expect(cra.send() == .init(remove: [cra.c]))
    }

    /// With cards off, and in a space that shows no groups from extensions, nothing is taken over.
    @Test func withCardsOffOrInASpaceWithoutGroupsNothingIsTakenOver() {
        let cra = Sidebar()
        let event = EngineTabGroup.Event(title: "Agent", color: 8, tabs: [cra.a], maker: "claude")
        for (cards, takesGroups) in [(false, true), (true, false)] {
            #expect(EngineTabGroup.takeOver(event, linked: [], cards: cards, item: { cra.items[$0] },
                                            takesGroups: { _ in takesGroups }) == nil)
        }
    }
}
