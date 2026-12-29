import Foundation

/// The find bar's search on a tab left for another one. The bar goes away with its tab and comes back with it, and the
/// page keeps its search meanwhile, as Chrome's does: back on the tab the bar shows the match it was on, and the page
/// stays where it was scrolled. Before, the search ended as the tab went and coming back searched afresh, which always
/// starts at the first match and scrolls the page to it.
public struct FindParking: Equatable, Sendable {
    /// The page a search ran on. A tab that slept has another runtime, and one that went to another page another
    /// navigation: neither has the search any more.
    public struct Page: Equatable, Sendable {
        public let tab: UUID
        public let runtime: ObjectIdentifier
        /// CraBrowser.navigationStarts.
        public let navigation: Int

        public init(tab: UUID, runtime: ObjectIdentifier, navigation: Int) {
            self.tab = tab
            self.runtime = runtime
            self.navigation = navigation
        }
    }

    public private(set) var page: Page?
    private var state = AskOnPage.FindState()

    public init() {}

    /// Keeps `state`, the bar's search on `page`. False with nothing to keep, an Ask on Page quote included: that search
    /// ends as the tab goes.
    public mutating func park(_ state: AskOnPage.FindState, on page: Page) -> Bool {
        guard state.request?.purpose == .ordinary else { return false }
        self.page = page
        self.state = state
        return true
    }

    /// An answer that came after the tab was left (a long page still counting): the bar comes back with it.
    public mutating func accept(_ generation: UUID, quote: Bool, identifier: Int, count: Int, activeMatch: Int, finalUpdate: Bool) {
        _ = state.accept(generation, quote: quote, identifier: identifier, count: count, activeMatch: activeMatch, finalUpdate: finalUpdate)
    }

    /// The search to go on with as the bar opens over `page` with `query`, or nil when it isn't the one parked. The caller
    /// then ends the parked one (`clear`) and searches afresh.
    public func resumed(on page: Page?, query: String) -> AskOnPage.FindState? {
        guard let page, page == self.page, state.request?.query == query else { return nil }
        return state
    }

    public mutating func clear() { self = Self() }
}
