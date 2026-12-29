import XCTest

/// App Settings ▸ Favorites in Tab Switcher (Discussion #781, not in Arc Search): the sites kept with "Favorite in App"
/// over the tab switcher's cards. The rules are `MobileSwitcherFavorites` in CraCore; these check the switch reaches the
/// row, where it stands, and what a tap does.
final class SwitcherFavoritesTests: BrowserTestCase {
    /// Real pages for the taps: WebKit writes a `data:` page's address its own way, so it never matches a favorite's.
    private var base: String { ProcessInfo.processInfo.environment["CRA_POPUP_TEST_BASE_URL"] ?? "http://127.0.0.1:18765" }

    /// Launches on `page`, titled `title`, with `sites` as favorites.
    private func launch(sites: [(url: String, title: String)], settings: [String: Any] = [:], page: String = page("First"), title: String = "First") throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("Cra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: data) }
        try JSONSerialization.data(withJSONObject: ["sites": sites.map { ["url": $0.url, "title": $0.title] }])
            .write(to: data.appendingPathComponent("favorites.json"))
        try JSONSerialization.data(withJSONObject: settings).write(to: data.appendingPathComponent("settings.json"))
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", page, "-CraSearch", "NO"]
        app.launch()
        waitForPage(title)
    }

    /// Off, the tab switcher has no favorites, as Arc Search's. The switch in App Settings, opened from the row, brings
    /// them at once, between the status bar and the cards; switched off they are gone again.
    func testTheSwitchPutsFavoritesOverTheCards() throws {
        try launch(sites: [(Self.page("First"), "First"), ("https://fav2.invalid/", "Fav 2")])
        app.buttons["bar-tabs"].tap()
        let card = app.buttons["tab-card-0"], favorite = app.buttons["switcher-favorite-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        settle(card)
        let place = card.frame
        XCTAssertFalse(favorite.exists, "off until switched on")

        flipTheSwitch(to: "1")
        XCTAssertTrue(favorite.waitForExistence(timeout: 5), "the row is there as Settings closes")
        XCTAssertEqual(favorite.label, "First")
        XCTAssertEqual(app.buttons["switcher-favorite-1"].label, "Fav 2")
        XCTAssertEqual(card.frame.minY, place.minY, accuracy: 1, "the cards keep their place")
        XCTAssertLessThan(favorite.frame.maxY, card.frame.minY, "over the cards")
        XCTAssertGreaterThan(favorite.frame.minY, 20, "under the status bar")
        keep("switcher-favorites")

        flipTheSwitch(to: "0")
        XCTAssertTrue(favorite.waitForNonExistence(timeout: 5))
    }

    private func flipTheSwitch(to value: String) {
        app.buttons["bar-settings"].tap()
        let toggle = app.switches["setting-switcher-favorites"]
        scrollUntilHittable(toggle)
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertEqual(toggle.value as? String, value)
        let done = app.buttons["Done"]
        scrollUntilHittable(done, scrollingDown: true)
        done.tap()
    }

    /// A favorite that is open goes to its tab; one that isn't opens in a new tab, and the row gives way to it.
    func testATapGoesToTheOpenTabOrOpensTheSite() throws {
        try launch(sites: [("\(base)/nested", "Original tab"), ("\(base)/first-popup", "First popup")],
                   settings: ["favoritesInTabSwitcher": true], page: "\(base)/nested", title: "Original tab")
        openTab("Second")
        app.buttons["bar-tabs"].tap()
        let open = app.buttons["switcher-favorite-0"], fresh = app.buttons["switcher-favorite-1"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        settle(open)
        open.tap()
        waitForPage("Original tab")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(fresh.waitForExistence(timeout: 10))
        settle(fresh)
        XCTAssertEqual(cards, 2, "no second tab for a site that was open")
        fresh.tap()
        waitForPage("First popup")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertEqual(cards, 3, "a new tab for a site that wasn't")
    }

    private var cards: Int { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-'")).count }

    /// More favorites than fit scroll sideways, and the cards under them stay where they are.
    func testManyFavoritesScroll() throws {
        try launch(sites: (1...12).map { ("https://fav\($0).invalid/", "Fav \($0)") }, settings: ["favoritesInTabSwitcher": true])
        openTab("Second")
        app.buttons["bar-tabs"].tap()
        let first = app.buttons["switcher-favorite-0"], card = app.buttons["tab-card-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        settle(card)
        let start = first.frame.minX, place = card.frame
        let row = app.scrollViews["switcher-favorites"]
        row.swipeLeft()
        XCTAssertLessThan(first.exists ? first.frame.minX : -.greatestFiniteMagnitude, start - 40, "the row scrolled")
        XCTAssertEqual(card.frame.minX, place.minX, accuracy: 1, "the cards didn't move with it")
        keep("switcher-favorites-many")
    }
}
