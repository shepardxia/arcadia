import CraCore
import Testing

/// iOS closed Cra's window with a page's alert up: nothing answered the page, and WebKit ended the app for it.
struct MobilePageAnswerTests {
    @Test(.bug(id: "crash-ios-page-question-window-closed")) func aQuestionThatGoesAwayIsAnsweredAsCancel() {
        var got: [String?] = []
        var question: MobilePageAnswer<String?>? = MobilePageAnswer(cancelled: nil) { got.append($0) }
        #expect(question != nil && got.isEmpty, "nothing is answered while the question is up")
        question = nil
        #expect(got == [nil])
    }

    @Test(.bug(id: "crash-ios-page-question-window-closed")) func aQuestionIsAnsweredOnlyOnce() {
        var got: [Bool] = []
        var question: MobilePageAnswer<Bool>? = MobilePageAnswer(cancelled: false) { got.append($0) }
        question?.give(true)
        question?.cancel()
        question?.give(false)
        question = nil
        #expect(got == [true], "WebKit ends the app for a second answer too")
    }

    @Test(.bug(id: "crash-ios-page-question-window-closed")) func cancelAnswersAtOnce() {
        var got: [Bool] = []
        let question = MobilePageAnswer(cancelled: false) { got.append($0) }
        question.cancel()
        #expect(got == [false])
    }
}
