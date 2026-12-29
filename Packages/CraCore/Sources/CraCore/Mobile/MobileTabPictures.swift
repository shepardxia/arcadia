import Foundation

/// Which tabs' pictures stay in memory. Each is a screen-sized image, about 12 MB decoded, so with every tab's kept the
/// app grows with the number of tabs. Only one that can be read back from its file may go: an incognito tab's is
/// never written, and one just taken isn't written yet.
public struct MobileTabPictures {
    /// Enough for the page on screen, the tab button's previews and the row's cards around them.
    public static let kept = 6

    /// The pictures on disk too, in the order they were last used.
    private var saved = MobileRecentList<UUID>(limit: MobileTabPictures.kept)

    public init() {}

    /// `id`'s picture is in memory and on disk, and was just used. Returns those to let go.
    public mutating func usedSaved(_ id: UUID) -> [UUID] { saved.touch(id) }

    /// `id`'s picture in memory was used: it goes last, if it may go at all.
    public mutating func used(_ id: UUID) {
        if saved.contains(id) { saved.touch(id) }
    }

    /// `id` has a new picture, not on disk yet, or none any more.
    public mutating func forget(_ id: UUID) { saved.remove(id) }

    /// iOS is short of memory: every picture that can be read back goes.
    public mutating func memoryWarning() -> [UUID] {
        defer { saved.removeAll() }
        return saved.keys
    }
}
