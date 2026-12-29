import Foundation

/// The Mac's locked spaces on the phone (Discussion #929, not in Arc Search): which are locked now, when one locks again
/// and what stays hidden meanwhile. The lock comes with the Mac's sidebar (`Space.locked`); the phone can't add or remove
/// one. It hides a space from someone holding the phone and encrypts nothing.
public struct MobileSpaceLock: Equatable, Sendable {
    /// What is on screen, as far as the lock cares.
    public enum Place: Equatable, Sendable {
        /// A space in the Spaces sheet, or a tab that came from it.
        case space(UUID)
        /// The search, the tab switcher, or a tab that came from no space.
        case elsewhere
    }

    private var session = SpaceLockSession()
    /// The spaces with a lock, open or not, as the Mac's sidebar last said. Kept in `tabs.json`, so their tabs are locked
    /// from the first frame of a launch, before the sidebar has been read, or with iCloud signed out.
    public private(set) var withLock: Set<UUID>

    public init(withLock: Set<UUID> = []) { self.withLock = withLock }

    /// The ones that are locked now.
    public var locked: Set<UUID> { withLock.subtracting(session.open) }

    // MARK: When

    /// The Mac's sidebar was read. A lock added on the Mac holds at once; one removed there lets go.
    public mutating func read(_ document: SidebarDocument) {
        withLock = Set(document.spaces.filter(\.isLockable).map(\.id))
        for id in session.open.subtracting(withLock) { session.lock(id) }
    }

    /// Something else is on screen. Another space there locks the open ones at once; anywhere else they have
    /// `SpaceLockSession.awayLimit`.
    public mutating func go(to place: Place, at now: Date) {
        switch place {
        case .space(let id):
            for open in session.open where open != id { session.lock(open) }
            session.bringToFront(id, at: now)
        case .elsewhere:
            session.bringToFront(nil, at: now)
        }
    }

    /// Face ID, Touch ID or the passcode said it's them.
    public mutating func unlock(_ id: UUID, at now: Date) {
        guard withLock.contains(id) else { return }
        session.unlock(id, at: now)
    }

    /// Cra went to the background.
    public mutating func leaveApp() { session.lockAll() }

    /// Locks what has been away too long.
    public mutating func lockAway(at now: Date) { session.lockAway(at: now) }

    /// When the next one is due to lock, nil when none is away.
    public var nextLock: Date? { session.nextLock }

    // MARK: What

    /// Whether the tab came from a space that is locked now, or was opened from a tab that did.
    public func hides(_ tab: MobileTab) -> Bool { tab.space.map(locked.contains) ?? false }

    /// The space a tab of a space with a lock belongs to, open or not: the only one Send Tabs to Your Mac may send it to.
    public func ownSpace(of tab: MobileTab) -> UUID? { tab.space.flatMap { withLock.contains($0) ? $0 : nil } }

    /// The space a tab from `space` counts as from once it loads a page picked from `picked`'s tabs, as when its address is
    /// edited: `picked` with a lock, so the page locks with it. Any other pick leaves the tab where it was.
    public func space(of space: UUID?, loadingFrom picked: UUID?) -> UUID? { picked.flatMap { withLock.contains($0) ? $0 : nil } ?? space }

    /// The tabs that may be listed outside the tab switcher.
    public func visible(_ tabs: [MobileTab]) -> [MobileTab] { tabs.filter { !hides($0) } }

    /// The Mac's sidebar without what is in its locked spaces, whose names and icons stay: for the search, the rows under
    /// its empty field and the Pin menu. It goes by the document's own locks, so a newer one than `read` saw is safe too.
    public func visible(_ document: SidebarDocument) -> SidebarDocument {
        let containers = Set(document.spaces.filter { $0.isLockable && !session.open.contains($0.id) }
            .flatMap { [$0.favoritesContainerID, $0.pinnedContainerID, $0.todayContainerID] })
        guard !containers.isEmpty else { return document }
        var shown = document
        for i in shown.items.indices where containers.contains(shown.items[i].id) { shown.items[i].children = [] }
        return shown
    }

    /// The space the Spaces sheet opens on for the tab on screen, so that opening the sheet doesn't lock it. Nil, the
    /// sheet's own choice, for a tab from a space without a lock.
    public func sheetOpens(on tab: MobileTab?) -> UUID? { tab.flatMap(ownSpace(of:)) }

    /// Whether the window is covered for the app switcher, as for a private tab (`MobilePrivacyCover`): `spaces` are the
    /// ones on screen, in the Spaces sheet or as the page's; `row` the tab switcher's tabs while it is up; `searching`, the
    /// search lists an open space's tabs.
    public func covers(spaces: [UUID], row: [MobileTab], searching: Bool) -> Bool {
        spaces.contains(where: withLock.contains) || row.contains { ownSpace(of: $0) != nil } || (searching && !session.open.isEmpty)
    }
}
