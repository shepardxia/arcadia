import CraCore
import Foundation
import Testing

/// Three tab containers opened for a minute kept 17 extension processes, 1.2 GB, until Cra quit (fairrog, #3000).
@Suite(.bug("https://github.com/crabrowser/cra/issues/3000"))
struct ContainerRestTests {
    let work = "Container 11111111-1111-1111-1111-111111111111"
    let bank = "Container 22222222-2222-2222-2222-222222222222"
    let start = Date(timeIntervalSinceReferenceDate: 0)
    func after(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    @Test func anEmptyContainerRestsAfterFiveMinutes() {
        var rest = ContainerRest()
        #expect(rest.due(loaded: [work: false, bank: true], now: start).isEmpty)
        #expect(rest.due(loaded: [work: false, bank: true], now: after(4.9)).isEmpty)
        #expect(rest.due(loaded: [work: false, bank: true], now: after(5)) == [work])
        #expect(rest.due(loaded: [work: false, bank: true], now: after(6)) == [work], "still empty: still due")
    }

    @Test func aPageStartsTheWaitAgain() {
        var rest = ContainerRest()
        _ = rest.due(loaded: [work: false], now: start)
        #expect(rest.due(loaded: [work: true], now: after(4)).isEmpty)
        #expect(rest.due(loaded: [work: false], now: after(6)).isEmpty)
        #expect(rest.due(loaded: [work: false], now: after(11)) == [work])
    }

    @Test func aProfilesExtensionsNeverRest() {
        var rest = ContainerRest()
        let profiles = ["Default": false, "Profile 33333333-3333-3333-3333-333333333333": false]
        _ = rest.due(loaded: profiles, now: start)
        #expect(rest.due(loaded: profiles, now: after(600)).isEmpty)
    }

    @Test func aClockSetBackStillRests() {
        var rest = ContainerRest()
        _ = rest.due(loaded: [work: false], now: after(600))
        _ = rest.due(loaded: [work: false], now: start)
        #expect(rest.due(loaded: [work: false], now: after(5)) == [work])
    }
}
