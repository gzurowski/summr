import Foundation
import Testing
@testable import SummrCore

struct InputScannerTests {
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
    }

    /// Scans `items`, given relative to the temporary folder, and returns paths relative to it.
    private func scan(_ items: [String]) -> [String] {
        let root = folder.url.resolvingSymlinksInPath().path
        return InputScanner.scan(items.map { folder.url.appending(path: $0) }, algorithm: .md5)
            .map { String($0.url.pathResolvingFolderLinks.dropFirst(root.count)) }
    }

    @Test func searchesFoldersRecursivelyInFinderOrder() throws {
        try folder.file("photos/b.jpg", [1, 2, 3])
        try folder.file("photos/a.jpg")
        try folder.file("photos/2024/10.jpg")
        try folder.file("photos/2024/9.jpg")

        #expect(scan(["photos"]) == ["/photos/2024/9.jpg", "/photos/2024/10.jpg", "/photos/a.jpg", "/photos/b.jpg"])
        #expect(InputScanner.scan([folder.url.appending(path: "photos/b.jpg")], algorithm: .md5).map(\.size) == [3])
    }

    @Test func skipsHiddenItemsLinksAndChecksumFilesInFolders() throws {
        try folder.file("photos/a.jpg")
        try folder.file("photos/.DS_Store")
        try folder.file("photos/.thumbnails/a.jpg")
        try folder.file("photos/photos.md5")
        try folder.file("photos/OLD.MD5")
        try folder.symbolicLink("photos/link.jpg", to: "a.jpg")
        try folder.symbolicLink("photos/linked folder", to: "..")
        #expect(mkfifo(folder.url.appending(path: "photos/pipe").path, 0o644) == 0)

        #expect(scan(["photos"]) == ["/photos/a.jpg"])
    }

    @Test func keepsFilesGivenExplicitly() throws {
        try folder.file(".hidden")
        try folder.file("sums.md5")
        try folder.file("a.jpg", [1, 2, 3])
        try folder.symbolicLink("link.jpg", to: "a.jpg")

        #expect(scan([".hidden", "sums.md5", "link.jpg"]) == ["/.hidden", "/sums.md5", "/link.jpg"])
        #expect(InputScanner.scan([folder.url.appending(path: "link.jpg")], algorithm: .md5).map(\.size) == [3])
    }

    @Test func followsFolderLinkGivenExplicitly() throws {
        try folder.file("photos/a.jpg")
        try folder.symbolicLink("shortcut", to: "photos")

        #expect(scan(["shortcut"]) == ["/photos/a.jpg"])
    }

    @Test func listsEachFileOnce() throws {
        try folder.file("photos/a.jpg")
        try folder.file("photos/b.jpg")

        #expect(scan(["photos/b.jpg", "photos", "photos/a.jpg"]) == ["/photos/b.jpg", "/photos/a.jpg"])
    }

    @Test func keepsLinkAndItsDestinationApart() throws {
        try folder.file("a.jpg")
        try folder.symbolicLink("link.jpg", to: "a.jpg")

        #expect(scan(["link.jpg", "a.jpg"]) == ["/link.jpg", "/a.jpg"])
    }

    @Test func returnsWhatItCannotReadForHashingToReport() throws {
        try folder.file("photos/a.jpg")
        let locked = try folder.folder("photos/locked")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        #expect(scan(["photos", "missing.jpg"]) == ["/photos/a.jpg", "/photos/locked", "/missing.jpg"])
    }
}
