import Foundation
import Testing
@testable import CraCore

struct MobilePopupTabsTests {
    @Test func siblingsReturnToTheirNearestSurvivingOpener() {
        let source = UUID(), middle = UUID(), one = UUID(), two = UUID()
        var openers = MobilePopupOpeners()
        openers.opened(middle, from: source)
        openers.opened(one, from: middle)
        openers.opened(two, from: middle)
        #expect(openers[one] == middle)
        openers.closed(middle)
        #expect(openers[one] == source && openers[two] == source)
        #expect(openers[middle] == nil)
        openers.closed(source)
        #expect(openers[one] == nil && openers[two] == nil)
    }

    /// A private popup and the tab that opened it stay open when an unrelated tab is picked, as every incognito tab does
    /// until it is closed.
    @Test func privatePopupsAndTheirOpenersStayOpenWhenLeft() {
        let first = MobileTab(url: "https://private.example/", lastActive: .distantPast, isIncognito: true)
        let second = MobileTab(url: "https://private.example/popup", lastActive: .distantPast, isIncognito: true)
        let unrelated = MobileTab(url: "https://public.example/", lastActive: .distantPast)
        var document = MobileTabsDocument(tabs: [first, second, unrelated], selected: second.id)
        document.select(unrelated.id, now: .distantFuture)
        #expect(document.tabs.map(\.id) == [first.id, second.id, unrelated.id])
        #expect(document.archived.isEmpty)
    }
}
