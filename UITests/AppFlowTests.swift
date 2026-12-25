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

    func testReadAComic() {
        app.launchArguments = ["-inMemory"]
        app.launch()
        snap("01-library-empty")

        app.tabBars.buttons["Browse"].tap()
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
        app.buttons["Left to right"].firstMatch.tap()
        sleep(1)
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        sleep(2)
        if !app.buttons["closeReader"].isHittable { pages.tap(); sleep(1) }
        snap("10-paged")
        app.buttons["closeReader"].tap()
        sleep(1)
        snap("11-details-after")

        app.tabBars.buttons["Library"].tap()
        sleep(1)
        snap("12-library")
        app.tabBars.buttons["History"].tap()
        wait(app.buttons["Resume"].firstMatch)
        snap("13-history")
        app.tabBars.buttons["Updates"].tap()
        snap("14-updates")
        app.tabBars.buttons["More"].tap()
        snap("15-more")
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
        app.tabBars.buttons["Browse"].tap()
        wait(app.staticTexts["MangaDex"])
        app.staticTexts["MangaDex"].firstMatch.tap()
        wait(app.buttons["mangaCard"].firstMatch)
        sleep(6)
        snap("20-mangadex")
        app.buttons.matching(identifier: "mangaCard").element(boundBy: 1).tap()
        sleep(6)
        snap("21-mangadex-details")
        app.tabBars.buttons["Browse"].tap()
        app.tabBars.buttons["Browse"].tap()
        wait(app.buttons["Extensions"])
        app.buttons["Extensions"].tap()
        sleep(4)
        snap("22-extensions")
        app.tabBars.buttons["More"].tap()
        app.buttons["Settings"].firstMatch.tap()
        app.buttons["Appearance"].firstMatch.tap()
        sleep(1)
        snap("23-appearance")
    }
}
