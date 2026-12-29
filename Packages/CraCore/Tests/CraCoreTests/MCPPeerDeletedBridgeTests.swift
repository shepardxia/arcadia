import CraCore
import Foundation
import Testing

/// An agent's `Cra --mcp` runs on from an app the updater has deleted (#2903).
struct MCPPeerDeletedBridgeTests {
    private static let team = "CRATEAM123", name = "app.cra.browser"
    private static let hash = "0123456789abcdef0123456789abcdef01234567"
    private let cra = MCPPeerIdentity.CodeIdentity(teamID: team, signingID: name, cdhash: String(repeating: "ab", count: 20), hardened: true)

    private static func be(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: n >> (24 - $0 * 8)) } }

    /// A code directory as codesign writes it, with the names after its 88-byte header.
    private static func directory(name: String = name, team: String? = team, flags: Int = 0x10000, version: Int = 0x20500, hashType: UInt8 = 2) -> [UInt8] {
        let names = Array(name.utf8) + [0] + (team.map { Array($0.utf8) + [0] } ?? [])
        var d = be(0xfade0c02) + be(88 + names.count) + be(version) + be(flags) + be(0) + be(88) + be(0) + be(0) + be(0)
        d += [32, hashType, 0, 12] + be(0) + be(0) + be(team == nil ? 0 : 88 + name.utf8.count + 1)
        d += [UInt8](repeating: 0, count: 88 - d.count)
        return d + names
    }

    private static func blob(_ parts: [(slot: Int, bytes: [UInt8])]) -> Data {
        var index: [UInt8] = [], body: [UInt8] = []
        let start = 12 + parts.count * 8
        for p in parts { index += be(p.slot) + be(start + body.count); body += p.bytes }
        return Data(be(0xfade0cc0) + be(start + body.count) + be(parts.count) + index + body)
    }

    private static let cms = be(0xfade0b01) + be(12) + [1, 2, 3, 4]

    private static func signature(_ directory: [UInt8] = directory()) throws -> MCPPeerSignature {
        try #require(MCPPeerSignature(blob: blob([(0, directory), (2, be(0xfade0c01) + be(8)), (0x10000, cms)])))
    }

    private func kernel(valid: Bool = true, team: String? = team, name: String? = name, hash: String? = hash, hardened: Bool = true, adHoc: Bool = false) -> MCPPeerIdentity.KernelSigning {
        .init(isValid: valid, teamID: team, signingID: name, cdhash: hash, hardened: hardened, adHoc: adHoc)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2903"))
    func theBridgeOfADeletedCraIsCrasOwn() throws {
        let found = MCPPeerIdentity.deletedBridge(selfIdentity: cra, kernel: kernel(), signature: try Self.signature(),
                                                  codeDirectoryHash: Self.hash.uppercased(), certificateTeam: Self.team)
        #expect(found == .init(teamID: Self.team, signingID: Self.name, cdhash: Self.hash, hardened: true))
        #expect(MCPPeerIdentity.isOwnBridge(selfIdentity: cra, peerIdentity: try #require(found)))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2903"))
    func anythingShortOfThatStaysUnknown() throws {
        let good = try Self.signature()
        func found(_ me: MCPPeerIdentity.CodeIdentity? = nil, _ k: MCPPeerIdentity.KernelSigning? = nil, _ s: MCPPeerSignature? = nil,
                   hash: String = Self.hash, certificate: String? = Self.team) -> MCPPeerIdentity.CodeIdentity? {
            MCPPeerIdentity.deletedBridge(selfIdentity: me ?? cra, kernel: k ?? kernel(), signature: s ?? good, codeDirectoryHash: hash, certificateTeam: certificate)
        }
        #expect(found() != nil)
        #expect(found(certificate: nil) == nil, "Cra's team claimed, no certificate behind it")
        #expect(found(certificate: "EVILTEAM99") == nil, "another team's certificate")
        #expect(found(hash: String(repeating: "0", count: 40)) == nil, "not the code directory that runs")
        #expect(found(hash: "") == nil)
        #expect(found(nil, kernel(valid: false)) == nil, "macOS no longer finds it valid")
        #expect(found(nil, kernel(adHoc: true)) == nil)
        #expect(found(nil, kernel(hardened: false)) == nil)
        #expect(found(nil, kernel(team: "EVILTEAM99")) == nil)
        #expect(found(nil, kernel(team: nil)) == nil)
        #expect(found(nil, kernel(name: "com.evil.helper")) == nil)
        #expect(found(nil, kernel(name: nil)) == nil)
        #expect(found(nil, kernel(hash: nil)) == nil)
        #expect(found(nil, kernel(hash: ""), hash: "") == nil)
        #expect(found(nil, nil, try Self.signature(Self.directory(flags: 0x10002))) == nil, "an ad hoc directory")
        #expect(found(nil, nil, try Self.signature(Self.directory(flags: 0))) == nil, "not hardened")
        #expect(found(nil, nil, try Self.signature(Self.directory(team: "EVILTEAM99"))) == nil)
        #expect(found(nil, nil, try Self.signature(Self.directory(team: nil))) == nil)
        #expect(found(nil, nil, try Self.signature(Self.directory(name: "com.evil.helper"))) == nil)
        #expect(found(.init(cdhash: Self.hash)) == nil, "an ad hoc Cra has no team to hold it to")
        #expect(found(.init(teamID: Self.team, signingID: nil, hardened: true)) == nil)
        #expect(found(.init(teamID: Self.team, signingID: Self.name, hardened: false)) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2903"))
    func theSignatureIsReadFromTheBlob() throws {
        let s = try Self.signature()
        #expect(s.signingID == Self.name && s.teamID == Self.team && s.hardened && !s.adHoc)
        #expect(s.codeDirectory == Data(Self.directory()) && s.certificateSignature == Data([1, 2, 3, 4]))
        #expect(try Self.signature(Self.directory(version: 0x20100)).teamID == nil, "no team field that early")
        // As macOS hands it out: with the rest of the file's signature area after it. What's there is never read.
        let blob = Self.blob([(0, Self.directory()), (0x10000, Self.cms)])
        #expect(MCPPeerSignature(blob: blob + Data(count: 9000)) == s)
        #expect(MCPPeerSignature(blob: blob + blob) == s)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2903"))
    func aBrokenBlobIsNoSignature() {
        let d = Self.directory(), good = Self.blob([(0, d), (0x10000, Self.cms)])
        #expect(MCPPeerSignature(blob: good) != nil)
        for cut in 0..<good.count { #expect(MCPPeerSignature(blob: good.prefix(cut)) == nil, "cut to \(cut)") }
        #expect(MCPPeerSignature(blob: Self.blob([(0, d)])) == nil, "no certificate signature")
        #expect(MCPPeerSignature(blob: Self.blob([(0x10000, Self.cms)])) == nil, "no code directory")
        #expect(MCPPeerSignature(blob: Self.blob([(0, d), (0, d), (0x10000, Self.cms)])) == nil, "two code directories")
        #expect(MCPPeerSignature(blob: Self.blob([(0, d), (0x10000, Self.cms), (0x10000, Self.cms)])) == nil)
        #expect(MCPPeerSignature(blob: Self.blob([(0, Self.cms), (0x10000, Self.cms)])) == nil, "not a code directory")
        #expect(MCPPeerSignature(blob: Self.blob([(0, d), (0x10000, d)])) == nil, "not a certificate signature")
        #expect(MCPPeerSignature(blob: Self.blob([(0, Self.directory(hashType: 1)), (0x10000, Self.cms)])) == nil, "SHA-1")
        #expect(MCPPeerSignature(blob: Self.blob([(0, d), (0x10000, Self.be(0xfade0b01) + Self.be(8))])) == nil, "an empty signature, as ad hoc has")
        // Every offset and length pointed past the end, or at a huge number: no crash, no signature read from elsewhere.
        for at in stride(from: 0, to: good.count - 4, by: 4) {
            var b = good
            b.replaceSubrange(at..<(at + 4), with: [0xff, 0xff, 0xff, 0xff])
            _ = MCPPeerSignature(blob: b)
        }
        #expect(MCPPeerSignature.length(ofHeader: [0xfa, 0xde, 0x0c, 0xc0, 0, 1, 0x77, 0x40]) == 96064)
        #expect(MCPPeerSignature.length(ofHeader: [0xfa, 0xde, 0x0c, 0xc0, 0xff, 0xff, 0xff, 0xff]) == nil)
        #expect(MCPPeerSignature.length(ofHeader: [1, 2]) == nil)
    }
}
