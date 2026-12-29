import XCTest

/// The tab button while the page on screen gives no picture of itself: a site that never answers, and a page that
/// hangs. The tab row waited for the picture before it opened, so every tap did nothing (#2864).
final class StuckPageTests: BrowserTestCase {
    private var row: XCUIElement { app.descendants(matching: .any)["tab-switcher"] }

    // promise: #2864
    func testTheTabButtonOpensTheRowOverASiteThatNeverAnswers() {
        launch(["-CraOpenURL", fixtureBase + "/never-answers", "-CraSearch", "NO"])
        XCTAssertTrue(app.buttons["bar-tabs"].waitForExistence(timeout: 15))
        keep("never answers")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the tab row opens")
        keep("never answers, tab row")
    }

    /// A page whose process hangs can't be shown to XCUITest, which asks the page too and waits with it, so here WebKit
    /// never hands over the picture (`-CraHangServices`).
    // promise: #2864
    func testTheTabButtonOpensTheRowWhenThePageGivesNoPicture() {
        launch(["-CraHangServices", "YES", "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the tab row opens")
        keep("no picture, tab row")
    }
}
