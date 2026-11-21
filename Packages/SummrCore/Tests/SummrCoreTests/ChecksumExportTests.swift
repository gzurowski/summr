import Foundation
import Testing
@testable import SummrCore

private let digest = "d41d8cd98f00b204e9800998ecf8427e"

private func urls(_ paths: [String]) -> [URL] {
    paths.map { URL(filePath: $0) }
}

struct ChecksumExportTests {
    @Test func defaultsToDeepestFolderContainingAllFiles() {
        #expect(ChecksumExport.defaultFolder(for: urls(["/data/photos/a.jpg"])).path == "/data/photos")
        #expect(ChecksumExport.defaultFolder(for: urls(["/data/photos/2024/a.jpg", "/data/photos/2025/b.jpg"])).path == "/data/photos")
        #expect(ChecksumExport.defaultFolder(for: urls(["/data/photos/a.jpg", "/data/photos-old/b.jpg"])).path == "/data")
        #expect(ChecksumExport.defaultFolder(for: urls(["/data/a.jpg", "/backup/b.jpg"])).path == "/")
    }

    @Test func namesFileAfterSingleFileOrCommonFolder() {
        #expect(ChecksumExport.defaultFileName(for: urls(["/data/photos/a.jpg"]), algorithm: .md5) == "a.jpg.md5")
        #expect(ChecksumExport.defaultFileName(for: urls(["/data/photos/a.jpg", "/data/photos/2024/b.jpg"]), algorithm: .md5) == "photos.md5")
        #expect(ChecksumExport.defaultFileName(for: urls(["/data/a.jpg", "/backup/b.jpg"]), algorithm: .md5) == "checksums.md5")
    }

    @Test func writesPathsRelativeToSaveFolderOrAbsolute() {
        let files = urls(["/data/photos/a.jpg", "/data/photos/2024/b.jpg", "/backup/c.jpg"])
            .map { ChecksumExport.HashedFile(url: $0, digest: digest) }

        let list = ChecksumExport.list(files, savedIn: URL(filePath: "/data/photos"), algorithm: .md5)

        #expect(list.entries.map(\.path) == ["a.jpg", "2024/b.jpg", "/backup/c.jpg"])
    }

    @Test(arguments: HashAlgorithm.allCases, ChecksumFormat.Platform.allCases)
    func savedFileVerifiesAgainstTheHashedFiles(_ algorithm: HashAlgorithm, platform: ChecksumFormat.Platform) async throws {
        let folder = try TemporaryDirectory()
        try folder.file("photos/a.jpg", Array("a".utf8))
        try folder.file("photos/2024/b.jpg", Array("b".utf8))
        try folder.file("elsewhere/c.jpg", Array("c".utf8))
        let inputs = [folder.url.appending(path: "photos"), folder.url.appending(path: "elsewhere/c.jpg")]

        var state = CreateJob.State()
        for await event in CreateJob.events(for: inputs, algorithm: algorithm) {
            state.apply(event)
        }
        // Under the `/var` link, while the folder enumerator reported paths under `/private/var`.
        let saveFolder = folder.url.appending(path: "photos")
        let list = ChecksumExport.list(state.hashedFiles, savedIn: saveFolder, algorithm: algorithm)
        let options = ChecksumFormat.WriteOptions(platform: platform)
        let checksumFile = try folder.file(
            "photos/photos.\(algorithm.fileExtension)", Array(ChecksumFormat.serialize(list, options: options).utf8))

        #expect(list.entries.map(\.path).prefix(2) == ["2024/b.jpg", "a.jpg"])
        var verified = VerifyJob.State()
        for await event in VerifyJob.events(for: [checksumFile]) {
            verified.apply(event)
        }
        #expect(VerifyJob.tally(verified) == VerifyJob.Tally(matched: 3))
    }
}
