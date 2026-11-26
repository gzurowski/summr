import Foundation
import Testing

@testable import SummrCore

private let fox = Array("The quick brown fox jumps over the lazy dog".utf8)
private let foxDigest = "9e107d9d372bb6826bd81d3542a419d6"

struct Par2SetTests {
    private let folder: TemporaryDirectory
    private let writer = Par2Writer([("fox.txt", fox), ("docs/digits.txt", Array("0123456789".utf8))])

    init() throws {
        folder = try TemporaryDirectory()
    }

    /// Writes each file to the temporary folder and reads the set from them, in order.
    private func set(from files: [UInt8]...) throws -> Par2Set {
        let urls = try files.enumerated().map { try folder.file("\($0.offset).par2", $0.element) }
        return try Par2Set(urls.flatMap { try Par2Packet.read(from: $0) })
    }

    @Test func readsSetWrittenByPar2cmdline() throws {
        let urls = Par2Set.par2Files(alongside: Fixtures.par2Folder.appending(path: "files.par2"))

        let set = try Par2Set(urls.flatMap { try Par2Packet.read(from: $0) })

        #expect(urls.map(\.lastPathComponent) == ["files.par2", "files.vol0+2.par2", "files.vol2+2.par2"])
        #expect(set.sliceSize == 64)
        #expect(set.files.map(\.name) == ["fox.txt", "data.bin", "docs/readme.txt"])
        #expect(set.files.map(\.length) == [43, 1000, 238])
        #expect(set.files[0].md5.description == foxDigest)
        #expect(set.files.map(\.slices?.count) == [1, 16, 4])
        #expect(set.unknownFiles.isEmpty)
        #expect(set.recoverySlices.map(\.exponent) == [0, 1, 2, 3])
    }

    @Test func readsFilesInMainPacketOrder() throws {
        let set = try set(from: writer.index)

        #expect(set.id == Par2Set.Hash(writer.setID))
        #expect(set.sliceSize == 8)
        #expect(set.files.map(\.name) == ["fox.txt", "docs/digits.txt"])
        #expect(set.files.map(\.length) == [43, 10])
        #expect(set.files[0].md5.description == foxDigest)
        #expect(set.files.map(\.slices?.count) == [6, 2])
        #expect(set.files.map(\.isRecoverable) == [true, true])
        #expect(set.unknownFiles.isEmpty)
        #expect(set.recoverySlices.isEmpty)
    }

    @Test func readsEachRecoverySliceOnce() throws {
        let set = try set(
            from: writer.index,
            writer.index + writer.recoverySlice(0) + writer.index + writer.recoverySlice(1),
            writer.recoverySlice(1) + writer.recoverySlice(2) + writer.recoverySlice(9, size: 12))

        #expect(set.files.count == 2)
        // The slice with the wrong size is left out.
        #expect(set.recoverySlices.map(\.exponent) == [0, 1, 2])
        for slice in set.recoverySlices {
            let data = try Data(contentsOf: slice.url)
            #expect(
                Array(data[slice.offset..<slice.offset + set.sliceSize])
                    == Array(repeating: UInt8(slice.exponent), count: set.sliceSize))
        }
    }

    @Test func readsFilesTheSetOnlyVerifies() throws {
        let writer = Par2Writer(writer.files, recoverableCount: 1)
        // Same file names, so same set, but its checksums of digits.txt list too many slices.
        let longer = Par2Writer([writer.files[0], (writer.files[1].name, fox)], recoverableCount: 1)
        let first = writer.description(0) + writer.checksums(0)

        let complete = try set(from: writer.index)
        let withoutChecksums = try set(from: writer.main + first + writer.description(1))
        let withWrongChecksums = try set(
            from: writer.main + first + writer.description(1) + longer.checksums(1))

        #expect(complete.files.map(\.isRecoverable) == [true, false])
        #expect(complete.files.map(\.slices?.count) == [6, 2])
        #expect(withoutChecksums.files.map(\.slices?.count) == [6, nil])
        // Checksums the set does list must still fit the file.
        #expect(withWrongChecksums.files.map(\.name) == ["fox.txt"])
        #expect(
            withWrongChecksums.unknownFiles
                == [Par2Set.UnknownFile(id: Par2Set.Hash(writer.fileID(1)), isRecoverable: false)])
    }

    @Test func readsEmptyFileWithoutSliceChecksums() throws {
        let writer = Par2Writer([("empty.txt", [])])

        let set = try set(from: writer.main + writer.description(0))

        #expect(set.files.map(\.length) == [0])
        #expect(set.files.map(\.slices) == [[]])
    }

    @Test func keepsByteOrderMarkOfName() throws {
        // Unlike at the start of a checksum file, it's part of the name here.
        let writer = Par2Writer([("\u{FEFF}fox.txt", fox)])

        let set = try set(from: writer.index)

        #expect(set.files.map(\.name) == ["\u{FEFF}fox.txt"])
    }

    @Test func readsInvalidUTF8NameAsWindows1252() throws {
        let writer = Par2Writer([("café.txt", fox)])
        // From a Windows tool: é is the single byte 0xE9, which is not valid UTF-8.
        let name = Array("caf".utf8) + [0xE9] + Array(".txt".utf8)

        let set = try set(from: writer.main + writer.description(0, name: name) + writer.checksums(0))

        #expect(set.files.map(\.name) == ["café.txt"])
    }

    @Test func skipsDamagedCopies() throws {
        let set = try set(
            from: writer.main + damaged(writer.description(0)) + writer.checksums(0),
            writer.index)

        #expect(set.files.map(\.name) == ["fox.txt", "docs/digits.txt"])
    }

    @Test func skipsDataAroundPackets() throws {
        let garbage = Array("not a packet".utf8)
        let invalidHeader = Array("PAR2\0PKT".utf8) + Array(repeating: 0xFF, count: 56)

        let set = try set(
            from: garbage + writer.main + [1, 2, 3] + invalidHeader + writer.description(0)
                + writer.checksums(0) + garbage + writer.description(1) + writer.checksums(1)
                + Array("PAR2\0P".utf8))

        #expect(set.files.map(\.name) == ["fox.txt", "docs/digits.txt"])
    }

    @Test(arguments: [0, 60, 66, 68, 1 << 40, .max] as [UInt64])
    func skipsPacketWithWrongLength(_ length: UInt64) throws {
        let set = try set(
            from: writer.index + withLength(writer.recoverySlice(0), length) + writer.recoverySlice(1))

        #expect(set.recoverySlices.map(\.exponent) == [1])
    }

    @Test func skipsTruncatedPacket() throws {
        let set = try set(from: Array((writer.index + writer.recoverySlice(0) + writer.recoverySlice(1)).dropLast()))

        #expect(set.recoverySlices.map(\.exponent) == [0])
    }

    @Test func ignoresPacketsOfOtherSets() throws {
        let other = Par2Writer([("other.txt", fox)])

        let set = try set(
            from: writer.index, other.index + other.recoverySlice(0), writer.recoverySlice(1))

        #expect(set.id == Par2Set.Hash(writer.setID))
        #expect(set.files.map(\.name) == ["fox.txt", "docs/digits.txt"])
        #expect(set.recoverySlices.map(\.exponent) == [1])
    }

    @Test func requiresMainPacket() throws {
        #expect(throws: Par2Error.noRecoverySet) { try set(from: []) }
        #expect(throws: Par2Error.noRecoverySet) { try set(from: Array("MD5 (a.txt) = 0cc175b9".utf8)) }
        #expect(throws: Par2Error.noRecoverySet) {
            try set(from: damaged(writer.main) + writer.description(0) + writer.checksums(0))
        }
    }

    @Test func reportsFilesWithoutDetails() throws {
        // Same file names, so same set, but its checksums of fox.txt list too many slices.
        let longer = Par2Writer([("fox.txt", fox + fox), writer.files[1]])
        let rest = writer.description(1) + writer.checksums(1)
        let unknownFox = Par2Set.UnknownFile(id: Par2Set.Hash(writer.fileID(0)), isRecoverable: true)
        let unknownDigits = Par2Set.UnknownFile(id: Par2Set.Hash(writer.fileID(1)), isRecoverable: true)

        let mainOnly = try set(from: writer.main)
        let withoutDescription = try set(
            from: writer.main + damaged(writer.description(0)) + writer.checksums(0) + rest)
        let withWrongChecksums = try set(
            from: writer.main + writer.description(0) + longer.checksums(0) + rest)

        #expect(mainOnly.files.isEmpty)
        #expect(mainOnly.unknownFiles == [unknownFox, unknownDigits])
        for set in [withoutDescription, withWrongChecksums] {
            #expect(set.files.map(\.name) == ["docs/digits.txt"])
            #expect(set.unknownFiles == [unknownFox])
        }
    }

    @Test func reportsHowFarItHasRead() throws {
        let large = writer.recoverySlice(0, size: 2 * FileDigester.chunkSize)
        let last = writer.recoverySlice(2)
        // Damaged by a length that spans the last packet, so it's read to the end before the last.
        let spanning = withLength(writer.recoverySlice(1), UInt64(writer.recoverySlice(1).count + last.count))
        let bytes = writer.index + Array("garbage".utf8) + large + spanning + last
        let url = try folder.file("files.par2", bytes)
        var positions: [Int] = []

        _ = try Par2Packet.read(from: url) { positions.append($0) }

        #expect(positions == positions.sorted())
        // Within the large packet too.
        let largeEnd = bytes.count - spanning.count - last.count
        #expect(positions.contains { $0 > largeEnd - large.count && $0 < largeEnd })
        #expect(positions.last == bytes.count)
    }

    @Test func findsTheFilesOfASetByName() throws {
        let names = [
            "movie.par2", "movie.vol00+01.par2", "movie.vol01+02.par2", "movie.vol03+04.PAR2",
            "movie.vol.par2", "movie.par2.txt", "movie.mkv", "._movie.vol00+01.par2",
            "other.par2", "other.vol00+01.par2",
        ]
        for name in names {
            try folder.file(name)
        }

        let files = Par2Set.par2Files(alongside: folder.url.appending(path: "movie.vol01+02.par2"))

        #expect(
            files.map(\.lastPathComponent) == [
                "movie.vol01+02.par2", "movie.par2", "movie.vol00+01.par2", "movie.vol03+04.PAR2",
            ])
    }

    @Test func recognizesPar2FilesByName() {
        let names = ["movie.par2", "movie.vol0+2.PAR2", "movie.vol.par2", ".par2", "movie.par2.txt", "movie.md5"]

        let recognized = names.map { Par2Set.isPar2File(URL(filePath: "/files/\($0)")) }

        #expect(recognized == [true, true, true, false, false, false])
    }
}
