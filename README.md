# Manhwa Reader

An ad-free manhwa and manga reader for iPhone (iOS 17+), inspired by [Mihon](https://mihon.app).

- Library with categories, updates, history, downloads and backups
- Webtoon, vertical and paged reading modes
- MangaDex, Pepper&Carrot and WEBTOON (new episodes from its official feeds, opened on its website) built in, plus [JavaScript and JSON source plugins](repo/README.md)
- MyAnimeList import and two-way sync

**Install:** see [INSTALL.md](INSTALL.md).

## Build

GitHub Actions builds every push. Pushes to `main` also publish an unsigned `.ipa` and a SideStore `source.json` under Releases. On a Mac: `brew install xcodegen && xcodegen generate`, then open the project in Xcode.
