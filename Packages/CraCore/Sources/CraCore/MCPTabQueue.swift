import Foundation

/// Whose turn it is on a tab. A tab runs one agent action at a time; tools marked read-only are what clients send several
/// of at once (Claude Code reads the mark as "may run in parallel", #3065), so a read waits for its turn, in the order the
/// reads came. An action that changes something is refused as before: what it was decided on may have changed meanwhile.
/// Nothing waits for a page_batch, which can hold its tab for minutes.
public struct MCPTabQueue: Sendable {
    public enum Turn: Equatable, Sendable { case run, wait, refuse }

    /// How long a read waits: longer than a page_wait that names no time (10 s), and short enough that the read still
    /// has time of its own within its call's 20 s (MCPProtocol.responseTimeout).
    public static let limitMs = 12_000

    private var waiting: [UUID: [UUID]] = [:]

    public init() {}

    /// `held`: another action has the tab. `inBatch`: that action is a page_batch. `behindOthers`: reads wait already.
    public static func turn(for tool: String, held: Bool, inBatch: Bool, behindOthers: Bool) -> Turn {
        guard MCPProtocol.readTools.contains(tool) else { return held ? .refuse : .run }
        if held, inBatch { return .refuse }
        return held || behindOthers ? .wait : .run
    }

    public func hasWaiting(_ tab: UUID) -> Bool { waiting[tab] != nil }

    public mutating func add(_ call: UUID, to tab: UUID) { waiting[tab, default: []].append(call) }

    /// The read that has waited longest on `tab`, taken out of the line.
    public mutating func next(on tab: UUID) -> UUID? {
        guard let call = waiting[tab]?.first else { return nil }
        remove(call, from: tab)
        return call
    }

    /// False when the call's turn had come already.
    @discardableResult
    public mutating func remove(_ call: UUID, from tab: UUID) -> Bool {
        guard var line = waiting[tab], let at = line.firstIndex(of: call) else { return false }
        line.remove(at: at)
        waiting[tab] = line.isEmpty ? nil : line
        return true
    }
}
