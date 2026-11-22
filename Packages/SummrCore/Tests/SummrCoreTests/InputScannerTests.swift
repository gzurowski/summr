import Foundation
import Testing
@testable import SummrCore

struct InputScannerTests {
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
    }

    /// Scans `items`, given relative to the temporary folder, and returns paths relative to it.
    private func scan(_ items: [String]) throws -> [String] {
        let root = folder.url.resolvingSymlinksInPath().path
        return try InputScanner.scan(items.map { folder.url.appending(path: $0) })
            .map { String($0.url.pathResolvingFolderLinks.dropFirst(root.count)) }
    }

    @Test func searchesFoldersRecursivelyInFinderOrder() throws {
        try folder.file("photos/b.jpg", [1, 2, 3])
        try folder.file("photos/a.jpg")
        try folder.file("photos/2024/10.jpg")
        try folder.file("photos/2024/9.jpg")

        #expect(try scan(["photos"]) == ["/photos/2024/9.jpg", "/photos/2024/10.jpg", "/photos/a.jpg", "/photos/b.jpg"])
        #expect(try InputScanner.scan([folder.url.appending(path: "photos/b.jpg")]).map(\.size) == [3])
    }

    @Test func skipsHiddenItemsLinksAndChecksumFilesInFolders() throws {
        try folder.file("photos/a.jpg")
        try folder.file("photos/.DS_Store")
        try folder.file("photos/.thumbnails/a.jpg")
        try folder.file("photos/photos.md5")
        try folder.file("photos/OLD.MD5")
        try folder.file("photos/photos.sfv")
        try folder.file("photos/SHA256SUMS")
        try folder.file("photos/sha512sums.txt")
        try folder.symbolicLink("photos/link.jpg", to: "a.jpg")
        try folder.symbolicLink("photos/linked folder", to: "..")
        #expect(mkfifo(folder.url.appending(path: "photos/pipe").path, 0o644) == 0)

        #expect(try scan(["photos"]) == ["/photos/a.jpg"])
    }

    @Test func keepsFilesGivenExplicitly() throws {
        try folder.file(".hidden")
        try folder.file("sums.md5")
        try folder.file("a.jpg", [1, 2, 3])
        try folder.symbolicLink("link.jpg", to: "a.jpg")

        #expect(try scan([".hidden", "sums.md5", "link.jpg"]) == ["/.hidden", "/sums.md5", "/link.jpg"])
        #expect(try InputScanner.scan([folder.url.appending(path: "link.jpg")]).map(\.size) == [3])
    }

    @Test func followsFolderLinkGivenExplicitly() throws {
        try folder.file("photos/a.jpg")
        try folder.symbolicLink("shortcut", to: "photos")

        #expect(try scan(["shortcut"]) == ["/photos/a.jpg"])
    }

    @Test func listsEachFileOnce() throws {
        try folder.file("photos/a.jpg")
        try folder.file("photos/b.jpg")

        #expect(try scan(["photos/b.jpg", "photos", "photos/a.jpg"]) == ["/photos/b.jpg", "/photos/a.jpg"])
    }

    @Test func keepsLinkAndItsDestinationApart() throws {
        try folder.file("a.jpg")
        try folder.symbolicLink("link.jpg", to: "a.jpg")

        #expect(try scan(["link.jpg", "a.jpg"]) == ["/link.jpg", "/a.jpg"])
    }

    @Test func returnsWhatItCannotReadForHashingToReport() throws {
        try folder.file("photos/a.jpg")
        let locked = try folder.folder("photos/locked")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        #expect(try scan(["photos", "missing.jpg"]) == ["/photos/a.jpg", "/photos/locked", "/missing.jpg"])
    }

    @Test func stopsWhenCancelled() async throws {
        try folder.file("photos/a.jpg")
        withUnsafeCurrentTask { $0?.cancel() }

        #expect(throws: CancellationError.self) {
            try scan(["photos"])
        }
    }
}
