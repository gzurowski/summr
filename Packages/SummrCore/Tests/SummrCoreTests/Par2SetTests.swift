import CryptoKit
import Foundation
import Testing
import zlib

@testable import SummrCore

private let fox = Array("The quick brown fox jumps over the lazy dog".utf8)
private let foxDigest = "9e107d9d372bb6826bd81d3542a419d6"

/// Writes .par2 files packet by packet, as the PAR2 specification lays them out, for cases that
/// par2cmdline doesn't produce.
private struct Par2Writer {
    static let sliceSize = 8

    var files: [(name: String, contents: [UInt8])]
    /// How many of `files`, from the first, are recoverable.
    var recoverableCount: Int

    init(_ files: [(name: String, contents: [UInt8])], recoverableCount: Int? = nil) {
        self.files = files
        self.recoverableCount = recoverableCount ?? files.count
    }

    var setID: [UInt8] { md5(mainBody) }

    var main: [UInt8] { packet("PAR 2.0\0Main\0\0\0\0", mainBody) }

    /// What par2cmdline writes to the index file. Recovery files repeat it between their slices.
    var index: [UInt8] {
        main + files.indices.flatMap { description($0) + checksums($0) }
    }

    /// `name` replaces the UTF-8 of the file's name, for names in other encodings.
    func description(_ index: Int, name: [UInt8]? = nil) -> [UInt8] {
        let contents = files[index].contents
        return packet(
            "PAR 2.0\0FileDesc",
            fileID(index) + md5(contents) + md5(Array(contents.prefix(16384)))
                + littleEndian(UInt64(contents.count))
                + padded(name ?? Array(files[index].name.utf8), to: 4))
    }

    func checksums(_ index: Int) -> [UInt8] {
        let contents = files[index].contents
        let slices = stride(from: 0, to: contents.count, by: Self.sliceSize).map {
            padded(Array(contents[$0..<min($0 + Self.sliceSize, contents.count)]), to: Self.sliceSize)
        }
        return packet(
            "PAR 2.0\0IFSC\0\0\0\0",
            fileID(index) + slices.flatMap { md5($0) + littleEndian(UInt32(crc32(0, $0, uInt($0.count)))) })
    }

    /// Its data repeats the exponent, so tests can tell where it was read from.
    func recoverySlice(_ exponent: Int, size: Int = sliceSize) -> [UInt8] {
        packet(
            "PAR 2.0\0RecvSlic",
            littleEndian(UInt32(exponent)) + Array(repeating: UInt8(exponent), count: size))
    }

    private func packet(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let hashed = setID + Array(type.utf8) + body
        return Array("PAR2\0PKT".utf8) + littleEndian(UInt64(64 + body.count)) + md5(hashed) + hashed
    }

    private var mainBody: [UInt8] {
        littleEndian(UInt64(Self.sliceSize)) + littleEndian(UInt32(recoverableCount))
            + files.indices.flatMap(fileID)
    }

    // The specification derives it from the file's length and contents too; any unique ID will do here.
    func fileID(_ index: Int) -> [UInt8] {
        md5(Array(files[index].name.utf8))
    }
}

private func md5(_ bytes: [UInt8]) -> [UInt8] {
    Array(Insecure.MD5.hash(data: bytes))
}

private func littleEndian(_ value: some FixedWidthInteger) -> [UInt8] {
    withUnsafeBytes(of: value.littleEndian, Array.init)
}

private func padded(_ bytes: [UInt8], to multiple: Int) -> [UInt8] {
    bytes + Array(repeating: 0, count: (multiple - bytes.count % multiple) % multiple)
}

/// Flips the packet's last byte, so its hash no longer matches.
private func damaged(_ packet: [UInt8]) -> [UInt8] {
    var packet = packet
    packet[packet.count - 1] ^= 0xFF
    return packet
}

private func withLength(_ packet: [UInt8], _ length: UInt64) -> [UInt8] {
    var packet = packet
    packet.replaceSubrange(8..<16, with: littleEndian(length))
    return packet
}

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
}
