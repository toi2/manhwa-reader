import Foundation

enum OfflineChapterLoader {
    static func resolvePages(
        seriesId: String,
        chapterId: String,
        remotePages: [URL]
    ) async -> [URL] {
        let local = await LocalDiskDownloader.shared.localPages(
            seriesId: seriesId,
            chapterId: chapterId
        )
        if !local.isEmpty {
            return local
        }
        return remotePages
    }
}
