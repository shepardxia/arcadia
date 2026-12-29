import CraCore
import Testing

/// A live folder plugin removed right after it was turned off stayed in Settings: the folder wasn't read again.
@MainActor
@Suite struct OneAtATimeTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2933")) func whoAsksAsTheWorkEndsHasItDone() async {
        let one = OneAtATime()
        var done = 0
        var late: Task<Void, Never>?
        await one.run {
            done += 1
            // Its turn comes after this work's end and before the one who waits for it wakes up.
            late = Task { @MainActor in await one.run { done += 1 } }
        }
        await late?.value
        #expect(done == 2)
    }

    @Test func askedForMeanwhileItIsDoneOnceMore() async {
        let one = OneAtATime()
        var done = 0, atOnce = 0, most = 0
        let work: @MainActor () async -> Void = {
            atOnce += 1
            most = max(most, atOnce)
            for _ in 0..<5 { await Task.yield() }
            atOnce -= 1
            done += 1
        }
        let first = Task { @MainActor in await one.run(work) }
        await Task.yield()
        let others = (0..<4).map { _ in Task { @MainActor in await one.run(work) } }
        await first.value
        for each in others { await each.value }
        #expect(most == 1)
        #expect(done == 2)
    }
}
