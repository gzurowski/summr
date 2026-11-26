import CryptoKit
import Foundation

/// A packet of a .par2 file.
///
/// A .par2 file is a sequence of packets, each with a header that carries an MD5 hash of the rest,
/// so damaged packets can be told apart and skipped. Every .par2 file of a set repeats the packets
/// that describe the set's files; recovery files add recovery slices.
struct Par2Packet: Hashable, Sendable {
    enum Body: Hashable, Sendable {
        case main(sliceSize: Int, recoverableFileIDs: [Par2Set.Hash], otherFileIDs: [Par2Set.Hash])
        case fileDescription(fileID: Par2Set.Hash, md5: Par2Set.Hash, length: Int, name: String)
        case sliceChecksums(fileID: Par2Set.Hash, [Par2Set.SliceChecksum])
        /// `offset` and `length` locate the slice's data in the file at `url`.
        case recoverySlice(exponent: Int, url: URL, offset: Int, length: Int)
    }

    /// The set the packet belongs to.
    var setID: Par2Set.Hash
    var body: Body
}

extension Par2Packet {
    private enum Kind {
        case main, fileDescription, sliceChecksums, recoverySlice
    }

    private static let magic = Array("PAR2\0PKT".utf8)
    private static let headerSize = 64
    /// The largest body read into memory, of kinds other than recovery slices. Larger bodies are
    /// skipped, since no intact set has them.
    private static let maxBodySize = 16 << 20
    private static let kinds: [[UInt8]: Kind] = [
        Array("PAR 2.0\0Main\0\0\0\0".utf8): .main,
        Array("PAR 2.0\0FileDesc".utf8): .fileDescription,
        Array("PAR 2.0\0IFSC\0\0\0\0".utf8): .sliceChecksums,
        Array("PAR 2.0\0RecvSlic".utf8): .recoverySlice,
    ]

    /// The intact packets of the .par2 file at `url`, in file order.
    /// Damaged packets, packets of other kinds and anything between packets are skipped.
    /// `progress` receives how far into the file it has read, after each packet and each chunk of a large one.
    /// Throws `CancellationError` if the current task is cancelled.
    /// Throws `POSIXError` if the file can't be opened or read.
    static func read(from url: URL, progress: (Int) -> Void = { _ in }) throws -> [Par2Packet] {
        let descriptor = open(url.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw POSIXError.current
        }
        defer { close(descriptor) }
        let file = try RandomAccessFile(descriptor: descriptor)

        // A damaged packet can be read past where reading resumes, so only further positions count.
        var furthest = 0
        func advance(to position: Int) {
            guard position > furthest else {
                return
            }
            furthest = position
            progress(position)
        }

        var packets: [Par2Packet] = []
        var offset = 0
        while offset + headerSize <= file.size {
            try Task.checkCancellation()
            guard let found = try packet(at: offset, in: file, url: url, progress: advance) else {
                // Damaged, or not a packet at all: resume at the next magic sequence.
                guard let next = try file.firstOffset(of: magic, after: offset) else {
                    break
                }
                offset = next
                advance(to: offset)
                continue
            }
            if let packet = found.packet {
                packets.append(packet)
            }
            offset += found.length
            advance(to: offset)
        }
        return packets
    }

    /// The length of the intact packet at `offset`, with the packet.
    /// Nil if there's no intact packet at `offset`.
    private static func packet(
        at offset: Int, in file: RandomAccessFile, url: URL, progress: (Int) -> Void
    ) throws -> (length: Int, packet: Par2Packet?)? {
        // Magic sequence, length, MD5 hash of the rest of the packet, set ID, kind.
        let header = try file.read(at: offset, count: headerSize)
        guard header.count == headerSize, header.starts(with: magic),
            let length = Int(exactly: header.integer(at: 8, as: UInt64.self)),
            length >= headerSize, length % 4 == 0, length <= file.size - offset
        else {
            return nil
        }

        let kind = kinds[Array(header[48..<64])]
        let bodySize = length - headerSize
        let keptSize =
            switch kind {
            // Only the exponent: the data can be large, and repair reads it when it needs it.
            case .recoverySlice?: min(4, bodySize)
            case .some where bodySize <= maxBodySize: bodySize
            default: 0
            }
        var md5 = Insecure.MD5()
        md5.update(data: header[32...])
        guard
            let bytes = try file.hash(
                at: offset + headerSize, count: bodySize, into: &md5, keeping: keptSize,
                progress: progress),
            Par2Set.Hash(md5.finalize()) == Par2Set.Hash(header[16..<32])
        else {
            return nil
        }

        guard let kind,
            let body = body(kind, bytes, at: offset + headerSize, size: bodySize, url: url)
        else {
            return (length, nil)
        }
        return (length, Par2Packet(setID: Par2Set.Hash(header[32..<48]), body: body))
    }

    /// Nil if the body doesn't have the layout of its kind.
    /// `bytes` holds the body's kept bytes, `offset` and `size` locate all of it.
    private static func body(_ kind: Kind, _ bytes: [UInt8], at offset: Int, size: Int, url: URL)
        -> Body?
    {
        switch kind {
        case .main:
            // Slice size, number of recoverable files, then the IDs of those files and the others.
            guard bytes.count >= 12, (bytes.count - 12) % 16 == 0,
                let sliceSize = Int(exactly: bytes.integer(at: 0, as: UInt64.self)),
                sliceSize > 0, sliceSize % 4 == 0
            else {
                return nil
            }
            let ids = stride(from: 12, to: bytes.count, by: 16).map {
                Par2Set.Hash(bytes[$0..<$0 + 16])
            }
            let recoverableCount = Int(bytes.integer(at: 8, as: UInt32.self))
            guard recoverableCount <= ids.count else {
                return nil
            }
            return .main(
                sliceSize: sliceSize, recoverableFileIDs: Array(ids[..<recoverableCount]),
                otherFileIDs: Array(ids[recoverableCount...]))
        case .fileDescription:
            // File ID, MD5 hash of the file, MD5 hash of its first 16 KiB, length, then the name
            // padded with zeros.
            guard bytes.count > 56,
                let length = Int(exactly: bytes.integer(at: 48, as: UInt64.self)),
                let nameEnd = bytes[56...].lastIndex(where: { $0 != 0 })
            else {
                return nil
            }
            // Not `decode(_:)`: a leading byte-order mark is part of the name.
            return .fileDescription(
                fileID: Par2Set.Hash(bytes[0..<16]), md5: Par2Set.Hash(bytes[16..<32]),
                length: length,
                name: ChecksumFormat.decodeText(Data(bytes[56...nameEnd])))
        case .sliceChecksums:
            // File ID, then an MD5 hash and a CRC-32 per slice.
            guard bytes.count >= 16, (bytes.count - 16) % 20 == 0 else {
                return nil
            }
            let slices = stride(from: 16, to: bytes.count, by: 20).map { start in
                Par2Set.SliceChecksum(
                    md5: Par2Set.Hash(bytes[start..<start + 16]),
                    crc32: bytes.integer(at: start + 16, as: UInt32.self))
            }
            return .sliceChecksums(fileID: Par2Set.Hash(bytes[0..<16]), slices)
        case .recoverySlice:
            // Exponent, then the slice's data.
            guard bytes.count == 4 else {
                return nil
            }
            return .recoverySlice(
                exponent: Int(bytes.integer(at: 0, as: UInt32.self)), url: url, offset: offset + 4,
                length: size - 4)
        }
    }
}

/// An open file, read at any offset, for going from packet to packet.
private struct RandomAccessFile {
    static let chunkSize = 1 << 20  // 1 MiB

    let descriptor: Int32
    let size: Int

    init(descriptor: Int32) throws {
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            throw POSIXError.current
        }
        self.descriptor = descriptor
        size = Int(status.st_size)
    }

    /// `count` bytes from `offset`, fewer only at the end of the file.
    func read(at offset: Int, count: Int) throws -> [UInt8] {
        try [UInt8](unsafeUninitializedCapacity: count) { buffer, initializedCount in
            while initializedCount < count {
                let result = pread(
                    descriptor, buffer.baseAddress! + initializedCount, count - initializedCount,
                    off_t(offset + initializedCount))
                if result < 0, errno == EINTR {
                    continue
                }
                guard result >= 0 else {
                    throw POSIXError.current
                }
                if result == 0 {
                    break
                }
                initializedCount += result
            }
        }
    }

    /// Feeds `count` bytes from `offset` to `md5` and returns the first `keptCount` of them.
    /// Nil if the file ends before. `progress` receives the position after each chunk.
    func hash(
        at offset: Int, count: Int, into md5: inout Insecure.MD5, keeping keptCount: Int,
        progress: (Int) -> Void
    ) throws -> [UInt8]? {
        var kept: [UInt8] = []
        var position = offset
        let end = offset + count
        while position < end {
            try Task.checkCancellation()
            let chunk = try read(at: position, count: min(Self.chunkSize, end - position))
            guard !chunk.isEmpty else {
                return nil
            }
            md5.update(data: chunk)
            kept += chunk.prefix(keptCount - kept.count)
            position += chunk.count
            progress(position)
        }
        return kept
    }

    /// Where `pattern` first occurs after `offset`.
    func firstOffset(of pattern: [UInt8], after offset: Int) throws -> Int? {
        var position = offset + 1
        while position + pattern.count <= size {
            try Task.checkCancellation()
            let chunk = try read(at: position, count: min(Self.chunkSize, size - position))
            if let range = chunk.firstRange(of: pattern) {
                return position + range.lowerBound
            }
            guard chunk.count >= pattern.count else {
                return nil
            }
            // Overlaps the next chunk with this one, in case the pattern starts at its end.
            position += chunk.count - pattern.count + 1
        }
        return nil
    }
}

extension [UInt8] {
    /// The integer at `offset`, little-endian as PAR2 stores integers.
    fileprivate func integer<T: FixedWidthInteger>(at offset: Int, as _: T.Type) -> T {
        withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }
}
