import CraCore
import Foundation
import Testing

/// Reported on r/CraBrowser, 22 Dec 2026: ⌘F went back to the first match after a look at another tab.
struct FindParkingTests {
    private final class Runtime {}
    private let runtime = Runtime(), tab = UUID()
    private var page: FindParking.Page { .init(tab: tab, runtime: ObjectIdentifier(runtime), navigation: 4) }

    private func search(_ query: String = "cobalt", purpose: AskOnPage.FindPurpose = .ordinary, count: Int = 3, active: Int = 2) -> AskOnPage.FindState {
        var state = AskOnPage.FindState()
        let request = state.begin(query, purpose: purpose)
        state.accept(request.id, quote: purpose == .quote, identifier: 7, count: count, activeMatch: active, finalUpdate: true)
        return state
    }

    @Test func backOnTheTabTheBarIsOnTheMatchItLeft() {
        var parking = FindParking()
        let state = search()
        let kept = parking.park(state, on: page)
        #expect(kept)
        #expect(parking.resumed(on: page, query: "cobalt") == state)
        #expect(parking.resumed(on: page, query: "cobalt")?.activeMatch == 2)
    }

    @Test func anotherPageAnotherTabOrOtherWordsSearchAfresh() {
        var parking = FindParking()
        _ = parking.park(search(), on: page)
        let slept = Runtime()
        #expect(parking.resumed(on: .init(tab: tab, runtime: ObjectIdentifier(runtime), navigation: 5), query: "cobalt") == nil)
        #expect(parking.resumed(on: .init(tab: tab, runtime: ObjectIdentifier(slept), navigation: 4), query: "cobalt") == nil)
        #expect(parking.resumed(on: .init(tab: UUID(), runtime: ObjectIdentifier(runtime), navigation: 4), query: "cobalt") == nil)
        #expect(parking.resumed(on: nil, query: "cobalt") == nil)
        #expect(parking.resumed(on: page, query: "other") == nil)
        parking.clear()
        #expect(parking.page == nil && parking.resumed(on: page, query: "cobalt") == nil)
    }

    @Test func aQuoteOrNoSearchIsNotKept() {
        var parking = FindParking()
        let quote = parking.park(search(purpose: .quote), on: page)
        let none = parking.park(.init(), on: page)
        #expect(!quote && !none && parking.page == nil)
    }

    @Test func aCountThatEndsWhileAwayIsThereOnTheWayBack() {
        var parking = FindParking()
        let state = search(count: 1, active: 1)
        _ = parking.park(state, on: page)
        parking.accept(state.request!.id, quote: false, identifier: 7, count: 12, activeMatch: 1, finalUpdate: true)
        parking.accept(UUID(), quote: false, identifier: 8, count: 99, activeMatch: 9, finalUpdate: true)
        #expect(parking.resumed(on: page, query: "cobalt")?.count == 12)
    }
}
