import Foundation

/// The answer to a page's question: its alert, confirm or prompt, or a site's sign-in. WebKit ends the app when one goes
/// without an answer, and iOS can close a window with the question still up. So it's answered once: with what was
/// picked, or as Cancel does when the question goes away without that. Used on the main thread.
public final class MobilePageAnswer<Answer> {
    private var reply: ((Answer) -> Void)?
    private let cancelled: Answer

    public init(cancelled: Answer, _ reply: @escaping (Answer) -> Void) {
        self.cancelled = cancelled
        self.reply = reply
    }

    deinit { reply?(cancelled) }

    public func give(_ answer: Answer) {
        let reply = self.reply
        self.reply = nil
        reply?(answer)
    }

    public func cancel() { give(cancelled) }
}
