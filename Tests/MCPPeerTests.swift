#if canImport(CraCore)
import CraCore
#endif
import Darwin
import Foundation

private func die(_ message: String) -> Never {
    fputs("FAIL: \(message)\n", stderr)
    exit(1)
}

private func check(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition {
        die("line \(line): \(message)")
    }
}

private func makeListeningSocket(at path: String) -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { die("socket() failed: \(errno)") }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    guard bytes.count < maxLen else { die("socket path too long: \(path)") }
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
        for (i, b) in bytes.enumerated() {
            raw[i] = b
        }
        raw[bytes.count] = 0
    }
    let bindResult = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard bindResult == 0 else { die("bind() failed: \(errno)") }
    guard listen(fd, 8) == 0 else { die("listen() failed: \(errno)") }
    return fd
}

private func connectAndHold(to path: String, reportParentPID: Bool = false) -> Never {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { exit(2) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
        for (i, b) in bytes.enumerated() {
            raw[i] = b
        }
        raw[bytes.count] = 0
    }
    let rc = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard rc == 0 else {
        close(fd)
        exit(3)
    }
    if reportParentPID {
        var ppid = getppid().bigEndian
        _ = withUnsafeBytes(of: &ppid) { write(fd, $0.baseAddress, $0.count) }
    }
    var byte: UInt8 = 0
    _ = read(fd, &byte, 1)
    close(fd)
    exit(0)
}

private func acceptOne(on serverFD: Int32) -> Int32 {
    let client = accept(serverFD, nil, nil)
    guard client >= 0 else { die("accept() failed: \(errno)") }
    return client
}

private func readParentPID(from clientFD: Int32) -> pid_t {
    var raw: Int32 = 0
    let count = withUnsafeMutableBytes(of: &raw) { read(clientFD, $0.baseAddress, $0.count) }
    check(count == MemoryLayout<Int32>.size, "expected 4-byte ppid from orphan helper, got \(count)")
    return pid_t(bigEndian: raw)
}

/// The bridge at `path` connects, its app is deleted under it as the updater does, and only then it is looked at. Run as a
/// team-signed copy (scripts/test-mcp-peer.sh with CRA_TEST_SIGN_IDENTITY): `expected` own or unknown.
// promise: #2903
@MainActor
private func deletedBridge(at path: String, expected: String, socket: String) -> Never {
    let server = makeListeningSocket(at: socket)
    let bridge = Process()
    bridge.executableURL = URL(fileURLWithPath: path)
    bridge.arguments = ["--connect", socket]
    try! bridge.run()
    let client = acceptOne(on: server)
    try! FileManager.default.removeItem(atPath: path)
    check(!FileManager.default.fileExists(atPath: path), "the bridge's file is still there")
    let peer = MCPPeer.of(socket: client)
    close(client)
    bridge.waitUntilExit()
    check(bridge.terminationStatus == 0, "the bridge exited \(bridge.terminationStatus)")
    if expected == "own" {
        check(peer.launcher.hasPrefix("\(getpid()):"), "a deleted Cra's bridge speaks for its parent, got \(peer)")
        check(peer.signer.hasPrefix("team:"), "expected this process's team, got \(peer.signer)")
    } else {
        check(peer.signer == "unknown" && peer.launcher.isEmpty && peer.path == nil, "expected unknown, got \(peer)")
    }
    print("ok: deleted bridge \((path as NSString).lastPathComponent) is \(expected)")
    exit(0)
}

/// 8. The certificate check on a real signature, CraPinchHelper's from the 1.0.6 release, on 27 December 2026.
// promise: #2903
private func signatureChecks() {
    let url = URL(fileURLWithPath: "Tests/Fixtures/CodeSignature/pinch-helper-1.0.6.bin")
    let when = Date(timeIntervalSince1970: 1_798_350_000)
    guard let blob = try? Data(contentsOf: url), let good = MCPPeerSignature(blob: blob) else { die("no signature in \(url.path)") }
    check(good.teamID == "673A7J2J54" && good.hardened && !good.adHoc, "the fixture is a release's signature")
    check(MCPPeer.certificateTeam(of: good, at: when) == "673A7J2J54", "Apple's certificate names the team")
    check(MCPPeer.certificateTeam(of: good, at: Date(timeIntervalSince1970: 0)) == nil, "not at a date the certificate doesn't cover")
    // The whole decision on it, for this Cra and for one of another team or name.
    func bridge(team: String = "673A7J2J54", name: String? = nil, adHoc: Bool = false) -> MCPPeerIdentity.CodeIdentity? {
        let name = name ?? good.signingID, hash = MCPPeer.codeDirectoryHash(of: good)
        return MCPPeerIdentity.deletedBridge(
            selfIdentity: MCPPeerIdentity.CodeIdentity(teamID: team, signingID: name, cdhash: String(repeating: "0", count: 40), hardened: true),
            kernel: MCPPeerIdentity.KernelSigning(isValid: true, teamID: team, signingID: name, cdhash: hash, hardened: true, adHoc: adHoc),
            signature: good, codeDirectoryHash: hash, certificateTeam: MCPPeer.certificateTeam(of: good, at: when))
    }
    check(bridge() != nil, "a release's own signature is Cra's")
    check(bridge(team: "ABCDE12345") == nil && bridge(name: "com.example.other") == nil && bridge(adHoc: true) == nil,
          "another team, another name or an ad hoc process passed")
    // One bit of the code directory, at its start, in its names and in its last hash: the certificate signed none of these.
    guard let start = blob.range(of: good.codeDirectory)?.lowerBound else { die("no code directory in the blob") }
    for at in [16, good.codeDirectory.count / 2, good.codeDirectory.count - 1] {
        var bytes = blob
        bytes[start + at] ^= 1
        guard let tampered = MCPPeerSignature(blob: bytes) else { die("the change at \(at) was meant to parse") }
        check(MCPPeer.certificateTeam(of: tampered, at: when) == nil, "a code directory changed at \(at) passed")
        check(MCPPeer.codeDirectoryHash(of: tampered) != MCPPeer.codeDirectoryHash(of: good), "its hash must differ")
    }
    // A changed signature under the right code directory.
    guard let signed = blob.range(of: good.certificateSignature) else { die("no certificate signature in the blob") }
    var bytes = blob
    bytes[signed.upperBound - 40] ^= 1
    guard let tampered = MCPPeerSignature(blob: bytes) else { die("the changed signature was meant to parse") }
    check(MCPPeer.certificateTeam(of: tampered, at: when) == nil, "a changed signature passed")
}

@main
enum MCPPeerTests {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "--connect" {
            connectAndHold(to: args[2])
        }
        if args.count == 3, args[1] == "--orphan-connect" {
            var go: UInt8 = 0
            guard read(STDIN_FILENO, &go, 1) == 1 else { exit(4) }
            connectAndHold(to: args[2], reportParentPID: true)
        }
        if args.count == 3, args[1] == "--orphan-spawn" {
            let grandchild = Process()
            grandchild.executableURL = URL(fileURLWithPath: args[0])
            grandchild.arguments = ["--orphan-connect", args[2]]
            grandchild.standardInput = FileHandle.standardInput
            do {
                try grandchild.run()
            } catch {
                fputs("orphan spawn failed: \(error)\n", stderr)
                exit(5)
            }
            // Exit immediately without waiting so the kernel reparents grandchild to PID 1.
            _exit(0)
        }

        if args.count == 5, args[1] == "--deleted-bridge" {
            deletedBridge(at: args[2], expected: args[3], socket: args[4])
        }

        let selfPath = URL(fileURLWithPath: args[0]).resolvingSymlinksInPath().path
        let selfName = URL(fileURLWithPath: selfPath).lastPathComponent
        let selfPrefix = "\(getpid()):"

        let dir = "/tmp/cra-mcp-peer-sock-\(getpid())"
        let sockPath = dir + "/s"
        let fm = FileManager.default
        try? fm.removeItem(atPath: dir)
        try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: dir) }

        let serverFD = makeListeningSocket(at: sockPath)
        defer { close(serverFD) }

        // 1. Invalid socket fd fails closed.
        let invalid = MCPPeer.of(socket: -1)
        check(invalid.signer == "unknown", "invalid fd signer should be unknown, got \(invalid.signer)")
        check(invalid.path == nil, "invalid fd path should be nil")
        check(invalid.launcher.isEmpty, "invalid fd launcher should be empty")
        check(invalid.signingID == nil, "invalid fd signingID should be nil")

        // 2. Own-binary bridge child attributes to this test process.
        let bridge1 = Process()
        bridge1.executableURL = URL(fileURLWithPath: selfPath)
        bridge1.arguments = ["--connect", sockPath]
        try! bridge1.run()
        let client1 = acceptOne(on: serverFD)
        let peer1 = MCPPeer.of(socket: client1)
        close(client1)
        bridge1.waitUntilExit()
        check(bridge1.terminationStatus == 0, "bridge1 exited \(bridge1.terminationStatus)")
        check(peer1.launcher.hasPrefix(selfPrefix), "expected bridge1 launcher \(selfPrefix)*, got \(peer1.launcher)")
        check(peer1.path?.hasSuffix(selfName) == true, "expected bridge1 path ending in \(selfName), got \(String(describing: peer1.path))")
        check(peer1.signer.hasPrefix("path:"), "ad-hoc test binary must use path: signer, got \(peer1.signer)")
        check(peer1.signingID != nil, "expected verified cdhash-backed signingID for ad-hoc test binary")

        // 3. Repeated own-binary bridge hits MCPPeerCache and stays identical.
        let bridge2 = Process()
        bridge2.executableURL = URL(fileURLWithPath: selfPath)
        bridge2.arguments = ["--connect", sockPath]
        try! bridge2.run()
        let client2 = acceptOne(on: serverFD)
        let peer2 = MCPPeer.of(socket: client2)
        close(client2)
        bridge2.waitUntilExit()
        check(bridge2.terminationStatus == 0, "bridge2 exited \(bridge2.terminationStatus)")
        check(peer2.signer == peer1.signer, "cached signer mismatch: \(peer2.signer) vs \(peer1.signer)")
        check(peer2.signingID == peer1.signingID, "cached signingID mismatch")
        check(peer2.path == peer1.path, "cached path mismatch")
        check(peer2.launcher == peer1.launcher, "cached launcher mismatch")

        // 4. Own-binary bridge through /bin/zsh skips both bridge and shell, and preserves argv[0] agent hint.
        let shellBridge = Process()
        shellBridge.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shellBridge.arguments = ["-c", "\"$1\" --connect \"$2\"; :", "_", selfPath, sockPath]
        try! shellBridge.run()
        let shellClient = acceptOne(on: serverFD)
        let shellPeer = MCPPeer.of(socket: shellClient)
        close(shellClient)
        shellBridge.waitUntilExit()
        check(shellBridge.terminationStatus == 0, "shellBridge exited \(shellBridge.terminationStatus)")
        check(shellPeer.launcher.hasPrefix(selfPrefix), "expected shellBridge launcher \(selfPrefix)*, got \(shellPeer.launcher)")
        check(shellPeer.path?.contains("zsh") == false, "shell must be skipped, got path \(String(describing: shellPeer.path))")

        let codexShell = Process()
        codexShell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        codexShell.arguments = ["-c", "exec -a codex /bin/zsh -c '\"$1\" --connect \"$2\"; :' _ \"$1\" \"$2\"", "_", selfPath, sockPath]
        try! codexShell.run()
        let codexClient = acceptOne(on: serverFD)
        let codexPeer = MCPPeer.of(socket: codexClient)
        close(codexClient)
        codexShell.waitUntilExit()
        check(codexShell.terminationStatus == 0, "codexShell exited \(codexShell.terminationStatus)")
        check(codexPeer.launcher.hasPrefix(selfPrefix), "expected codexPeer launcher \(selfPrefix)*, got \(codexPeer.launcher)")
        check(codexPeer.agent == "Codex", "expected argv[0] codex shell override, got \(String(describing: codexPeer.agent))")

        // 5. Different-binary direct socket client cannot spoof its parent.
        let py = Process()
        py.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        py.arguments = [
            "-c",
            "import socket,sys; s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.recv(1); s.close()",
            sockPath,
        ]
        try! py.run()
        let pyClient = acceptOne(on: serverFD)
        let pyPeer = MCPPeer.of(socket: pyClient)
        let pyPrefix = "\(py.processIdentifier):"
        close(pyClient)
        py.waitUntilExit()
        check(py.terminationStatus == 0, "python client exited \(py.terminationStatus)")
        check(pyPeer.launcher.hasPrefix(pyPrefix), "direct python client must attribute to itself (\(pyPrefix)*), got \(pyPeer.launcher)")
        check(!pyPeer.launcher.hasPrefix(selfPrefix), "direct python client spoofed its parent!")
        check(pyPeer.path?.lowercased().contains("python") == true, "expected python path, got \(String(describing: pyPeer.path))")

        // 6. Orphan own-binary bridge (reparented to PID 1 before connecting) fails closed.
        let goPipe = Pipe()
        let spawner = Process()
        spawner.executableURL = URL(fileURLWithPath: selfPath)
        spawner.arguments = ["--orphan-spawn", sockPath]
        spawner.standardInput = goPipe.fileHandleForReading
        try! spawner.run()
        try! goPipe.fileHandleForReading.close()
        spawner.waitUntilExit()
        check(spawner.terminationStatus == 0, "orphan spawner exited \(spawner.terminationStatus)")

        // Now spawner is reaped, so the kernel has reparented grandchild to launchd (PID 1).
        try! goPipe.fileHandleForWriting.write(contentsOf: Data([1]))
        try! goPipe.fileHandleForWriting.close()

        let orphanClient = acceptOne(on: serverFD)
        let orphanParentPID = readParentPID(from: orphanClient)
        let orphanPeer = MCPPeer.of(socket: orphanClient)
        close(orphanClient)
        check(orphanParentPID == 1, "expected orphan bridge ppid == 1, got \(orphanParentPID)")
        check(orphanPeer.signer == "unknown", "orphan bridge must fail closed, got signer \(orphanPeer.signer)")
        check(orphanPeer.path == nil, "orphan bridge path must be nil, got \(String(describing: orphanPeer.path))")
        check(orphanPeer.launcher.isEmpty, "orphan bridge launcher must be empty, got \(orphanPeer.launcher)")

        // 7. Direct client that exits and is reaped before inspection fails closed (dead audit token).
        let exitedPy = Process()
        exitedPy.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        exitedPy.arguments = [
            "-c",
            "import socket,sys; s=socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); s.close()",
            sockPath,
        ]
        try! exitedPy.run()
        let exitedClient = acceptOne(on: serverFD)
        exitedPy.waitUntilExit()
        check(exitedPy.terminationStatus == 0, "exited python client exited \(exitedPy.terminationStatus)")
        let exitedPeer = MCPPeer.of(socket: exitedClient)
        close(exitedClient)
        check(exitedPeer.signer == "unknown", "reaped peer must fail closed, got signer \(exitedPeer.signer)")
        check(exitedPeer.path == nil, "reaped peer path must be nil, got \(String(describing: exitedPeer.path))")
        check(exitedPeer.launcher.isEmpty, "reaped peer launcher must be empty, got \(exitedPeer.launcher)")

        signatureChecks()
        print("ok: 8 MCPPeer checks passed")
    }
}
