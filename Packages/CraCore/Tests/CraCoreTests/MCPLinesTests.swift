import CraCore
import Foundation
import Testing

/// A message over the limit is answered and skipped; the connection, and the agent's tools with it, go on.
struct MCPLinesTests {
    private func text(_ pieces: [MCPLines.Piece]) -> [String] {
        pieces.map {
            switch $0 {
            case .line(let data): return String(decoding: data, as: UTF8.self)
            case .oversize: return "<oversize>"
            }
        }
    }

    @Test func linesSplitAcrossReads() {
        var lines = MCPLines(limit: 100)
        #expect(text(lines.feed(Data("{\"a\":1}\n{\"b\"".utf8))) == ["{\"a\":1}"])
        #expect(text(lines.feed(Data(":2}\n\n".utf8))) == ["{\"b\":2}", ""])
    }

    @Test func aSlicedReadCanFinishOneLineAndStartAnother() {
        var lines = MCPLines(limit: 4096)
        let block = Data(repeating: 97, count: 4096)
        #expect(lines.feed(block).isEmpty)
        let slice = Data("skip\n\n\nok\npart".utf8).dropFirst(5)
        #expect(lines.feed(slice) == [.line(block), .line(Data()), .line(Data("ok".utf8))])
        #expect(lines.feed(Data("ial\n".utf8)) == [.line(Data("partial".utf8))])
    }

    @Test func anOversizeLineKeepsBothEndsAtEverySplit() {
        let head = Data(repeating: 97, count: MCPLines.kept)
        let tail = Data((0..<MCPLines.kept).map { UInt8(65 + $0 % 26) })
        let wire = head + Data([99]) + tail + Data("\nok\n".utf8)
        for split in 0...wire.count {
            var lines = MCPLines(limit: head.count)
            var pieces = lines.feed(wire[..<split])
            pieces += lines.feed(wire[split...])
            #expect(pieces == [.oversize(head: head, tail: tail), .line(Data("ok".utf8))])
        }
    }

    @Test func anOversizeLineIsSkippedAndTheNextOneReads() {
        var lines = MCPLines(limit: 100)
        let big = #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"text":""# + String(repeating: "x", count: 300) + #""}}"#
        #expect(text(lines.feed(Data((big + "\n{\"ok\":1}\n").utf8))) == ["<oversize>", "{\"ok\":1}"])
        // Arriving in pieces, with no newline for longer than the limit: still skipped, never held whole.
        var slow = MCPLines(limit: 100)
        var pieces: [MCPLines.Piece] = []
        pieces += slow.feed(Data(#"{"jsonrpc":"2.0","method":"tools/call","params":{"text":""#.utf8))
        for _ in 0..<50 { pieces += slow.feed(Data(String(repeating: "y", count: 1000).utf8)) }
        pieces += slow.feed(Data(#""},"id":"abc"}"#.utf8))
        #expect(pieces.isEmpty)
        pieces += slow.feed(Data("\n{\"next\":true}\n".utf8))
        #expect(text(pieces) == ["<oversize>", "{\"next\":true}"])
        guard case .oversize(let head, let tail) = pieces[0] else { Issue.record("not skipped"); return }
        #expect(head.count <= MCPLines.kept && tail.count <= MCPLines.kept)
        let reply = String(decoding: MCPProtocol.oversizeReply(head: head, tail: tail), as: UTF8.self)
        #expect(reply.contains(#""id":"abc""#) && reply.contains("-32600") && reply.contains("over 1 MB"))
    }

    @Test func theReplyCarriesTheTopLevelIDOnly() {
        func id(_ head: String, _ tail: String) -> String {
            String(decoding: MCPProtocol.oversizeReply(head: Data(head.utf8), tail: Data(tail.utf8)), as: UTF8.self)
        }
        #expect(id(#"{"jsonrpc":"2.0","id":42,"method":"tools/call","#, "xxxx\"}}").contains(#""id":42"#))
        #expect(id(#"{"id":"r-1","method""#, "").contains(#""id":"r-1""#))
        #expect(id(#"{"method":"tools/call","params":{"#, #"xx"},"jsonrpc":"2.0","id":9}"#).contains(#""id":9"#))
        // An id inside params, or one that isn't at the very end, isn't the request's.
        #expect(id(#"{"method":"tools/call","params":{"id":3,"#, #"xx","id":5}}"#).contains(#""id":null"#))
    }
}
