import CraCore
import XCTest

/// The pictures of the tab row's cards (`MobileTabCarousel.pictured`).
final class TabPicturesTests: BrowserTestCase {
    /// Launches on the last of 12 tabs, each with a striped picture on disk, and opens the tab row. The first `locked`
    /// tabs are of a locked space.
    private func openRow(locked: Int = 0) throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-tab-pictures-\(UUID().uuidString)", isDirectory: true)
        let pictures = data.appendingPathComponent("Snapshots", isDirectory: true)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: data) }
        let now = Date(), space = UUID()
        let tabs = (0..<12).map { MobileTab(url: Self.page("Tab\($0)"), title: "Tab\($0)", lastActive: now, space: $0 < locked ? space : nil) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 80), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 80))
            UIColor.black.setFill()
            for y in stride(from: 0, to: 80, by: 4) { context.fill(CGRect(x: 0, y: y, width: 40, height: 2)) }
        }
        for tab in tabs { try picture.jpegData(compressionQuality: 1)?.write(to: pictures.appendingPathComponent("\(tab.id.uuidString).jpg")) }
        var document = MobileTabsDocument(tabs: tabs, selected: tabs.last?.id)
        if locked > 0 { document.lockedSpaces = [space] }
        try JSONEncoder().encode(document).write(to: data.appendingPathComponent("tabs.json"))
        app.launchArguments = ["-CraDataDir", data.path, "-CraSearch", "NO", "-CraReadCardPictures", "YES"]
        app.launch()
        waitForPage("Tab11")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["tab-card-10"].waitForExistence(timeout: 10))
        settle(app.buttons["tab-card-10"])
    }

    /// The cards that hold a picture.
    private var held: [Int] { (0..<12).filter { app.buttons["tab-card-\($0)"].value as? String == "picture" } }

    /// Along the row to its first card.
    private func swipeToFirstCard() -> XCUIElement {
        let first = app.buttons["tab-card-0"]
        // Off the screen a card's frame is empty.
        for _ in 0..<12 where first.frame.width < 100 || first.frame.minX < 20 {
            app.swipeRight()
            settle(first)
        }
        return first
    }

    /// How far apart the darkest and the lightest spot down the left part of `card` are, 0 to 255.
    private func contrast(of card: XCUIElement) throws -> Int {
        let image = try XCTUnwrap(capture()).image, frame = card.frame
        let greens = stride(from: frame.minY + 60, to: frame.midY, by: 3).map { colour(image, at: CGPoint(x: frame.minX + 40, y: $0)).g }
        return try XCTUnwrap(greens.max()) - XCTUnwrap(greens.min())
    }

    /// Opening the row gave every tab's card its picture, as large as the screen in memory. Only the cards around the
    /// one in focus hold theirs, and a card dragged in gets its own.
    func testOnlyTheCardsAroundTheOneInFocusHoldAPicture() throws {
        try openRow()
        let opened = held
        XCTAssertTrue(opened.contains(10) && opened.contains(11), "the cards on screen have their pictures: \(opened)")
        XCTAssertLessThanOrEqual(opened.count, 7, "cards far along the row hold none: \(opened)")
        let first = swipeToFirstCard(), swiped = held
        XCTAssertTrue(swiped.contains(0) && swiped.contains(1), "the cards dragged in have theirs: \(swiped)")
        XCTAssertLessThanOrEqual(swiped.count, 7, "the ones left behind let theirs go: \(swiped)")
        XCTAssertGreaterThan(try contrast(of: first), 150, "the card shows its page's picture")
        keep("tab-pictures-first-card")
    }

    /// A locked tab's card dragged in is blurred, as one that shows when the row opens.
    func testALockedTabDraggedInIsBlurred() throws {
        try openRow(locked: 3)
        let first = swipeToFirstCard()
        XCTAssertEqual(first.label, "Locked tab")
        XCTAssertLessThan(try contrast(of: first), 60, "nothing on its page can be made out")
        keep("tab-pictures-locked-card")
    }
}
