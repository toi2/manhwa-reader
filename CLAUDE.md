# Manhwa Reader

Native iOS manhwa/manga reader inspired by Mihon. SwiftUI, iOS 17+, no ads. Target device: iPhone 16 Pro.

## Working with the owner
- First-time developer: use small numbered steps, and explain each command or new term in plain English before asking them to run it.
- Work one phase at a time. Stop after each phase and wait for confirmation.

## Environment
- Development is on CachyOS Linux; the owner's terminal uses Fish, which has no heredocs (`<<EOF`).
- There is no Mac. iOS code cannot be compiled locally, so only a GitHub Actions build proves that it compiles.
- XcodeGen creates the Xcode project from `project.yml`. Never edit or commit `.xcodeproj` or `ManhwaReader/Info.plist`; both are generated.
- Install path: unsigned `.ipa` on GitHub Releases, then SideStore.

## Architecture
- App code lives in `ManhwaReader/`; `App/` holds the entry point.
- Persistence: SwiftData.
- Sources: JavaScriptCore plugins plus a built-in MangaDex source. Mihon `.apk` extensions cannot run on iOS; their `index.min.json` is only parsed to list and map sources.
- MyAnimeList: OAuth 2.0 with PKCE. Keep tokens in the Keychain and never commit credentials.

## Phases
1. Project setup
2. Data models
3. Extension engine and MangaDex
4. Mihon-style UI
5. Reader
6. MyAnimeList login, sync and import
7. GitHub Actions build and SideStore `source.json`
8. Install on iPhone and automatic refresh
