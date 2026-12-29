import XCTest

/// A page's own questions: `alert`, `confirm` and `prompt`. WebKit ends the app when one goes without an answer.
final class PageQuestionTests: BrowserTestCase {
    private func ask(_ script: String, _ arguments: [String] = []) {
        let page = "<meta name=viewport content=width=device-width><title>Questions</title><h1>Questions</h1>"
            + "<button onclick=ask() style=font-size:40px>Ask</button><p id=answer>none yet</p><script>function ask() { \(script) }</script>"
        let address = "data:text/html," + page.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        launch(["-CraOpenURL", address, "-CraSearch", "NO"] + arguments)
        waitForPage("Questions")
        app.webViews.buttons["Ask"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 20), "the page's question never showed")
    }

    // promise: crash-ios-page-question-window-closed
    /// iOS closed the window while a page's alert was up: the alert went without answering the page, and WebKit crashed Cra.
    func testAWindowClosedUnderAPagesAlertLeavesCraRunning() {
        ask("alert(1234)", ["-CraClosesWindow", "YES"])
        XCUIDevice.shared.press(.home)
        XCTAssertFalse(app.wait(for: .notRunning, timeout: 6), "Cra crashed as its window closed under the alert")
        app.activate()
        waitForPage("Questions")
        XCTAssertFalse(app.alerts.firstMatch.exists, "the window with the alert never closed, so this tested nothing")
    }

    // promise: crash-ios-page-question-window-closed
    /// What's typed in a prompt reaches the page, and Cancel answers it with nothing.
    func testAPromptAnswersThePage() {
        ask("const name = prompt('Name'); document.getElementById('answer').textContent = String(name)")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("Ada")
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Ada"].waitForExistence(timeout: 10), "the text never reached the page")
        app.webViews.buttons["Ask"].tap()
        XCTAssertTrue(app.alerts.buttons["Cancel"].waitForExistence(timeout: 10))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.webViews.staticTexts["null"].waitForExistence(timeout: 10), "Cancel never answered the page")
    }
}
