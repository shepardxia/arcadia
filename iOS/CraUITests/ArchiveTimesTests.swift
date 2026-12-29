import CraCore
import XCTest

/// App Settings ▸ Archive Inactive Tabs with the Mac's times and Never (asked for on Discord, 23 Dec 2026).
final class ArchiveTimesTests: BrowserTestCase {
    func testAutoArchiveRemovesFilesOnlyForTabsPastTheLimit() throws {
        let fm = FileManager.default
        let data = fm.temporaryDirectory.appendingPathComponent("cra-archive-\(UUID())", isDirectory: true)
        defer { try? fm.removeItem(at: data) }
        for name in ["Snapshots", "PageHistory"] {
            try fm.createDirectory(at: data.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let now = Date()
        func tab(_ age: Int) -> MobileTab {
            MobileTab(url: Self.page("Page\(age)"), lastActive: now.addingTimeInterval(-Double(age)))
        }
        let open = tab(0), incoming = tab(100_000), oldest = tab(300_000)
        let archive = (0..<500).map { tab(200_000 + $0) }
        let seed = MobileTabsDocument(tabs: [open, incoming, oldest], selected: open.id, archived: archive)
        let file = data.appendingPathComponent("tabs.json")
        try JSONEncoder().encode(seed).write(to: file)
        func files(_ tab: MobileTab) -> [URL] {
            [data.appendingPathComponent("Snapshots/\(tab.id).jpg"), data.appendingPathComponent("PageHistory/\(tab.id).json")]
        }
        let dropped = files(oldest) + files(archive[499])
        let kept = files(incoming) + files(archive[498])
        for url in dropped + kept { try Data([42]).write(to: url) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraSearch", "NO"]
        app.launch()
        waitForPage("Page0")
        let removed = NSPredicate { _, _ in dropped.allSatisfy { !fm.fileExists(atPath: $0.path) } }
        let result = XCTWaiter().wait(for: [expectation(for: removed, evaluatedWith: nil)], timeout: 10)
        let saved = try JSONDecoder().decode(MobileTabsDocument.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.tabs.map(\.id), [open.id])
        XCTAssertEqual(saved.archived.map(\.id), [incoming.id] + archive.dropLast().map(\.id))
        XCTAssertEqual(result, .completed, "the dropped tabs left both their previews and their history on disk")
        for url in kept { XCTAssertEqual(try Data(contentsOf: url), Data([42])) }
    }

    /// Never is picked in the menu and kept in settings.json, and a tab nobody looked at for a year is still open at the
    /// next launch. The same tab with a day picked goes to the Archive.
    func testNeverKeepsAnOldTabOpen() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-archive-times-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        let settingsFile = data.appendingPathComponent("settings.json"), tabsFile = data.appendingPathComponent("tabs.json")
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let row = app.buttons["setting-archive-after"]
        scrollUntilHittable(row)
        XCTAssertEqual(row.label, "After 1 day")
        row.tap()
        let option = { (label: String) in
            self.app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'setting-archive-after'", label)).firstMatch
        }
        XCTAssertTrue(option("Never").waitForExistence(timeout: 5), "Never in the menu")
        for label in ["After 12 hours", "After 1 day", "After 7 days", "After 30 days", "After 90 days", "After 180 days"] {
            XCTAssertTrue(option(label).exists, "\(label) in the menu")
        }
        keep("archive times menu")
        option("Never").tap()
        expectation(for: NSPredicate(format: "label == 'Never'"), evaluatedWith: row)
        waitForExpectations(timeout: 5)
        keep("archive never")
        app.terminate()
        var settings = try JSONDecoder().decode(MobileSettings.self, from: Data(contentsOf: settingsFile))
        XCTAssertEqual(settings.archiveAfter, .never)

        let open = MobileTab(url: Self.page("First"), title: "First", lastActive: Date())
        let old = MobileTab(url: "https://old.invalid/", title: "Old", lastActive: Date().addingTimeInterval(-365 * 86400))
        let tabs = try JSONEncoder().encode(MobileTabsDocument(tabs: [old, open], selected: open.id, archived: []))
        for (choice, cards) in [(AutoArchiveChoice.never, 2), (.after(.twentyFourHours), 1)] {
            settings.archiveAfter = choice
            try JSONEncoder().encode(settings).write(to: settingsFile)
            try tabs.write(to: tabsFile)
            app.launchArguments = ["-CraDataDir", data.path, "-CraSearch", "NO"]
            app.launch()
            waitForPage("First")
            app.buttons["bar-tabs"].tap()
            XCTAssertTrue(app.buttons["tab-card-0"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["tab-card-1"].waitForExistence(timeout: 2), cards == 2, "\(choice): \(cards) open")
            app.terminate()
        }
    }
}
