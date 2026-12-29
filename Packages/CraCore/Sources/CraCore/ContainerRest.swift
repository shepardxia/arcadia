import Foundation

/// When a tab container's extensions rest (#3000). A container is a Chromium profile with every shared extension in it,
/// and Chromium keeps a profile loaded until Cra quits, so three containers opened for a minute held over 1 GB of
/// extension processes for hours. With no page open for `delay`, a container's extensions stop; they start again before
/// its next page.
public struct ContainerRest: Equatable, Sendable {
    /// Long enough that a tab closed and opened again finds its extensions running.
    public static let delay: TimeInterval = 5 * 60

    /// Since when each container folder has had no page open.
    private var emptySince: [String: Date] = [:]

    public init() {}

    /// The container folders whose extensions rest now. `loaded`: the folders Chromium has loaded, with whether a page of
    /// theirs is open. A profile's folder is never one of them: its extensions run for the whole session, as in Chrome.
    /// A folder stays due while it is empty, so an extension that came back in it (an update) rests again.
    public mutating func due(loaded: [String: Bool], now: Date) -> [String] {
        var next: [String: Date] = [:]
        for (folder, hasPages) in loaded where !hasPages && ChromiumProfileFolder.isContainer(folder) {
            // A clock set back must not hold a folder awake.
            next[folder] = min(emptySince[folder] ?? now, now)
        }
        emptySince = next
        return next.filter { now.timeIntervalSince($0.value) >= Self.delay }.keys.sorted()
    }
}
