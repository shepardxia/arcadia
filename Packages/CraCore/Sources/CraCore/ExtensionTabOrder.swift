import Foundation

/// The order extensions see the tabs in (`chrome.tabs.query`, `tab.index`): the sidebar's, so an extension's next and
/// previous tab (Vimium C's J and K) go where Cra's own do (#2862). The engine holds every page of a profile in one hidden
/// window and put each at the end as it loaded, so a favorite opened last came after every Today tab.
///
/// The sidebar's order is space by space, each space's favorites, pinned tabs and Today from the top, a favorite that
/// spaces share once. Only tabs with a page count: the engine has no others.
///
/// This remembers what the engine was told, and says when it has to hear of the order again. A tab an extension opened in
/// the background keeps the index the extension gave it (#2678) until the person selects a tab or changes the sidebar, so
/// an extension that opens several by index isn't disturbed halfway.
public struct ExtensionTabOrder: Equatable, Sendable {
    private var sent: [UUID] = []
    private var known: Set<UUID> = []
    private var selected: [UUID?] = []
    private var held: Set<UUID> = []

    public init() {}

    /// The tabs of `live` in the sidebar's order. `containers`: each space's favorites, pinned tabs and Today, in the
    /// spaces' order. Looks only into the folders and splits that hold a live tab, as this runs on every change to the
    /// sidebar, which can hold thousands of tabs.
    public static func tabs(live: Set<UUID>, containers: [UUID], parent: (UUID) -> UUID?, children: (UUID) -> [UUID]) -> [UUID] {
        var around = Set<UUID>()
        for tab in live {
            var next = parent(tab)
            while let id = next, around.insert(id).inserted { next = parent(id) }
        }
        var seen = Set<UUID>()
        var order: [UUID] = []
        func walk(_ id: UUID) {
            guard around.contains(id), seen.insert(id).inserted else { return }
            for child in children(id) {
                if live.contains(child) {
                    if seen.insert(child).inserted { order.append(child) }
                } else {
                    walk(child)
                }
            }
        }
        containers.forEach(walk)
        return order
    }

    /// An extension opened `tab` in the background, at an index of its own choice.
    public mutating func openedInBackground(_ tab: UUID) { held.insert(tab) }

    /// Whether `tab` has a page the engine wasn't told the place of. Asked on every change to a page.
    public func isNew(_ tab: UUID) -> Bool { !known.contains(tab) && !held.contains(tab) }

    /// Whether the engine has to hear `order`, the live tabs as the sidebar has them now. `selected`: the tab each window
    /// shows; picking another one puts back what an extension moved.
    public mutating func look(_ order: [UUID], selected now: [UUID?]) -> Bool {
        let live = Set(order)
        held.formIntersection(live)
        let picked = now != selected
        selected = now
        // A closed page leaves the others in their order.
        sent.removeAll { !live.contains($0) }
        known.formIntersection(live)
        guard picked || order.filter({ !held.contains($0) }) != sent.filter({ !held.contains($0) }) else { return false }
        sent = order
        known = live
        held = []
        return order.count > 1
    }
}
