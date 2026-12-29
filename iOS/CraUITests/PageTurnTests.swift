import XCTest

/// A page that sizes itself on `resize` alone, as games do, once the phone is turned.
final class PageTurnTests: BrowserTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// Waits until the page's canvas is drawn at the size it shows at, wider than high or not (`across`). The page
    /// writes both sizes: "shown 402x736 drawn 402x736".
    private func drawnAsShown(across: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let label = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'shown '")).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 10), "the page says its size", file: file, line: line)
        var read = ""
        let end = Date().addingTimeInterval(10)
        repeat {
            read = label.exists ? label.label : read
            let parts = read.split(separator: " ")
            if parts.count == 4, parts[1] == parts[3] {
                let sides = parts[1].split(separator: "x").compactMap { Int($0) }
                if sides.count == 2, (sides[0] > sides[1]) == across { return }
            }
            usleep(200_000)
        } while Date() < end
        XCTFail("the canvas is drawn at another size than it shows at: \(read)", file: file, line: line)
    }

    // promise: #3011
    /// A canvas over the whole screen is drawn at its own shape on the phone's side and upright again. WebKit's one
    /// `resize` came while the page was still as high as before, and the game stayed squashed (`MobilePageRoom`).
    func testAGameKeepsItsShapeWhenThePhoneIsTurned() {
        XCUIDevice.shared.orientation = .portrait
        launch(["-CraOpenURL", fixtureBase + "/canvas-game", "-CraSearch", "NO"])
        drawnAsShown(across: false)
        XCUIDevice.shared.orientation = .landscapeLeft
        drawnAsShown(across: true)
        keep("game on its side")
        XCUIDevice.shared.orientation = .portrait
        drawnAsShown(across: false)
        keep("game turned back")
    }
}
