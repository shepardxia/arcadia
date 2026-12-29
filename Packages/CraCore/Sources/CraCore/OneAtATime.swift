/// Work that is done once at a time and once more when it is asked for meanwhile: a folder that is read again.
/// Whoever asks comes back once what was there when they asked has been read.
@MainActor
public final class OneAtATime {
    private var running: Task<Void, Never>?

    private var again = false

    public init() {}

    public func run(_ work: @escaping @MainActor () async -> Void) async {
        if let running {
            again = true
            await running.value
            return
        }
        let task = Task { @MainActor in
            repeat {
                again = false
                await work()
            } while again
            // Here, not where it is awaited: who asks before that one wakes up would wait for work that is over.
            running = nil
        }
        running = task
        await task.value
    }
}
