import XCTest

/// The Mac's locked spaces on the phone (Discussion #929). "Work" is locked with a pinned Inbox, "Home" is open with a
/// pinned Garden. `-CraSpaceLockAnswer` answers Face ID, which a UI test can't.
final class SpaceLockTests: BrowserTestCase {
    private static let home = "00000000-0000-0000-0000-00000000001A"

    private func sidebar(locked: Bool, inbox: String? = nil) throws -> Data {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(SpacesTests.macSidebar.utf8)) as? [String: Any])
        var spaces = try XCTUnwrap(root["spaces"] as? [[String: Any]])
        var items = try XCTUnwrap(root["items"] as? [[String: Any]])
        if let inbox, let index = items.firstIndex(where: { $0["title"] as? String == "Inbox" }) {
            items[index]["data"] = ["tab": ["_0": ["url": inbox, "savedURL": inbox, "savedTitle": "Inbox", "muted": false]]]
        }
        var other = spaces[0]
        other["id"] = Self.home
        other["title"] = "Home"
        other["symbol"] = "house"
        for (key, kind, suffix) in [("favoritesContainerID", "favorites", "C1"), ("pinnedContainerID", "pinned", "C2"), ("todayContainerID", "today", "C3")] {
            let id = "00000000-0000-0000-0000-0000000000" + suffix
            other[key] = id
            items.append(["id": id, "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
                          "children": kind == "pinned" ? ["00000000-0000-0000-0000-0000000000C4"] : [],
                          "data": ["container": ["_0": [kind: ["spaceID": Self.home]]]]])
        }
        items.append(["id": "00000000-0000-0000-0000-0000000000C4", "parentID": "00000000-0000-0000-0000-0000000000C2", "title": "Garden",
                      "children": [String](), "isUnread": false, "createdAt": "2026-11-17T09:00:00Z",
                      "data": ["tab": ["_0": ["url": Self.page("Garden"), "savedURL": Self.page("Garden"), "savedTitle": "Garden", "muted": false]]]])
        if locked { spaces[0]["locked"] = true }
        spaces.append(other)
        root["spaces"] = spaces
        root["items"] = items
        root["spaceOrder"] = spaces.compactMap { $0["id"] }
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func macFolder(locked: Bool = true, inbox: String? = nil) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try sidebar(locked: locked, inbox: inbox).write(to: folder.appendingPathComponent("sidebar.json"))
        return folder
    }

    private var pageUnlock: XCUIElement { app.buttons["locked-page-unlock"] }
    private var spaceUnlock: XCUIElement { app.buttons["space-unlock-Work"] }
    private var inbox: XCUIElement { app.buttons["space-tab-Inbox"] }

    /// Launches on "First" and opens the Spaces sheet, on Work.
    private func openSpaces(_ folder: URL, answer: String = "yes", more: [String] = []) {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", folder.path, "-CraSpaceLockAnswer", answer] + more)
        waitForPage("First")
        showSpaces()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 8), "the Spaces sheet came up")
        noThanks.tap()
    }

    private func showSpaces() {
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
    }

    private func unlockAndOpenInbox() {
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        spaceUnlock.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5), "unlocked, its tabs show")
        inbox.tap()
        waitForPage("Inbox")
    }

    private func leaveAndComeBack() {
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
    }

    private func card(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-' AND label == %@", label)).firstMatch
    }

    // promise: #929
    /// A locked space keeps its name and icon; its tabs and folders are behind Unlock, which only opens on a yes.
    func testALockedSpaceShowsUnlockInPlaceOfItsTabs() throws {
        openSpaces(try macFolder(), answer: "no,yes")
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        XCTAssertEqual(spaceUnlock.label, "Unlock “Work”")
        XCTAssertEqual(app.staticTexts["space-title"].firstMatch.label, "Work")
        XCTAssertFalse(inbox.exists)
        XCTAssertFalse(app.buttons["space-folder-Projects"].exists)
        keep("space-locked")
        spaceUnlock.tap()
        XCTAssertFalse(inbox.waitForExistence(timeout: 2), "a no leaves it locked")
        spaceUnlock.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["space-folder-Projects"].exists)
        XCTAssertFalse(spaceUnlock.exists)
    }

    // promise: #929
    /// A phone with no passcode has nothing to ask for: Unlock opens the space, so nobody is locked out.
    func testWithoutAPasscodeUnlockJustOpens() throws {
        openSpaces(try macFolder(), answer: "noPasscode")
        unlockAndOpenInbox()
    }

    // promise: #2866
    /// The rename box has a tab's name in it: it goes with the tabs as the space locks.
    func testTheRenameBoxGoesAsTheSpaceLocks() throws {
        openSpaces(try macFolder())
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        spaceUnlock.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        inbox.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["space-tab-edit"].waitForExistence(timeout: 5))
        app.buttons["space-tab-edit"].tap()
        XCTAssertTrue(app.alerts.textFields.firstMatch.waitForExistence(timeout: 5))
        leaveAndComeBack()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5), "the box is gone")
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        XCTAssertFalse(inbox.exists)
        keep("rename-box-locked")
    }

    // promise: #929
    /// A tab opened from the space locks with it as Cra is left: Unlock stands in place of its page, and its card in the
    /// tab switcher says nothing. Unlock brings the page back as it was.
    func testATabFromTheSpaceLocksWithIt() throws {
        openSpaces(try macFolder())
        unlockAndOpenInbox()
        leaveAndComeBack()
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["locked-page-title"].label, "“Work” is locked")
        XCTAssertFalse(app.webViews.staticTexts["Inbox"].exists)
        keep("page-locked")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(card("Locked tab").waitForExistence(timeout: 5))
        XCTAssertFalse(card("Inbox").exists)
        XCTAssertTrue(card("First").exists, "a tab from no space shows as before")
        sleep(3)
        keep("tab-switcher-locked")
        card("Locked tab").tap()
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 5))
        pageUnlock.tap()
        waitForPage("Inbox")
        XCTAssertFalse(pageUnlock.exists)
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(card("Inbox").waitForExistence(timeout: 5), "open, its card has its title again")
    }

    // promise: #929
    /// The tabs of a space with a lock stay locked over a relaunch, from the first frame.
    func testATabFromTheSpaceIsLockedAfterARelaunch() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-lock-data-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: data) }
        let folder = try macFolder()
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO",
                               "-CraSyncDir", folder.path, "-CraSpaceLockAnswer", "yes"]
        app.launch()
        waitForPage("First")
        showSpaces()
        XCTAssertTrue(app.buttons["share-prompt-no-thanks"].waitForExistence(timeout: 8))
        app.buttons["share-prompt-no-thanks"].tap()
        unlockAndOpenInbox()
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.terminate()
        // No sidebar to read this time: which spaces have a lock is known from the last one.
        app.launchArguments = ["-CraDataDir", data.path, "-CraSearch", "NO", "-CraSpaceLockAnswer", "yes"]
        app.launch()
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 8))
        XCTAssertFalse(app.webViews.staticTexts["Inbox"].exists)
        pageUnlock.tap()
        waitForPage("Inbox")
    }

    // promise: #929
    /// Another space on screen locks the open one, in the sheet and through a tab that came from it; the sheet opens on the
    /// space of the tab on screen, which keeps that one open.
    func testAnotherSpaceLocksTheOpenOne() throws {
        openSpaces(try macFolder())
        unlockAndOpenInbox()
        showSpaces()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5), "the sheet opens on the tab's own space, still open")
        app.buttons["space-icon-Home"].tap()
        XCTAssertTrue(app.buttons["space-tab-Garden"].waitForExistence(timeout: 5))
        app.buttons["space-icon-Work"].tap()
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5), "locked by Home coming up")
        app.buttons["space-icon-Home"].tap()
        app.buttons["space-tab-Garden"].tap()
        waitForPage("Garden")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(card("Locked tab").waitForExistence(timeout: 5))
        XCTAssertTrue(card("Garden").exists, "a space without a lock keeps its tabs in sight")
    }

    // promise: #929
    /// Anywhere else in Cra the space stays open for 15 minutes, here run 300 times as fast.
    func testTheSpaceLocksAfterFifteenMinutesElsewhere() throws {
        openSpaces(try macFolder(), more: ["-CraSpaceLockSpeed", "300"])
        unlockAndOpenInbox()
        sleep(5)
        XCTAssertFalse(pageUnlock.exists, "its own page on screen, it stays open")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(card("Inbox").waitForExistence(timeout: 2), "open at first")
        XCTAssertTrue(card("Locked tab").waitForExistence(timeout: 8), "the card locks where it is")
    }

    // promise: #929
    /// The search finds the space's tabs only while it is open, and a tab it opens from there locks with the space.
    func testSearchLeavesALockedSpacesTabsOut() throws {
        // A web page: search offers no data: address, locked or not.
        openSpaces(try macFolder(inbox: fixtureBase + "/source"))
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        app.buttons["spaces-close"].tap()
        XCTAssertTrue(card("First").waitForExistence(timeout: 5))
        card("First").tap()
        // A first search puts the sample questions away for good; the Mac's tabs are under the empty field from then on.
        openTab("Second")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Inbox' AND identifier != 'search-field'")).firstMatch
        let garden = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Garden' AND identifier != 'search-field'")).firstMatch
        XCTAssertTrue(garden.waitForExistence(timeout: 5), "the rows under the field have the open space's tabs")
        XCTAssertFalse(row.exists)
        field.typeText("Inbo")
        XCTAssertFalse(row.waitForExistence(timeout: 2))
        keep("search-locked")
    }

    // promise: #929
    /// A lock added or removed on the Mac reaches a phone with Cra open, whatever is on screen.
    func testALockChangedOnTheMacIsFollowedWhileCraIsOpen() throws {
        let folder = try macFolder(locked: false)
        openSpaces(folder)
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        inbox.tap()
        waitForPage("Inbox")
        let file = folder.appendingPathComponent("sidebar.json")
        try sidebar(locked: true).write(to: file, options: .atomic)
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 8), "locked on the Mac, its tab locks here")
        try sidebar(locked: false).write(to: file, options: .atomic)
        waitForPage("Inbox")
        XCTAssertFalse(pageUnlock.exists)
        showSpaces()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        try sidebar(locked: true).write(to: file, options: .atomic)
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 8), "and the sheet follows while it is up")
        XCTAssertFalse(inbox.exists)
    }

    // promise: #929
    /// A tab opened from one of its tabs is the space's too, and locks with it.
    func testATabOpenedFromTheSpacesPageLocksToo() throws {
        openSpaces(try macFolder(inbox: fixtureBase + "/source"))
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        spaceUnlock.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        inbox.tap()
        waitForPage("Popup Source")
        app.webViews.buttons.firstMatch.tap()
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-2"].waitForExistence(timeout: 8), "it opened in a tab of its own")
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        let locked = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-' AND label == 'Locked tab'"))
        XCTAssertTrue(locked.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(locked.count, 2, "the space's tab and the one opened from it")
    }

    // promise: #929
    /// A page of the space picked while another tab's address is edited loads in that tab, which locks with the space then.
    func testAPageOfTheSpaceLoadedInAnotherTabLocksToo() throws {
        openSpaces(try macFolder(inbox: fixtureBase + "/source"))
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        spaceUnlock.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        app.buttons["spaces-close"].tap()
        XCTAssertTrue(card("First").waitForExistence(timeout: 5))
        card("First").tap()
        waitForPage("First")
        app.buttons["bar-menu"].tap()
        XCTAssertTrue(app.staticTexts["menu-host"].waitForExistence(timeout: 5))
        app.staticTexts["menu-host"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("Inbo")
        let row = app.scrollViews["suggestion-list"].staticTexts["Inbox"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the open space's tab is offered")
        row.tap()
        waitForPage("Popup Source")
        leaveAndComeBack()
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.staticTexts["Popup Source"].exists)
    }

    // promise: #929
    /// The last tab closed while it is locked takes Unlock with it: the empty home has nothing to unlock.
    func testClosingTheLastTabWhileLockedLeavesNoUnlock() throws {
        openSpaces(try macFolder())
        unlockAndOpenInbox()
        leaveAndComeBack()
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 5))
        app.buttons["bar-tabs"].tap()
        for name in ["First", "Locked tab"] {
            XCTAssertTrue(card(name).waitForExistence(timeout: 5))
            waitForStillFrame(card(name))
            card(name).swipeUp(velocity: .fast)
        }
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        keep("search-after-locked-tab")
        XCTAssertFalse(pageUnlock.exists, "the search's backdrop shows no Unlock")
        app.otherElements["search-dismiss"].firstMatch.tap()
        XCTAssertTrue(app.textFields["search-field"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(pageUnlock.exists)
    }

    // promise: #929
    /// Sound stops as the space locks and stays stopped once it opens again.
    func testSoundPausesWhenTheSpaceLocks() throws {
        openSpaces(try macFolder(inbox: fixtureBase + "/sound"))
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        spaceUnlock.tap()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        inbox.tap()
        waitForPage("Sound")
        app.webViews.buttons["Play"].firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["playing"].waitForExistence(timeout: 5))
        showSpaces()
        XCTAssertTrue(inbox.waitForExistence(timeout: 5))
        app.buttons["space-icon-Home"].tap()
        app.buttons["spaces-close"].tap()
        XCTAssertTrue(card("Locked tab").waitForExistence(timeout: 5))
        keep("card-blurred")
        card("Locked tab").tap()
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 5))
        pageUnlock.tap()
        XCTAssertTrue(app.webViews.staticTexts["paused"].waitForExistence(timeout: 5))
    }

    // promise: #929
    /// The app switcher's card is covered over a space with a lock and over its tabs, and not over another page.
    func testTheAppSwitcherIsCoveredOverALockedSpace() throws {
        openSpaces(try macFolder(), more: ["-CraTracePrivacyCover", "YES"])
        let trace = app.descendants(matching: .any)["privacy-cover-trace"]
        unlockAndOpenInbox()
        openAppSwitcher()
        keep("app-switcher-locked")
        let covered = screenColour(x: 0.8, y: 0.35)
        XCTAssertLessThan(covered.r + covered.g + covered.b, 60, "its page is covered: \(covered)")
        app.activate()
        leaveAndComeBack()
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 5))
        XCTAssertEqual(trace.value as? String, "at background: covered")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(card("First").waitForExistence(timeout: 5))
        card("First").tap()
        waitForPage("First")
        leaveAndComeBack()
        waitForPage("First")
        XCTAssertEqual(trace.value as? String, "at background: shown", "another page keeps its picture")
    }

    /// The same screens in Dark, for a person to look at.
    func testLockedScreensInDark() throws {
        openSpaces(try macFolder(), more: ["-CraAppearance", "dark"])
        XCTAssertTrue(spaceUnlock.waitForExistence(timeout: 5))
        keep("space-locked-dark")
        unlockAndOpenInbox()
        leaveAndComeBack()
        XCTAssertTrue(pageUnlock.waitForExistence(timeout: 5))
        keep("page-locked-dark")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(card("Locked tab").waitForExistence(timeout: 5))
        sleep(3)
        keep("tab-switcher-locked-dark")
        openAppSwitcher()
        keep("app-switcher-locked-dark")
    }

    private func openAppSwitcher() {
        let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.998))
            .press(forDuration: 0.05, thenDragTo: spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)),
                   withVelocity: .slow, thenHoldForDuration: 1.5)
        sleep(2)
    }
}
