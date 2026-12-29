import Darwin
import Foundation

/// Watches `CRA_COMMAND_FILE` with a kernel vnode source instead of a repeating timer, so scripted runs and benchmarks
/// pay zero idle wakeups while still delivering appended lines immediately.
///
/// The lines are handled from the main run loop in its default mode, as a timer's are, never from a main queue block: a
/// command that opens a dialog runs a loop of its own inside the handler, and the main queue would stand still in it.
@MainActor
final class CommandFileWatcher {
    private let path: String
    private let onLine: @MainActor (String) -> Void
    private var offset: UInt64 = 0
    private var source: DispatchSourceFileSystemObject?
    private var rearmWork: DispatchWorkItem?
    private var stopped = false
    private let queue = DispatchQueue(label: "dk.kildahl.cra.command-file")

    init(path: String, onLine: @escaping @MainActor (String) -> Void) {
        self.path = path
        self.onLine = onLine
    }

    func start() {
        stopped = false
        FileManager.default.createFile(atPath: path, contents: nil)
        offset = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0
        arm()
        drain()
    }

    func stop() {
        stopped = true
        rearmWork?.cancel()
        rearmWork = nil
        source?.cancel()
        source = nil
    }

    nonisolated private static func onMainLoop(_ work: @escaping @MainActor () -> Void) {
        RunLoop.main.perform(inModes: [.default]) { MainActor.assumeIsolated { work() } }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func arm() {
        source?.cancel()
        source = nil
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        // Non-regular paths like /dev/null do not emit vnode writes.
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            return
        }
        let s = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename, .revoke],
            queue: queue
        )
        s.setEventHandler { [weak self, weak s] in
            guard let s else { return }
            let replaced = !s.data.isDisjoint(with: [.delete, .rename, .revoke])
            Self.onMainLoop {
                // A file replaced twice: only the source in use says so.
                guard let self, !self.stopped, self.source === s else { return }
                self.drain()
                if replaced { self.rearmAfterReplacement() }
            }
        }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
    }

    private func rearmAfterReplacement(attemptsLeft: Int = 10) {
        source?.cancel()
        source = nil
        offset = 0
        arm()
        if source != nil {
            drain()
            return
        }
        guard !stopped, attemptsLeft > 0 else { return }
        rearmWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Self.onMainLoop {
                guard let self, !self.stopped else { return }
                self.rearmWork = nil
                self.rearmAfterReplacement(attemptsLeft: attemptsLeft - 1)
            }
        }
        rearmWork = work
        queue.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func drain() {
        guard let h = FileHandle(forReadingAtPath: path) else { return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if size < offset { offset = 0 }
        guard size > offset else { return }
        try? h.seek(toOffset: offset)
        let data = h.readDataToEndOfFile()
        guard !data.isEmpty else { return }
        offset += UInt64(data.count)
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            onLine(String(line))
        }
    }
}
