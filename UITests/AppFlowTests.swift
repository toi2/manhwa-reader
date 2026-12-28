import XCTest

/// Walks through the app like a person and saves a picture of every screen.
final class AppFlowTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func wait(_ element: XCUIElement, _ seconds: Double = 30) {
        if !element.waitForExistence(timeout: seconds) { snap("missing"); XCTFail("Not found: \(element)") }
    }

    /// A tap can get lost while the app is still opening, so this checks that the tab changed.
    private func openTab(_ name: String) {
        let tab = app.tabBars.buttons[name]
        wait(tab)
        for _ in 0..<3 {
            tab.tap()
            sleep(1)
            if tab.isSelected { return }
        }
        snap("missing")
        XCTFail("Could not open the \(name) tab")
    }

    func testReadAComic() {
        app.launchArguments = ["-inMemory"]
        app.launch()
        snap("01-library-empty")

        openTab("Browse")
        wait(app.buttons["Sources"])
        app.buttons["Sources"].firstMatch.tap()
        wait(app.staticTexts["Pepper&Carrot"])
        snap("02-browse")
        app.staticTexts["Pepper&Carrot"].firstMatch.tap()
        let card = app.buttons["mangaCard"].firstMatch
        wait(card)
        sleep(3)
        card.tap()
        wait(app.buttons["chapterRow"].firstMatch)
        sleep(2)
        snap("03-details")

        app.buttons["Add to Library"].firstMatch.tap()
        wait(app.buttons["Reading"])
        app.buttons["Reading"].tap()
        snap("04-categories")
        app.navigationBars.buttons["Add"].tap()
        wait(app.buttons["In Library"].firstMatch)

        app.buttons["resumeButton"].tap()
        let pages = app.collectionViews["readerPages"]
        wait(pages)
        wait(app.images["Page 1"])
        sleep(5)
        snap("05-reader-start")
        for i in 0..<4 { pages.swipeUp(); sleep(1); if i == 1 { snap("06-reader-scrolled") } }
        pages.tap()
        wait(app.buttons["closeReader"])
        sleep(1)
        snap("07-reader-menu")
        app.buttons["Next chapter"].tap()
        sleep(5)
        snap("08-next-chapter")
        app.buttons["Reader settings"].tap()
        sleep(1)
        snap("09-reader-settings")
        app.buttons["Reading mode, Default (Webtoon)"].firstMatch.tap()
        wait(app.buttons["Left to right"].firstMatch)
        sleep(1)
        app.buttons["Left to right"].firstMatch.tap()
        sleep(1)
        snap("09b-mode-chosen")
        wait(app.buttons["Reading mode, Left to right"], 5)
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        sleep(2)
        if !app.buttons["closeReader"].isHittable { pages.tap(); sleep(1) }
        snap("10-paged")
        app.buttons["closeReader"].tap()
        sleep(1)
        snap("11-details-after")

        openTab("Library")
        sleep(1)
        snap("12-library")
        app.buttons["My files"].firstMatch.tap()
        wait(app.buttons["Choose files or folders"])
        snap("12a-my-files")
        app.navigationBars.buttons.firstMatch.tap()
        openTab("Browse")
        app.tabBars.buttons["Browse"].tap()
        sleep(1)
        app.tabBars.buttons["Browse"].tap()
        wait(app.buttons["Migrate"])
        app.buttons["Migrate"].tap()
        wait(app.buttons["Move several series"].firstMatch)
        snap("12b-migrate")
        app.buttons["Move several series"].firstMatch.tap()
        wait(app.buttons["Find matches"])
        app.buttons["Find matches"].tap()
        sleep(5)
        snap("12c-migrate-several")
        openTab("History")
        wait(app.buttons["Resume"].firstMatch)
        snap("13-history")
        openTab("Updates")
        snap("14-updates")
        openTab("More")
        snap("15-more")
        app.buttons["MyAnimeList"].firstMatch.tap()
        sleep(1)
        snap("15b-mal")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Statistics"].firstMatch.tap()
        sleep(1)
        snap("16-statistics")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Data and storage"].firstMatch.tap()
        sleep(1)
        snap("17-data")
        app.buttons["Import from MyAnimeList"].firstMatch.tap()
        sleep(1)
        snap("18-mal-login")
    }

    func testMangaDexAndExtensions() {
        app.launchArguments = ["-inMemory", "-theme", "dark", "-amoled", "YES"]
        app.launch()
        openTab("Browse")
        wait(app.buttons["Sources"])
        app.buttons["Sources"].firstMatch.tap()
        wait(app.staticTexts["MangaDex"])
        app.staticTexts["MangaDex"].firstMatch.tap()
        wait(app.buttons["mangaCard"].firstMatch)
        sleep(6)
        snap("20-mangadex")
        app.buttons.matching(identifier: "mangaCard").element(boundBy: 1).tap()
        sleep(6)
        snap("21-mangadex-details")
        if app.buttons["resumeButton"].exists {
            app.buttons["resumeButton"].tap()
            wait(app.images["Page 1"])
            sleep(6)
            for _ in 0..<3 { app.collectionViews["readerPages"].swipeUp(); sleep(1) }
            sleep(3)
            snap("21b-mangadex-reader")
            app.collectionViews["readerPages"].tap()
            wait(app.buttons["closeReader"])
            app.buttons["closeReader"].tap()
            sleep(1)
        }
        openTab("Browse")
        app.tabBars.buttons["Browse"].tap()
        wait(app.buttons["Extensions"])
        app.buttons["Extensions"].tap()
        sleep(4)
        snap("22-extensions")
        openTab("More")
        app.buttons["Settings"].firstMatch.tap()
        app.buttons["Appearance"].firstMatch.tap()
        sleep(1)
        snap("23-appearance")
    }

    /// Opens Pepper&Carrot in a page-by-page mode and turns pages in the given direction.
    private func readPaged(_ mode: String, forward: (XCUIElement) -> Void) {
        app.launchArguments = ["-inMemory", "-readerMode", mode]
        app.launch()
        openTab("Browse")
        wait(app.buttons["Sources"])
        app.buttons["Sources"].firstMatch.tap()
        wait(app.staticTexts["Pepper&Carrot"])
        app.staticTexts["Pepper&Carrot"].firstMatch.tap()
        wait(app.buttons["mangaCard"].firstMatch)
        app.buttons["mangaCard"].firstMatch.tap()
        wait(app.buttons["resumeButton"])
        app.buttons["Download"].firstMatch.tap()
        wait(app.buttons["Downloaded"].firstMatch, 90)
        snap("30-\(mode)-downloaded")
        app.buttons["resumeButton"].tap()
        let pages = app.collectionViews["readerPages"]
        wait(pages)
        wait(app.staticTexts["1 / 5"])
        forward(pages)
        wait(app.staticTexts["2 / 5"], 10)
        sleep(2)
        snap("31-\(mode)-page-2")
        // Tapping the forward side turns the page too.
        pages.coordinate(withNormalizedOffset: CGVector(dx: mode == "rightToLeft" ? 0.1 : 0.9, dy: 0.5)).tap()
        wait(app.staticTexts["3 / 5"], 10)
        pages.doubleTap()
        sleep(2)
        snap("32-\(mode)-zoomed")
    }

    func testLeftToRight() { readPaged("leftToRight") { $0.swipeLeft() } }
    func testRightToLeft() { readPaged("rightToLeft") { $0.swipeRight() } }

    func testWebtoon() {
        app.launchArguments = ["-inMemory"]
        app.launch()
        openTab("Browse")
        wait(app.buttons["Sources"])
        app.buttons["Sources"].firstMatch.tap()
        wait(app.staticTexts["WEBTOON"])
        app.staticTexts["WEBTOON"].firstMatch.tap()
        wait(app.buttons["Open WEBTOON"])
        snap("40-webtoon-help")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("https://www.webtoons.com/en/fantasy/tower-of-god/list?title_no=95\n")
        wait(app.buttons["mangaCard"].firstMatch)
        sleep(2)
        snap("41-webtoon-found")
        app.buttons["mangaCard"].firstMatch.tap()
        wait(app.buttons["chapterRow"].firstMatch)
        sleep(2)
        snap("42-webtoon-series")
        app.buttons["chapterRow"].firstMatch.tap()
        sleep(8)
        snap("43-webtoon-episode")
        wait(app.buttons["closeWebChapter"])
        let page = app.webViews.firstMatch
        wait(page)
        for _ in 0..<6 { page.swipeUp() }
        sleep(3)
        snap("43b-webtoon-full-screen")
        XCTAssertFalse(app.buttons["closeWebChapter"].exists, "The bars should hide while reading")
        // A slow drag back shows the bars without flying to the top.
        for _ in 0..<3 where !app.buttons["closeWebChapter"].exists {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 260)), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
        wait(app.buttons["closeWebChapter"])
        sleep(3)
        let before = app.staticTexts["webChapterName"].label
        snap("43c-webtoon-before-closing")
        XCTAssertTrue(before.contains("Page "), "The page should be shown: \(before)")
        XCTAssertFalse(before.contains("Page 1 of"), "The test should be deep in the episode: \(before)")
        app.buttons["closeWebChapter"].tap()
        // The place is saved, shown in the list, and used again.
        let row = app.buttons["chapterRow"].firstMatch
        wait(row)
        sleep(1)
        snap("44-webtoon-closed")
        XCTAssertTrue(row.label.contains("Page "), "The page should be shown: \(row.label)")
        row.tap()
        wait(app.buttons["closeWebChapter"])
        sleep(15)
        snap("45-webtoon-resumed")
        // A tiny drag makes the app measure again where it really is.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 25)), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(3)
        // That drag may cross into the page before, so one page of difference is fine.
        func number(_ label: String) -> Int { Int(label.components(separatedBy: "Page ").last?.components(separatedBy: " ").first ?? "") ?? -100 }
        let after = app.staticTexts["webChapterName"].label
        XCTAssertLessThanOrEqual(abs(number(after) - number(before)), 1, "\(before) became \(after)")
    }

    func testSmartBrowser() {
        app.launchArguments = ["-inMemory"]
        app.launch()
        openTab("Browse")
        wait(app.buttons["Web"])
        app.buttons["Web"].firstMatch.tap()
        let bar = app.textFields["addressBar"]
        wait(bar)
        snap("50-web-start")
        bar.tap()
        bar.typeText("www.peppercarrot.com/en/webcomics/peppercarrot.html\n")
        wait(app.buttons["addFromWeb"], 45)
        sleep(2)
        snap("51-web-series")
        app.webViews.firstMatch.swipeUp()
        sleep(2)
        snap("51b-web-full-screen")
        XCTAssertFalse(bar.exists, "The address bar should hide while scrolling")
        for _ in 0..<4 where !bar.exists { app.webViews.firstMatch.swipeDown() }
        wait(bar)
        app.buttons["addFromWeb"].tap()
        wait(app.navigationBars["Categories"])
        snap("52-web-added")
        app.buttons["Reading"].firstMatch.tap()
        app.navigationBars["Categories"].buttons["Save"].tap()
        sleep(1)
        openTab("Library")
        app.buttons["All"].firstMatch.tap()
        sleep(2)
        snap("53-web-library")
        app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'pepper'")).firstMatch.tap()
        wait(app.buttons["resumeButton"])
        sleep(1)
        snap("54-web-details")
        app.buttons["resumeButton"].tap()
        wait(app.buttons["closeWebChapter"])
        sleep(10)
        snap("55-web-chapter")
        app.buttons["Next"].tap()
        sleep(6)
        snap("56-web-next")
        app.buttons["closeWebChapter"].tap()
    }

    private func addTowerOfGod() {
        app.launchArguments = ["-inMemory"]
        app.launch()
        openTab("Browse")
        wait(app.buttons["Sources"])
        app.buttons["Sources"].firstMatch.tap()
        wait(app.staticTexts["WEBTOON"])
        app.staticTexts["WEBTOON"].firstMatch.tap()
        wait(app.buttons["Open WEBTOON"])
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("https://www.webtoons.com/en/fantasy/tower-of-god/list?title_no=95\n")
        wait(app.buttons["mangaCard"].firstMatch)
        sleep(2)
        app.buttons["mangaCard"].firstMatch.tap()
        wait(app.buttons["chapterRow"].firstMatch)
        app.buttons["Add to Library"].firstMatch.tap()
        wait(app.buttons["Reading"])
        app.buttons["Reading"].tap()
        app.navigationBars.buttons["Add"].tap()
        wait(app.buttons["In Library"].firstMatch)
    }

    func testWebsiteOnlyDownload() {
        addTowerOfGod()
        // Downloading explains itself instead of doing nothing.
        app.navigationBars.buttons["More"].firstMatch.tap()
        wait(app.buttons["Download"].firstMatch)
        app.buttons["Download"].firstMatch.tap()
        wait(app.buttons["Next 5 unread"])
        app.buttons["Next 5 unread"].tap()
        let alert = app.alerts["These chapters cannot be downloaded"]
        XCTAssertFalse(alert.waitForExistence(timeout: 3))
        snap("60-download-notice")
    }

    /// Opens one series from the Migrate section and moves it.
    func testMigrateOne() {
        addTowerOfGod()
        app.tabBars.buttons["Browse"].tap()
        sleep(1)
        app.tabBars.buttons["Browse"].tap()
        wait(app.buttons["Web"])
        app.buttons["Web"].firstMatch.tap()
        let bar = app.textFields["addressBar"]
        wait(bar)
        bar.tap()
        bar.typeText("www.peppercarrot.com/en/webcomics/peppercarrot.html\n")
        wait(app.buttons["addFromWeb"], 45)
        app.buttons["addFromWeb"].tap()
        wait(app.navigationBars["Categories"])
        app.navigationBars["Categories"].buttons["Save"].tap()
        sleep(1)
        wait(app.buttons["Migrate"])
        app.buttons["Migrate"].tap()
        let web = app.buttons.matching(NSPredicate(format: "label CONTAINS 'peppercarrot.com'")).firstMatch
        wait(web)
        web.tap()
        sleep(8)
        snap("60-migrate-web-series")
        XCTAssertEqual(app.state, .runningForeground, "The app stopped")
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tower of God'")).firstMatch
        wait(row)
        snap("61-migrate-list")
        row.tap()
        sleep(4)
        snap("62-migrate-search")
        XCTAssertEqual(app.state, .runningForeground, "The app stopped")
        let result = app.buttons["searchResult"].firstMatch
        wait(result, 40)
        sleep(2)
        snap("63-migrate-results")
        result.tap()
        wait(app.alerts["Move this series?"])
        snap("64-migrate-confirm")
        app.alerts.buttons["Move"].tap()
        sleep(12)
        snap("65-migrate-done")
        XCTAssertEqual(app.state, .runningForeground, "The app stopped")
    }

    /// Finds the series by hand on a website that was added, and moves to it.
    func testMigrateToWebsite() {
        addTowerOfGod()
        app.tabBars.buttons["Browse"].tap()
        sleep(1)
        app.tabBars.buttons["Browse"].tap()
        wait(app.buttons["Add website"])
        app.buttons["Add website"].tap()
        let field = app.alerts.textFields.firstMatch
        wait(field)
        field.typeText("www.peppercarrot.com")
        app.alerts.buttons["Add"].tap()
        sleep(1)
        snap("70-websites")
        app.buttons["Migrate"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tower of God'")).firstMatch
        wait(row)
        row.tap()
        let site = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Search on peppercarrot.com'")).firstMatch
        for _ in 0..<4 where !site.isHittable { sleep(2); app.swipeUp() }
        snap("71-migrate-websites")
        site.tap()
        let search = app.textFields["websiteSearch"]
        wait(search)
        sleep(8)
        snap("72-website-search")
        search.tap()
        search.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 3) { app.menuItems["Select All"].tap() }
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "www.peppercarrot.com/en/webcomics/peppercarrot.html\n")
        let move = app.buttons["moveHere"]
        wait(move)
        for _ in 0..<30 where !move.isEnabled { sleep(2) }
        snap("73-website-found")
        move.tap()
        wait(app.alerts["Move this series?"])
        snap("74-website-confirm")
        app.alerts.buttons["Move"].tap()
        openTab("Library")
        wait(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Pepper'")).firstMatch)
        snap("75-website-moved")
    }
}
