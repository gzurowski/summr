import CryptoKit
import zlib

/// Writes .par2 files packet by packet, as the PAR2 specification lays them out, including cases
/// that par2cmdline doesn't produce.
struct Par2Writer {
    var files: [(name: String, contents: [UInt8])]
    /// How many of `files`, from the first, are recoverable.
    var recoverableCount: Int
    var sliceSize: Int

    init(_ files: [(name: String, contents: [UInt8])], recoverableCount: Int? = nil, sliceSize: Int = 8) {
        self.files = files
        self.recoverableCount = recoverableCount ?? files.count
        self.sliceSize = sliceSize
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
        let slices = stride(from: 0, to: contents.count, by: sliceSize).map {
            padded(Array(contents[$0..<min($0 + sliceSize, contents.count)]), to: sliceSize)
        }
        return packet(
            "PAR 2.0\0IFSC\0\0\0\0",
            fileID(index) + slices.flatMap { md5($0) + littleEndian(UInt32(crc32(0, $0, uInt($0.count)))) })
    }

    /// Its data repeats the exponent, so tests can tell where it was read from.
    /// `size` defaults to the slice size.
    func recoverySlice(_ exponent: Int, size: Int? = nil) -> [UInt8] {
        packet(
            "PAR 2.0\0RecvSlic",
            littleEndian(UInt32(exponent)) + Array(repeating: UInt8(exponent), count: size ?? sliceSize))
    }

    private func packet(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let hashed = setID + Array(type.utf8) + body
        return Array("PAR2\0PKT".utf8) + littleEndian(UInt64(64 + body.count)) + md5(hashed) + hashed
    }

    private var mainBody: [UInt8] {
        littleEndian(UInt64(sliceSize)) + littleEndian(UInt32(recoverableCount))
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

/// Flips the last byte, so the hash of a packet or file no longer matches.
func damaged(_ bytes: [UInt8]) -> [UInt8] {
    var bytes = bytes
    bytes[bytes.count - 1] ^= 0xFF
    return bytes
}

func withLength(_ packet: [UInt8], _ length: UInt64) -> [UInt8] {
    var packet = packet
    packet.replaceSubrange(8..<16, with: littleEndian(length))
    return packet
}
