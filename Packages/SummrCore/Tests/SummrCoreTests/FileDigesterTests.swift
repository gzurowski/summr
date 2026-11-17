import CryptoKit
import Foundation
import Testing
@testable import SummrCore

struct FileDigesterTests {
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
    }

    @Test func digestsEmptyFile() throws {
        let file = try folder.file("empty.txt")
        var reports: [Int] = []

        let digest = try FileDigester.digest(of: file, algorithm: .md5) { reports.append($0) }

        #expect(digest == "d41d8cd98f00b204e9800998ecf8427e")
        #expect(reports.isEmpty)
    }

    @Test func digestsFileSmallerThanOneChunk() throws {
        let file = try folder.file("fox.txt", Array("The quick brown fox jumps over the lazy dog".utf8))
        #expect(try FileDigester.digest(of: file, algorithm: .md5) == "9e107d9d372bb6826bd81d3542a419d6")
    }

    @Test func digestsFileSpanningSeveralChunks() throws {
        let chunk = FileDigester.chunkSize
        let bytes = (0..<(2 * chunk + 123)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) }
        let file = try folder.file("large.bin", bytes)
        var reports: [Int] = []

        let digest = try FileDigester.digest(of: file, algorithm: .md5) { reports.append($0) }

        let expected = Insecure.MD5.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        #expect(digest == expected)
        #expect(reports == [chunk, 2 * chunk, 2 * chunk + 123])
    }

    @Test func stopsBetweenChunksWhenCancelled() async throws {
        let file = try folder.file("large.bin", [UInt8](repeating: 0, count: 3 * FileDigester.chunkSize))
        var reports: [Int] = []

        #expect(throws: CancellationError.self) {
            try FileDigester.digest(of: file, algorithm: .md5) { bytesRead in
                reports.append(bytesRead)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        #expect(reports == [FileDigester.chunkSize])
    }

    @Test func reportsWhyFileIsUnreadable() throws {
        let locked = try folder.file("locked.txt", Array("secret".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)

        #expect(throws: POSIXError(.ENOENT)) {
            try FileDigester.digest(of: folder.url.appending(path: "missing.txt"), algorithm: .md5)
        }
        #expect(throws: POSIXError(.EACCES)) {
            try FileDigester.digest(of: locked, algorithm: .md5)
        }
        #expect(throws: POSIXError(.EISDIR)) {
            try FileDigester.digest(of: folder.url, algorithm: .md5)
        }
    }
}
