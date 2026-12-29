import Foundation

/// An answer that comes in a callback, which may never be called (#2864): what waits for it goes on once, with the answer
/// or, after `seconds`, without one. WebKit gives no picture of a page whose process hangs, and the tab row waited for
/// it, so the tab button did nothing. An answer that comes later is dropped. Used on the main thread.
public final class MobileAnswerInTime<Answer> {
    private var then: ((Answer?) -> Void)?

    public init(within seconds: TimeInterval,
                later: (TimeInterval, @escaping () -> Void) -> Void = { seconds, work in
                    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { work() }
                },
                _ then: @escaping (Answer?) -> Void) {
        self.then = then
        later(seconds) { self.answer(nil) }
    }

    public func answer(_ answer: Answer?) {
        let then = self.then
        self.then = nil
        then?(answer)
    }
}
