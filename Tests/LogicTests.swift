import SwiftData
import WebKit
import XCTest
@testable import ManhwaReader

@MainActor
final class LogicTests: XCTestCase {
    override func setUp() async throws {
        for manga in try Store.context.fetch(FetchDescriptor<Manga>()) { Store.context.delete(manga) }
        Store.save()
        AppSettings.shared.incognito = false
    }

    private func series(_ id: String, source: String = "mangadex", chapters: ClosedRange<Int> = 1...5) -> Manga {
        let manga = Library.manga(for: SManga(id: id, title: "Series \(id)"), sourceID: source)
        for n in chapters {
            let c = Chapter(mangaKey: manga.key, remoteID: "c\(n)", name: "Chapter \(n)")
            Store.context.insert(c)
            c.manga = manga
            c.number = Double(n)
            c.sourceOrder = chapters.upperBound - n
        }
        manga.recount()
        return manga
    }

    func testChapterNumbers() {
        XCTAssertEqual("Chapter 12.5: The End".chapterNumber, 12.5)
        XCTAssertEqual("Vol. 2 Ch. 7".chapterNumber, 7)
        XCTAssertEqual("Episode 39: The Tavern".chapterNumber, 39)
        XCTAssertNil("Prologue".chapterNumber)
    }

    func testReadingAndResume() {
        let manga = series("a")
        XCTAssertEqual(Library.resumeChapter(manga)?.number, 1)
        Library.setRead(manga.chapters.filter { $0.number <= 2 }, true)
        XCTAssertEqual(manga.unreadCount, 3)
        XCTAssertEqual(Library.resumeChapter(manga)?.number, 3)
        let fourth = manga.chapters.first { $0.number == 4 }!
        fourth.lastPage = 6
        XCTAssertEqual(Library.resumeChapter(manga)?.number, 4)
    }

    func testBackupRoundTrip() throws {
        let manga = series("b")
        Library.add(manga, to: [Store.category(named: "Reading")])
        let first = manga.chapters.first { $0.number == 1 }!
        Library.setRead([first], true)
        Library.recordHistory(first)
        let data = try Backup.export()
        Store.context.delete(manga)
        Store.save()
        XCTAssertEqual(try Backup.restore(data), 1)
        let back = try XCTUnwrap(Store.manga("mangadex|b"))
        XCTAssertTrue(back.inLibrary)
        XCTAssertEqual(back.totalCount, 5)
        XCTAssertEqual(back.unreadCount, 4)
        XCTAssertEqual(back.categories.map(\.name), ["Reading"])
        XCTAssertNotNil(back.chapters.first { $0.number == 1 }?.history)
        // Restoring twice must not create copies.
        _ = try Backup.restore(data)
        XCTAssertEqual(back.chapters.count, 5)
    }

    func testBackupRejectsOtherFiles() {
        XCTAssertThrowsError(try Backup.restore(Data("{}".utf8)))
        XCTAssertThrowsError(try MihonBackup.candidates(Data([0x1f, 0x8b, 8, 0, 1])))
    }

    func testMihonBackup() throws {
        let file = Data(base64Encoded: "H4sIAAAAAAAC/+Pax8gxf/eM6+uXnr+uJKStn5uYl56ob2yUYm6WYmipa5FoYKprkpJkoGuZlmykm2qQZGBmYpGWapliIMUbnJ+Tr+CTWpaak5mX3sSowMWln5yRWFCSWqRfIcTpDGEqGCowajD4MjA02DcxKqEo4YYr0QMpYvQ9e6bHHqc5RgoMYHMYHDoYGSYxsnMwLmCbsZWdS4qDVYhJv0KK3y+/RCFRIS2xLL+0KLMkdQEbgxA3F3tQamIK0HkCDKvYRLg4fEHec0mtEID7GQBin83tAQEAAA==")!
        let list = try MihonBackup.candidates(file)
        XCTAssertEqual(list.count, 1)
        let item = try XCTUnwrap(list.first)
        XCTAssertEqual(item.title, "Solo Leveling")
        XCTAssertEqual(item.category, "Reading")
        XCTAssertEqual(item.readNumbers, [1, 1.1])
        XCTAssertEqual(item.bookmarks, [1.1])
        XCTAssertEqual(item.malID, 121_496)
        XCTAssertEqual(item.direct?.id, "32d76d19-8a05-4db0-9fc2-e0b0648fe9d0")
    }

    func testTitleMatching() {
        XCTAssertEqual(Importer.similarity("Solo Leveling", "solo-leveling!"), 1)
        XCTAssertLessThan(Importer.similarity("Solo Leveling", "Solo Leveling: Ragnarok"), 0.8)
        let c = ImportCandidate(id: "1", title: "Same name", detail: "", malID: 5)
        XCTAssertEqual(Importer.score(c, SManga(id: "x", title: "Same name", malID: 6)), 0)
        XCTAssertEqual(Importer.score(c, SManga(id: "x", title: "Other", malID: 5)), 1)
    }

    func testRepositories() throws {
        let native = #"{"name":"Mine","sources":[{"id":"x","name":"X","lang":"en","version":"1","type":"js","url":"x.js"}]}"#
        let a = try RepoParser.parse(Data(native.utf8), repoURL: "https://example.com/repo/index.json")
        XCTAssertEqual(a.items.first?.codeURL, "https://example.com/repo/x.js")
        let mihon = #"[{"name":"Tachiyomi: Some Site","pkg":"a.b","apk":"a.apk","lang":"ko","code":1,"version":"1.4.1","nsfw":1,"sources":[{"name":"Some Site","lang":"ko","id":"1","baseUrl":"https://example.com"}]}]"#
        let b = try RepoParser.parse(Data(mihon.utf8), repoURL: "https://example.com/index.min.json").items.first
        XCTAssertEqual(b?.name, "Some Site")
        XCTAssertEqual(b?.kind, .mihon)
        XCTAssertEqual(b?.nsfw, true)
        XCTAssertThrowsError(try RepoParser.parse(Data("hi".utf8), repoURL: "https://example.com"))
    }

    func testPluginEngine() async throws {
        let code = """
        var source = {
          popular: function (page) {
            var rows = html.select('<ul><li><a href="/a">One</a></li><li><a href="/b">Two</a></li></ul>', 'li a');
            return { items: rows.map(function (r) { return { id: r.attr.href, title: r.text }; }), hasNext: page < 2 };
          },
          search: function () { throw new Error('nope'); }
        };
        """
        let source = JSSource(name: "Test", code: code)
        let result = try await source.popular(page: 1)
        XCTAssertEqual(result.items.map(\.title), ["One", "Two"])
        XCTAssertEqual(result.items.first?.id, "/a")
        XCTAssertTrue(result.hasNext)
        do { _ = try await source.search("x", page: 1); XCTFail("Should fail") } catch { XCTAssertTrue(error.localizedDescription.contains("nope")) }
        let again = try await source.popular(page: 2)
        XCTAssertFalse(again.hasNext)
    }

    func testTrackingOnlyMovesForward() {
        let manga = series("t", chapters: 1...10)
        let record = TrackingRecord(malID: 1, title: "t")
        Store.context.insert(record)
        manga.tracking = record
        record.progress = 5
        record.totalChapters = 10
        Tracker.shared.chapterFinished(manga, number: 3)
        XCTAssertEqual(record.progress, 5)
        Tracker.shared.chapterFinished(manga, number: 10)
        XCTAssertEqual(record.progress, 10)
        XCTAssertEqual(record.status, .completed)
    }

    func testLiveSources() async throws {
        let dex = MangaDexSource()
        let popular = try await dex.popular(page: 1)
        XCTAssertFalse(popular.items.isEmpty)
        let found = try await dex.search("Who Made Me a Princess", page: 1)
        XCTAssertFalse(found.items.isEmpty)
        SourceManager.shared.prepare()
        let pepper = try SourceManager.shared.source("peppercarrot")
        let id = try await pepper.popular(page: 1).items[0].id
        let manga = Library.manga(for: SManga(id: id, title: "Pepper"), sourceID: "peppercarrot")
        try await Library.refresh(manga)
        XCTAssertGreaterThan(manga.totalCount, 30)
        let pages = try await pepper.pages(manga.chapters[0].remoteID)
        XCTAssertGreaterThan(pages.count, 2)
    }

    func testWebtoonFeed() async throws {
        SourceManager.shared.prepare()
        let source = try SourceManager.shared.source("webtoon")
        let none = try await source.search("solo leveling", page: 1)
        XCTAssertTrue(none.items.isEmpty)
        let link = "https://www.webtoons.com/en/fantasy/tower-of-god/season-3-ep-234/viewer?title_no=95&episode_no=652"
        let found = try await source.search(link, page: 1).items
        XCTAssertEqual(found.first?.title, "Tower of God")
        XCTAssertNotNil(found.first?.cover)
        let manga = Library.manga(for: try XCTUnwrap(found.first), sourceID: "webtoon")
        // An episode that has already dropped out of the feed must be kept.
        let old = Chapter(mangaKey: manga.key, remoteID: "1", name: "Ep. 0")
        Store.context.insert(old)
        old.manga = manga
        old.number = 1
        old.read = true
        old.externalURL = "https://www.webtoons.com"
        try await Library.refresh(manga)
        // The feed has 20 episodes. Older ones come from their numbers.
        XCTAssertGreaterThan(manga.totalCount, 600)
        XCTAssertEqual(Set(manga.chapters.map(\.number)).count, manga.totalCount)
        XCTAssertEqual(manga.chapters.first { $0.number == 1 }?.name, "Ep. 0")
        XCTAssertTrue(manga.chapters.first { $0.number == 12 }?.externalURL?.hasSuffix("title_no=95&episode_no=12") == true)
        XCTAssertTrue(manga.chapters.contains { $0.remoteID == "1" && $0.read })
        XCTAssertTrue(manga.chapters.allSatisfy { $0.externalURL?.hasPrefix("https://www.webtoons.com") == true })
        XCTAssertNotNil(Library.resumeChapter(manga))
    }

    func testMigration() async throws {
        SourceManager.shared.prepare()
        // The same comic on a pretend old source, partly read.
        let old = series("pepper-old", source: "old", chapters: 1...6)
        old.title = "Pepper & Carrot"
        Library.add(old, to: [Store.category(named: "Reading")])
        Library.setRead(old.chapters.filter { $0.number <= 3 }, true)
        Library.setBookmarked(old.chapters.filter { $0.number == 2 }, true)
        old.chapters.first { $0.number == 4 }?.lastPage = 2
        let record = TrackingRecord(malID: 7, title: "x")
        Store.context.insert(record)
        old.tracking = record

        let migrator = Migrator()
        migrator.load(target: "peppercarrot")
        await migrator.findMatches(on: "peppercarrot")
        let row = try XCTUnwrap(migrator.rows.first)
        XCTAssertEqual(row.state, .found)
        XCTAssertTrue(row.selected)
        await migrator.moveSelected(to: "peppercarrot")
        XCTAssertEqual(migrator.rows.first?.state, .moved)

        let new = try XCTUnwrap(Store.manga("peppercarrot|pepper-and-carrot"))
        XCTAssertTrue(new.inLibrary)
        XCTAssertFalse(old.inLibrary)
        XCTAssertEqual(new.readCount, 3)
        XCTAssertEqual(new.bookmarkCount, 1)
        XCTAssertEqual(new.chapters.first { $0.number == 4 }?.lastPage, 2)
        XCTAssertEqual(new.categories.map(\.name), ["Reading"])
        XCTAssertEqual(new.tracking?.malID, 7)
    }

    func testMigrationKeepsProgressWhenTargetIsEmpty() async throws {
        SourceManager.shared.prepare()
        let old = series("solo", source: "old")
        Library.add(old, to: [])
        Library.setRead(old.chapters, true)
        let empty = SourceRecord(id: "empty", name: "Empty", lang: "en", version: "1", kind: .js)
        empty.code = "var source = { details: function (id) { return { id: id, title: 'Solo' }; }, chapters: function () { return []; } };"
        empty.trusted = true
        Store.context.insert(empty)
        defer { SourceManager.shared.uninstall(empty) }
        do {
            _ = try await Library.migrate(old, to: SManga(id: "x", title: "Solo"), sourceID: "empty")
            XCTFail("Should refuse")
        } catch { XCTAssertTrue(error.localizedDescription.contains("no chapters")) }
        XCTAssertTrue(old.inLibrary)
        XCTAssertEqual(old.readCount, 5)
    }

    func testListProgressReachesLibrary() {
        let manga = series("mal", source: "webtoon", chapters: 1...20)
        manga.title = "Tower of God"
        Library.add(manga, to: [])
        var other = MALManga(id: 1, title: "Tower of Gods")
        other.my_list_status = .init(status: "reading", num_chapters_read: 19)
        var item = MALManga(id: 2, title: "Sin-ui Tap")
        item.alternative_titles = .init(synonyms: [], en: "Tower of God")
        item.my_list_status = .init(status: "reading", num_chapters_read: 12)
        let match = Tracker.match(manga, in: [other, item])
        XCTAssertEqual(match?.id, 2)
        Tracker.shared.link(manga, to: match!)
        XCTAssertEqual(manga.readCount, 12)
        XCTAssertEqual(Library.resumeChapter(manga)?.number, 13)
        XCTAssertEqual(manga.tracking?.needsSync, false)
    }

    func testSeriesPageDetection() async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 800), configuration: await AdBlocker.configuration())
        let rows = (1...12).map { "<li><a href='/manga/my-hero/chapter-\($0)/'>Chapter \($0)<span> 2 days ago</span></a></li>" }.joined()
        let others = (1...20).map { "<a href='/manga/other-\($0)/chapter-5/'>Other \($0) Chapter 5</a>" }.joined()
        webView.loadHTMLString("""
        <html><head><title>x</title><meta property="og:title" content="My Hero"><meta property="og:image" content="/c.jpg">
        <meta property="og:description" content="About a hero"></head><body><h1>Hero</h1><a href="/about">About</a>
        <ul>\(rows)</ul><aside>\(others)</aside><a href="https://elsewhere.com/chapter-3">Chapter 3</a></body></html>
        """, baseURL: URL(string: "https://example.com/manga/my-hero/"))
        var found: WebSeries?
        for _ in 0..<20 where found?.chapters.isEmpty != false {
            try await Task.sleep(for: .milliseconds(300))
            found = try? await SmartWebExtractor.series(in: webView)
        }
        let series = try XCTUnwrap(found)
        XCTAssertEqual(series.title, "My Hero")
        XCTAssertEqual(series.cover, "https://example.com/c.jpg")
        XCTAssertEqual(series.synopsis, "About a hero")
        XCTAssertEqual(series.chapters.map(\.number), (1...12).reversed().map(Double.init))
        let manga = Library.save(series)
        XCTAssertEqual(manga.sourceID, "web:example.com")
        XCTAssertEqual(manga.totalCount, 12)
        XCTAssertEqual(Library.resumeChapter(manga)?.number, 1)
    }

    func testAdBlocker() async throws {
        let list = try await AdBlocker.ruleList()
        XCTAssertNotNil(list)
        XCTAssertTrue(AdBlocker.isAd(URL(string: "https://ad.doubleclick.net/x")))
        XCTAssertFalse(AdBlocker.isAd(URL(string: "https://notdoubleclick.net/x")))
    }

    func testLocalImport() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appending(path: "Chapter 3"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zip = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAIALtFml3auw8kSQAAAEkAAAAKAAAAcGFnZTEwLnBuZ+sM8HPn5ZLiYmBg4PX0cAliYGBgAWEOJgYGBrXJnJoMDAwCni6OIRVzkhMSfvS3dDxiYOjbzP9x82J9YwYGBgZPVz+XdU4JTQBQSwMEFAAAAAgAu0WaXRDVeq5IAAAASAAAAAkAAABwYWdlMi5wbmfrDPBz5+WS4mJgYOD19HAJYmBgYAFhDiYGBga1yZyaDAwM/J4ujiEVc5ITfpxvcDhSyDBvMf/H1O0pHAwMDAyern4u65wSmgBQSwMEFAAAAAgAu0WaXdtm0WlLAAAASgAAAAkAAABwYWdlMS5wbmfrDPBz5+WS4mJgYOD19HAJYmBgYAFhDiYGBga1yZyaDAwMgp4ujiEVc5J/nD/A4M4hFsfHsG4y/8dlUzyUGRgYGDxd/VzWOSU0AQBQSwMEFAAAAAgAu0WaXYMW3IwDAAAAAQAAABIAAABfX01BQ09TWC9wYWdlMS5wbmerAABQSwMEFAAAAAgAu0WaXawqk9gEAAAAAgAAAAkAAABub3Rlcy50eHTLyAQAUEsBAhQDFAAAAAgAu0WaXdq7DyRJAAAASQAAAAoAAAAAAAAAAAAAAIABAAAAAHBhZ2UxMC5wbmdQSwECFAMUAAAACAC7RZpdENV6rkgAAABIAAAACQAAAAAAAAAAAAAAgAFxAAAAcGFnZTIucG5nUEsBAhQDFAAAAAgAu0WaXdtm0WlLAAAASgAAAAkAAAAAAAAAAAAAAIAB4AAAAHBhZ2UxLnBuZ1BLAQIUAxQAAAAIALtFml2DFtyMAwAAAAEAAAASAAAAAAAAAAAAAACAAVIBAABfX01BQ09TWC9wYWdlMS5wbmdQSwECFAMUAAAACAC7RZpdrCqT2AQAAAACAAAACQAAAAAAAAAAAAAAgAGFAQAAbm90ZXMudHh0UEsFBgAAAAAFAAUAHQEAALABAAAAAA=="))
        let files = [folder.appending(path: "My_Comic - Chapter 1.cbz"), folder.appending(path: "My_Comic - Chapter 2.zip")]
        for file in files { try zip.write(to: file) }
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEElEQVR4nGNgZGKGIwbiOAAJ1ABhE9S39wAAAABJRU5ErkJggg==")).write(to: folder.appending(path: "Chapter 3/1.png"))

        let importer = LocalArchiveImporter()
        await importer.pick(files)
        XCTAssertNil(importer.errorText)
        XCTAssertEqual(importer.title, "My Comic")
        XCTAssertEqual(importer.chapters.map(\.count), [3, 3])
        let saved = await importer.save()
        let manga = try XCTUnwrap(saved)
        XCTAssertTrue(manga.inLibrary)
        XCTAssertEqual(manga.downloadedCount, 2)
        XCTAssertEqual(manga.chapters.map(\.number).sorted(), [1, 2])

        // Page 2 comes before page 10, and the cover is page 1.
        let first = try XCTUnwrap(Library.resumeChapter(manga))
        XCTAssertEqual(DownloadManager.files(first.key).map(\.lastPathComponent), ["0001.png", "0002.png", "0003.png"])
        let cover = try await ImagePipeline.shared.image(ImageRequest(url: try XCTUnwrap(manga.coverURL)))
        XCTAssertEqual(cover.size.width, 4)
        let pages = try await LocalSource().pages(first.remoteID)
        XCTAssertEqual(pages.count, 3)

        // A folder added to the same series, and nothing twice.
        await importer.pick([folder.appending(path: "Chapter 3")])
        _ = await importer.save(to: manga)
        XCTAssertEqual(manga.totalCount, 3)
        await importer.pick(files)
        let again = await importer.save(to: manga)
        XCTAssertNil(again)
        XCTAssertEqual(manga.totalCount, 3)

        // "Delete after reading" leaves imported comics alone.
        DownloadManager.shared.delete(manga.chapters)
        XCTAssertEqual(manga.downloadedCount, 3)
        let place = try LocalFiles.directory(manga.remoteID)
        LocalArchiveImporter.delete(manga)
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path))
    }

    func testLocalImportRefusesBadFiles() async throws {
        XCTAssertThrowsError(try LocalFiles.file("local:../../x/1.png"))
        XCTAssertThrowsError(try LocalFiles.directory(".."))
        XCTAssertEqual(LocalArchiveReader.numbers(for: ["a", "b"], after: [1, 2]), [3, 4])
        XCTAssertEqual(LocalArchiveReader.title(from: "Hero 012"), "Hero")
        let file = FileManager.default.temporaryDirectory.appending(path: "broken.cbz")
        try Data("not a zip".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let importer = LocalArchiveImporter()
        await importer.pick([file])
        XCTAssertTrue(importer.errorText?.contains("could not be opened") == true)
    }

    func testWebsites() throws {
        let before = Websites.saved
        defer { Websites.saved = before }
        try Websites.add("https://www.Example.com/comic/1")
        try Websites.add("example.com")
        XCTAssertEqual(Websites.saved.filter { $0 == "example.com" }.count, 1)
        XCTAssertThrowsError(try Websites.add("not a site"))
        Websites.remove("example.com")
        XCTAssertFalse(Websites.saved.contains("example.com"))
        XCTAssertEqual(Websites.search("My Hero", on: "example.com"), "site:example.com My Hero")
    }

    /// Reads a long web page, leaves, and comes back to the same spot.
    func testWebPosition() async throws {
        func page() async throws -> WKWebView {
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
            let pixel = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
            let pictures = (0..<20).map { _ in "<img src='\(pixel)' style='display:block;width:100%;height:1000px'>" }.joined()
            webView.loadHTMLString("<html><head><meta name='viewport' content='width=device-width'></head><body style='margin:0'><img src='\(pixel)' width=30 height=30>\(pictures)</body></html>", baseURL: nil)
            for _ in 0..<30 {
                try await Task.sleep(for: .milliseconds(200))
                if await WebPosition.measure(webView)?.count == 20 { break }
            }
            return webView
        }
        let first = try await page()
        let start = await WebPosition.measure(first)
        XCTAssertEqual(start?.page, 0)
        XCTAssertEqual(start?.fraction, 0)
        _ = try await first.callAsyncJavaScript("scrollTo(0, 7250)", contentWorld: .defaultClient)
        let left = await WebPosition.measure(first)
        let spot = try XCTUnwrap(left)
        XCTAssertEqual(spot.page, 7)

        let second = try await page()
        let done = await WebPosition.restore(second, page: spot.page, fraction: spot.fraction, counted: true)
        XCTAssertTrue(done)
        let back = await WebPosition.measure(second)
        XCTAssertEqual(back?.page, spot.page)
        XCTAssertEqual(back?.fraction ?? 0, spot.fraction, accuracy: 0.01)
        let tooFar = await WebPosition.restore(second, page: 99, fraction: 0, counted: true)
        XCTAssertFalse(tooFar)
    }

    func testReaderRemembersSpot() async throws {
        let manga = series("spot", source: "local")
        let chapter = try XCTUnwrap(manga.chapters.first)
        chapter.lastPage = 0
        chapter.lastFraction = 0.4
        XCTAssertTrue(chapter.started)
        Library.setRead([chapter], true)
        XCTAssertEqual(chapter.lastFraction, 0)
        XCTAssertFalse(chapter.started)
    }

    /// Opens a long strip in the app's own reader and checks the exact scroll position.
    func testReaderResumesInsideLongPage() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        for n in 1...5 {
            let data = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 500), format: format).pngData { c in
                UIColor(hue: Double(n) / 5, saturation: 1, brightness: 1, alpha: 1).setFill()
                c.fill(CGRect(x: 0, y: 0, width: 100, height: 500))
            }
            try data.write(to: folder.appending(path: "\(n).png"))
        }
        let importer = LocalArchiveImporter()
        await importer.pick([folder])
        let saved = await importer.save()
        let manga = try XCTUnwrap(saved)
        defer { LocalArchiveImporter.delete(manga) }
        let chapter = try XCTUnwrap(manga.chapters.first)
        chapter.lastPage = 2
        chapter.lastFraction = 0.5

        let model = ReaderModel(manga: manga, chapter: chapter)
        let config = ReaderConfig(mode: .webtoon, gap: 0, crop: false, background: .black, preload: 3, taps: .standard)
        let controller = ReaderController(model: model, config: config, onMenu: {})
        // A window needs the running app's scene, or iOS never lays it out.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        model.open(chapter)
        try await Task.sleep(for: .seconds(4))
        let strip = try XCTUnwrap(controller.view.subviews.first?.subviews.compactMap { $0 as? UICollectionView }.first)
        func place() -> Double {
            let frame = strip.layoutAttributesForItem(at: IndexPath(item: 2, section: 0))!.frame
            return Double((strip.bounds.midY - frame.minY) / frame.height)
        }
        let width = Double(strip.bounds.width)
        XCTAssertGreaterThan(width, 300)
        XCTAssertEqual(Double(strip.layoutAttributesForItem(at: IndexPath(item: 2, section: 0))!.frame.height), width * 5, accuracy: 1)
        XCTAssertEqual(place(), 0.5, accuracy: 0.01)

        strip.contentOffset.y += width
        model.close()
        XCTAssertEqual(chapter.lastPage, 2)
        XCTAssertEqual(chapter.lastFraction, 0.7, accuracy: 0.01)
    }
}
