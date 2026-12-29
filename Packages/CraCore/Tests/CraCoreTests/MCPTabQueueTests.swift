import CraCore
import Foundation
import Testing

@Suite
struct MCPTabQueueTests {
    private func turn(_ tool: String, held: Bool, inBatch: Bool = false, behindOthers: Bool = false) -> MCPTabQueue.Turn {
        MCPTabQueue.turn(for: tool, held: held, inBatch: inBatch, behindOthers: behindOthers)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3065")) func aReadWaitsForTheActionThatHasTheTab() {
        for tool in MCPProtocol.readTools { #expect(turn(tool, held: true) == .wait, "\(tool)") }
        #expect(turn("page_read", held: false) == .run)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3065")) func anActionThatChangesSomethingIsRefused() {
        for tool in MCPProtocol.inputTools.union(["page_evaluate", "page_navigate", "tab_close"]) {
            #expect(turn(tool, held: true) == .refuse, "\(tool)")
            #expect(turn(tool, held: false, behindOthers: true) == .run, "\(tool)")
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3065")) func nothingWaitsForABatch() {
        #expect(turn("page_read", held: true, inBatch: true) == .refuse)
        #expect(turn("page_click", held: true, inBatch: true) == .refuse)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3065")) func aReadGoesBehindTheOnesThatWait() {
        #expect(turn("page_read", held: false, behindOthers: true) == .wait)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3065")) func readsGetTheirTurnInTheOrderTheyCame() {
        let tab = UUID(), other = UUID(), calls = (0..<3).map { _ in UUID() }, elsewhere = UUID()
        var queue = MCPTabQueue()
        for call in calls { queue.add(call, to: tab) }
        queue.add(elsewhere, to: other)
        let removed = queue.remove(calls[1], from: tab), removedAgain = queue.remove(calls[1], from: tab)
        #expect(removed)
        #expect(!removedAgain)
        let turns = (0..<3).map { _ in queue.next(on: tab) }
        #expect(turns == [calls[0], calls[2], nil])
        #expect(!queue.hasWaiting(tab))
        #expect(queue.hasWaiting(other))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/3065")) func aWaitingReadStillHasTimeToRun() {
        #expect(MCPTabQueue.limitMs > MCPProtocol.waitDefaultTimeoutMs)
        for tool in MCPProtocol.readTools where tool != "page_wait" {
            let call: [String: Any] = ["method": "tools/call", "params": ["name": tool, "arguments": [String: Any]()]]
            #expect(MCPProtocol.responseTimeout(parsed: call) * 1000 >= Double(MCPTabQueue.limitMs) + 5000, "\(tool)")
        }
        #expect(MCPProtocol.waitResponseTimeout * 1000 > Double(MCPTabQueue.limitMs + MCPProtocol.waitTimeoutLimitMs))
    }
}
