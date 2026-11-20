import CryptoKit
import Foundation
import Testing
import zlib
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

    @Test(arguments: [
        (HashAlgorithm.md5, "9e107d9d372bb6826bd81d3542a419d6"),
        (.sha1, "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12"),
        (.sha256, "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592"),
        (.sha512, "07e547d9586f6a73f73fbac0435ed76951218fb7d0c8d788a309d785436bbb642e93a252a954f23912547d1e8a3b5ed6e1bfd7097821233fa0538f3db854fee6"),
        (.crc32, "414fa339"),
    ])
    func digestsFileSmallerThanOneChunk(_ algorithm: HashAlgorithm, _ expected: String) throws {
        let file = try folder.file("fox.txt", Array("The quick brown fox jumps over the lazy dog".utf8))

        let digest = try FileDigester.digest(of: file, algorithm: algorithm)

        #expect(digest == expected)
        #expect(digest.count == algorithm.digestLength * 2)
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

    @Test func carriesCRC32AcrossChunks() throws {
        let bytes = (0..<(2 * FileDigester.chunkSize + 123)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 9) }
        let file = try folder.file("large.bin", bytes)

        let expected = String(format: "%08x", UInt32(crc32_z(0, bytes, bytes.count)))
        #expect(try FileDigester.digest(of: file, algorithm: .crc32) == expected)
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
