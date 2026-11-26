import Foundation

/// A PAR2 recovery set: the files it protects, with checksums of each of their slices, and the
/// recovery slices that can rebuild damaged ones.
/// Read from the set's .par2 files, see `Par2Packet`.
public struct Par2Set: Hashable, Sendable {
    /// 16 bytes, as PAR2 uses them for MD5 hashes and the IDs it derives from them.
    public struct Hash: Hashable, Sendable, CustomStringConvertible {
        // Two words rather than an array, so a set's thousands of slice checksums don't each allocate.
        private let head: UInt64
        private let tail: UInt64

        init(_ bytes: some ContiguousBytes) {
            (head, tail) = bytes.withUnsafeBytes { buffer in
                precondition(buffer.count == 16, "PAR2 hashes have 16 bytes")
                return (
                    buffer.loadUnaligned(as: UInt64.self),
                    buffer.loadUnaligned(fromByteOffset: 8, as: UInt64.self)
                )
            }
        }

        /// Lower-case hex, as `FileDigester` returns digests.
        public var description: String {
            (withUnsafeBytes(of: head, Array.init) + withUnsafeBytes(of: tail, Array.init))
                .map { String(format: "%02x", $0) }.joined()
        }
    }

    public struct SliceChecksum: Hashable, Sendable {
        public var md5: Hash
        public var crc32: UInt32
    }

    public struct File: Hashable, Sendable {
        public var id: Hash
        /// As written in the set, relative to the folder of its .par2 files.
        public var name: String
        /// In bytes.
        public var length: Int
        public var md5: Hash
        /// One per slice, in file order. The last slice is padded with zeros to the slice size.
        /// Nil for a file the set only verifies, if the set doesn't list them.
        public var slices: [SliceChecksum]?
        /// False for a file the set only verifies. par2cmdline doesn't create such sets.
        public var isRecoverable: Bool
    }

    /// A file the set lists, but can't check: every copy of its description or slice checksums is damaged.
    public struct UnknownFile: Hashable, Sendable {
        public var id: Hash
        public var isRecoverable: Bool
    }

    public struct RecoverySlice: Hashable, Sendable {
        /// Tells the set's recovery slices apart; repair derives its coefficients from it.
        public var exponent: Int
        /// The .par2 file that holds the slice.
        public var url: URL
        /// Where the slice's data starts in that file. It takes `sliceSize` bytes.
        public var offset: Int
    }

    /// The MD5 hash of the main packet, which every packet of the set carries.
    public var id: Hash
    /// In bytes, a multiple of 4.
    public var sliceSize: Int
    /// Recoverable files first, each group in the order of the main packet.
    public var files: [File]
    /// The files left out of `files`, in the same order.
    public var unknownFiles: [UnknownFile]
    /// One per exponent, sorted by it.
    public var recoverySlices: [RecoverySlice]
}

/// Why a recovery set can't be read from its .par2 files.
public enum Par2Error: Error, Hashable, Sendable, LocalizedError {
    /// No intact main packet, the packet that defines a set.
    case noRecoverySet

    public var errorDescription: String? {
        switch self {
        case .noRecoverySet: "No PAR2 recovery set found"
        }
    }
}

extension Par2Set {
    /// Assembles the set of the first main packet from the packets of its .par2 files.
    /// Packets of other sets are ignored, and copies of a packet count once.
    /// Throws `Par2Error`.
    init(_ packets: [Par2Packet]) throws {
        let main = packets.lazy.compactMap { packet in
            if case .main(let sliceSize, let recoverableIDs, let otherIDs) = packet.body {
                (packet.setID, sliceSize, recoverableIDs, otherIDs)
            } else {
                nil
            }
        }.first
        guard let (id, sliceSize, recoverableIDs, otherIDs) = main else {
            throw Par2Error.noRecoverySet
        }

        // Intact copies of a packet are identical, so it doesn't matter which one is kept.
        var descriptions: [Hash: (md5: Hash, length: Int, name: String)] = [:]
        var checksums: [Hash: [SliceChecksum]] = [:]
        var recoverySlices: [Int: RecoverySlice] = [:]
        for packet in packets where packet.setID == id {
            switch packet.body {
            case .main:
                continue
            case .fileDescription(let fileID, let md5, let length, let name):
                descriptions[fileID] = (md5, length, name)
            case .sliceChecksums(let fileID, let slices):
                checksums[fileID] = slices
            case .recoverySlice(let exponent, let url, let offset, let length):
                guard length == sliceSize else {
                    continue
                }
                recoverySlices[exponent] = RecoverySlice(
                    exponent: exponent, url: url, offset: offset)
            }
        }

        /// Nil if the file's description or slice checksums are missing.
        func file(_ fileID: Hash, isRecoverable: Bool) -> File? {
            guard let description = descriptions[fileID] else {
                return nil
            }
            let sliceCount =
                description.length / sliceSize + (description.length % sliceSize == 0 ? 0 : 1)
            // An empty file has no slices to list.
            let slices = checksums[fileID] ?? (sliceCount == 0 ? [] : nil)
            // Only repair needs to know which slices are damaged, so files it can't recover may go without.
            guard slices?.count == sliceCount || (slices == nil && !isRecoverable) else {
                return nil
            }
            return File(
                id: fileID, name: description.name, length: description.length,
                md5: description.md5,
                slices: slices, isRecoverable: isRecoverable)
        }

        var files: [File] = []
        var unknownFiles: [UnknownFile] = []
        let fileIDs = recoverableIDs.map { ($0, true) } + otherIDs.map { ($0, false) }
        for (fileID, isRecoverable) in fileIDs {
            guard let file = file(fileID, isRecoverable: isRecoverable) else {
                unknownFiles.append(UnknownFile(id: fileID, isRecoverable: isRecoverable))
                continue
            }
            files.append(file)
        }

        self.init(
            id: id, sliceSize: sliceSize, files: files, unknownFiles: unknownFiles,
            recoverySlices: recoverySlices.values.sorted { $0.exponent < $1.exponent })
    }

    /// Whether `url` is named like a .par2 file, such as `name.par2` or `name.vol00+01.par2`,
    /// ignoring case.
    public static func isPar2File(_ url: URL) -> Bool {
        baseName(of: url.lastPathComponent) != nil
    }

    /// The .par2 files of the set that `url` belongs to, judged by their names: `name.par2` and the
    /// recovery files `name.vol00+01.par2`, `name.vol01+02.par2` and so on, in `url`'s folder.
    /// `url` comes first, so its set is the one that `init(_:)` assembles.
    static func par2Files(alongside url: URL) -> [URL] {
        let folder = url.deletingLastPathComponent()
        guard let base = baseName(of: url.lastPathComponent),
            let names = try? FileManager.default.contentsOfDirectory(
                atPath: folder.path(percentEncoded: false))
        else {
            return [url]
        }
        let siblings =
            names
            .filter { $0 != url.lastPathComponent && baseName(of: $0) == base }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { folder.appending(path: $0) }
        return [url] + siblings
    }

    /// `name` for `name.par2` and `name.vol00+01.par2`, nil for files not named like .par2 files.
    private static func baseName(of fileName: String) -> Substring? {
        fileName.wholeMatch(of: /(.+?)(?:\.vol\d+[+-]\d+)?\.par2/.ignoresCase())?.1
    }
}
