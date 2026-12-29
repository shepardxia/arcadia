import CraCore
import Foundation
import Testing

/// Extensions see the tabs in the sidebar's order (#2862, ye): Vimium C's J and K jumped about, as the engine kept each
/// tab where it was put when it loaded.
@Suite struct ExtensionTabOrderTests {
    /// Two spaces that share their favorites; Today of the first has a folder with a split in it.
    struct Sidebar {
        var children: [UUID: [UUID]] = [:]
        var parent: [UUID: UUID] = [:]
        let favorites = UUID(), pinned = UUID(), today = UUID(), otherPinned = UUID(), otherToday = UUID()
        let favorite = UUID(), pin = UUID(), first = UUID(), folder = UUID(), split = UUID(), left = UUID(), right = UUID(), last = UUID()
        let other = UUID()

        init() {
            put([favorite], in: favorites)
            put([pin], in: pinned)
            put([first, folder, last], in: today)
            put([split], in: folder)
            put([left, right], in: split)
            put([other], in: otherToday)
        }
        mutating func put(_ ids: [UUID], in id: UUID) {
            children[id] = ids
            for child in ids { parent[child] = id }
        }
        func order(live: Set<UUID>, looked: ((UUID) -> Void)? = nil) -> [UUID] {
            ExtensionTabOrder.tabs(live: live, containers: [favorites, pinned, today, favorites, otherPinned, otherToday],
                                   parent: { parent[$0] }, children: { looked?($0); return children[$0] ?? [] })
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2862"))
    func followsTheSidebarSpaceBySpace() {
        let s = Sidebar()
        #expect(s.order(live: [s.other, s.last, s.right, s.left, s.first, s.pin, s.favorite])
            == [s.favorite, s.pin, s.first, s.left, s.right, s.last, s.other])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2862"))
    func leavesOutTabsWithoutAPageAndLooksOnlyWhereOneIs() {
        let s = Sidebar()
        var looked: [UUID] = []
        #expect(s.order(live: [s.other, s.first]) { looked.append($0) } == [s.first, s.other])
        #expect(looked == [s.today, s.otherToday])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2862"))
    func tellsTheEngineOnlyOfAnotherOrder() {
        let a = UUID(), b = UUID(), c = UUID()
        var order = ExtensionTabOrder()
        #expect(order.isNew(a))
        let look1 = order.look([a, b, c], selected: [a])
        #expect(look1)
        #expect(!order.isNew(a))
        let look2 = order.look([a, b, c], selected: [a])
        #expect(!look2)
        let look3 = order.look([b, a, c], selected: [a])
        #expect(look3)
        // One closed: the others are still in order.
        let look4 = order.look([b, c], selected: [a])
        #expect(!look4)
        #expect(order.isNew(a))
        // One that opened goes from the end to its place.
        let look5 = order.look([a, b, c], selected: [a])
        #expect(look5)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2862"))
    func aTabAnExtensionPlacedStaysUntilThePersonDoesSomething() {
        let a = UUID(), b = UUID(), placed = UUID()
        var order = ExtensionTabOrder()
        let look6 = order.look([a, b], selected: [a])
        #expect(look6)
        order.openedInBackground(placed)
        #expect(!order.isNew(placed))
        let look7 = order.look([placed, a, b], selected: [a])
        #expect(!look7)
        let look8 = order.look([placed, a, b], selected: [a])
        #expect(!look8)
        // Another tab picked, or the sidebar changed.
        var picked = order
        let look9 = picked.look([placed, a, b], selected: [b])
        #expect(look9)
        let look10 = order.look([placed, b, a], selected: [a])
        #expect(look10)
        let look11 = order.look([placed, b, a], selected: [a])
        #expect(!look11)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2862"))
    func pickingATabPutsBackWhatAnExtensionMoved() {
        let a = UUID(), b = UUID()
        var order = ExtensionTabOrder()
        let look12 = order.look([a, b], selected: [a])
        #expect(look12)
        let look13 = order.look([a, b], selected: [b])
        #expect(look13)
        // A single tab has no order.
        let look14 = order.look([a], selected: [a])
        #expect(!look14)
    }
}
