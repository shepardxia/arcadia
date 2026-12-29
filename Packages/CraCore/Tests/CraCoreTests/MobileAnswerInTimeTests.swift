import CraCore
import Foundation
import Testing

/// The tab button did nothing over a page WebKit gave no picture of: the tab row waited for one that never came (#2864).
struct MobileAnswerInTimeTests {
    private final class Clock {
        var timed: [(seconds: TimeInterval, work: () -> Void)] = []
        func runOut() { let run = timed; timed = []; run.forEach { $0.work() } }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2864")) func aPictureThatNeverComesHoldsNothingUp() {
        let clock = Clock()
        var got: [String?] = []
        let wait = MobileAnswerInTime<String>(within: MobileSnapshot.longestWait, later: { clock.timed.append(($0, $1)) }) { got.append($0) }
        #expect(got.isEmpty)
        #expect(clock.timed.map(\.seconds) == [0.4])
        clock.runOut()
        #expect(got == [nil], "it goes on without the picture")
        wait.answer("late")
        #expect(got == [nil], "one that comes too late opens nothing again")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2864")) func aPictureInTimeGoesOnAtOnceAndOnlyOnce() {
        let clock = Clock()
        var got: [String?] = []
        let wait = MobileAnswerInTime<String>(within: 0.4, later: { clock.timed.append(($0, $1)) }) { got.append($0) }
        wait.answer("picture")
        #expect(got == ["picture"])
        clock.runOut()
        #expect(got == ["picture"])
    }
}
