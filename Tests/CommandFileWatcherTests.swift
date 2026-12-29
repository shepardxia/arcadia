import Foundation

@main
enum CommandFileWatcherTests {
    private static var checks = 0

    @MainActor
    static func main() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cra-cmd-watch-\(getpid())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        deliversAppendedLinesWithoutPolling(in: dir)
        handlesTruncationAndAtomicReplace(in: dir)
        aCommandsOwnLoopKeepsTheMainQueueRunning(in: dir)
        ignoresDevNullCleanly()

        print("Command file watcher: \(checks) checks passed")
    }

    @MainActor
    private static func deliversAppendedLinesWithoutPolling(in dir: URL) {
        let file = dir.appendingPathComponent("commands.txt")
        var received: [String] = []
        let watcher = CommandFileWatcher(path: file.path) { received.append($0) }
        watcher.start()
        defer { watcher.stop() }

        append("cra://open?url=https%3A%2F%2Fexample.com\n", to: file)
        expect(waitUntil { received.count == 1 }, "first appended line delivered immediately (\(received))")
        expect(received == ["cra://open?url=https%3A%2F%2Fexample.com"], "exact first line (\(received))")

        append("cra://debug?a=1\ncra://debug?b=2\n", to: file)
        expect(waitUntil { received.count == 3 }, "multi-line append delivered (\(received))")
        expect(received[1] == "cra://debug?a=1" && received[2] == "cra://debug?b=2", "order preserved (\(received))")
    }

    @MainActor
    private static func handlesTruncationAndAtomicReplace(in dir: URL) {
        let file = dir.appendingPathComponent("replace.txt")
        var received: [String] = []
        let watcher = CommandFileWatcher(path: file.path) { received.append($0) }
        watcher.start()
        defer { watcher.stop() }

        append("cra://first\ncra://second-longer-line\n", to: file)
        expect(waitUntil { received.count == 2 }, "initial lines delivered (\(received))")

        // Truncate and write a shorter line than the previous offset.
        try? Data("cra://short\n".utf8).write(to: file)
        expect(waitUntil { received.contains("cra://short") }, "line after truncation delivered (\(received))")

        // Atomic rename over the watched path.
        let tmp = dir.appendingPathComponent("replace.tmp")
        try? Data("cra://replaced\n".utf8).write(to: tmp)
        _ = try? FileManager.default.replaceItemAt(file, withItemAt: tmp)
        expect(waitUntil { received.contains("cra://replaced") }, "line after atomic replace delivered (\(received))")

        append("cra://after-replace\n", to: file)
        expect(waitUntil { received.contains("cra://after-replace") }, "subsequent append after replace delivered (\(received))")
    }

    /// A command that opens a dialog waits in a modal loop inside the handler. What the dialog's own code puts on the main
    /// queue runs meanwhile, or a scenario that answers it that way hangs.
    @MainActor
    private static func aCommandsOwnLoopKeepsTheMainQueueRunning(in dir: URL) {
        let file = dir.appendingPathComponent("modal.txt")
        var ranInside = false, seenInside: Bool?
        let watcher = CommandFileWatcher(path: file.path) { _ in
            DispatchQueue.main.async { ranInside = true }
            let limit = Date().addingTimeInterval(1)
            while !ranInside, Date() < limit { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
            seenInside = ranInside
        }
        watcher.start()
        defer { watcher.stop() }
        append("cra://action/quit\n", to: file)
        expect(waitUntil(5) { seenInside != nil }, "the command that opens a loop is handled")
        expect(seenInside == true, "the main queue runs while a command waits in a loop of its own")
    }

    @MainActor
    private static func ignoresDevNullCleanly() {
        let watcher = CommandFileWatcher(path: "/dev/null") { _ in }
        watcher.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        watcher.stop()
        checks += 1
    }

    private static func append(_ text: String, to url: URL) {
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data(text.utf8))
    }

    @MainActor
    private static func waitUntil(_ timeout: TimeInterval = 2.0, _ predicate: () -> Bool) -> Bool {
        let limit = Date().addingTimeInterval(timeout)
        while !predicate(), Date() < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return predicate()
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
