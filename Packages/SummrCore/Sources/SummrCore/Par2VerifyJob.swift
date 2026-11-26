import CryptoKit
import Foundation
import zlib

/// Checks the files of a PAR2 recovery set, and whether its recovery slices can repair them.
public enum Par2VerifyJob {
    public enum Outcome: Hashable, Sendable {
        case intact
        /// `damagedSlices` counts the slices that differ from the set's checksums, including those
        /// missing from the file's end. 0 if only data past its end differs. Nil if the set doesn't
        /// list the checksums of the file's slices.
        case damaged(damagedSlices: Int?)
        case missing
        case unreadable(ReadError)
    }

    public struct Item: Hashable, Sendable {
        public var file: Par2Set.File
        public var url: URL
        /// Size of the file on disk, in bytes; 0 if it can't be inspected.
        public var size: Int
    }

    public struct Preparation: Hashable, Sendable {
        /// Nil if it couldn't be read, see `failure`.
        public var set: Par2Set?
        /// Why the set couldn't be read, if it couldn't.
        public var failure: ReadError?
        /// One per file of the set, in its order.
        public var items: [Item]
    }

    public typealias Event = JobEvent<Preparation, Outcome>
    public typealias State = JobState<Preparation, Outcome>

    /// How many finished items ended in each outcome, and whether repair can restore them.
    public struct Tally: Hashable, Sendable {
        public var intact = 0
        public var damaged = 0
        public var missing = 0
        public var unreadable = 0
        /// Failed files that the set only verifies, so repair can't restore them.
        public var unrecoverable = 0
        /// Damaged slices of the other failed files; all slices of missing and unreadable ones.
        /// Repair needs a recovery slice for each.
        public var neededSlices = 0
        public var recoverySlices = 0
        /// Repair needs the slices of every recoverable file, so it can't restore any without them.
        public var hasUnknownRecoverableFiles = false

        public var failed: Int { damaged + missing + unreadable }

        /// Whether repair can restore every failed file.
        public var canRepair: Bool {
            unrecoverable == 0 && !hasUnknownRecoverableFiles && neededSlices <= recoverySlices
        }
    }

    /// Verifies the set that `par2File` belongs to, read from it and the .par2 files named like it.
    public static func events(for par2File: URL, parallelism: Parallelism = .automatic)
        -> AsyncStream<Event>
    {
        Job.stream { report in
            await run(par2File, parallelism: parallelism, report: report)
        }
    }

    @concurrent
    static func run(
        _ par2File: URL, parallelism: Parallelism = .automatic,
        report: @escaping @Sendable (Event) -> Void
    ) async {
        let preparation = prepare(par2File)
        // Reading the .par2 files may have been stopped part way.
        guard !Task.isCancelled else {
            return
        }
        report(.prepared(preparation))
        guard let set = preparation.set else {
            return
        }

        let items = preparation.items
        await Job.process(items.map(\.url), parallelism: parallelism, report: report) {
            index, progress throws(CancellationError) in
            do {
                return try check(items[index], sliceSize: set.sliceSize, progress: progress)
            } catch let error as CancellationError {
                throw error
            } catch let error as POSIXError where [.ENOENT, .ENOTDIR].contains(error.code) {
                return .missing
            } catch {
                return .unreadable(ReadError(error))
            }
        }
    }

    private static func prepare(_ par2File: URL) -> Preparation {
        let set: Par2Set
        do {
            var packets = try Par2Packet.read(from: par2File)
            // Each .par2 file of a set repeats the packets that describe its files, so the others
            // only add recovery slices.
            for url in Par2Set.par2Files(alongside: par2File).dropFirst() {
                packets += (try? Par2Packet.read(from: url)) ?? []
            }
            set = try Par2Set(packets)
        } catch {
            return Preparation(failure: ReadError(error), items: [])
        }

        let folder = par2File.deletingLastPathComponent()
        let items = set.files.map { file in
            let url = VerifyJob.resolve(file.name, in: folder)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return Item(file: file, url: url, size: size)
        }
        return Preparation(set: set, items: items)
    }

    /// Reads the file once: its MD5 hash tells whether it's intact, and if it isn't, the CRC-32s
    /// of its slices tell which are damaged. Computing them costs little next to the MD5 hash.
    private static func check(_ item: Item, sliceSize: Int, progress: (Int) -> Void) throws
        -> Outcome
    {
        var md5 = Insecure.MD5()
        var crcs = SliceCRCs(sliceSize: sliceSize, length: item.file.length)
        try FileDigester.forEachChunk(of: item.url, progress: progress) { chunk in
            md5.update(bufferPointer: chunk)
            crcs.update(chunk)
        }
        if Par2Set.Hash(md5.finalize()) == item.file.md5 {
            return .intact
        }
        guard let slices = item.file.slices else {
            return .damaged(damagedSlices: nil)
        }
        let actual = crcs.finalize()
        let damaged = slices.indices.count { $0 >= actual.count || actual[$0] != slices[$0].crc32 }
        return .damaged(damagedSlices: damaged)
    }

    public static func tally(_ state: State) -> Tally {
        var tally = Tally()
        guard let preparation = state.preparation, let set = preparation.set else {
            return tally
        }
        tally.recoverySlices = set.recoverySlices.count
        tally.hasUnknownRecoverableFiles = set.unknownFiles.contains(where: \.isRecoverable)

        for case (let item, .finished(let outcome)) in zip(preparation.items, state.statuses) {
            // Recoverable files always list their slices.
            let allSlices = item.file.slices?.count ?? 0
            let neededSlices: Int
            switch outcome {
            case .intact:
                tally.intact += 1
                continue
            case .damaged(let damagedSlices):
                tally.damaged += 1
                neededSlices = damagedSlices ?? allSlices
            case .missing:
                tally.missing += 1
                neededSlices = allSlices
            case .unreadable:
                tally.unreadable += 1
                neededSlices = allSlices
            }
            guard item.file.isRecoverable else {
                tally.unrecoverable += 1
                continue
            }
            tally.neededSlices += neededSlices
        }
        return tally
    }
}

/// The CRC-32 of each slice of a file, from its contents chunk by chunk.
/// Data past the file's length in the set is left out, so it doesn't damage the last slice.
private struct SliceCRCs {
    let sliceSize: Int
    let length: Int
    var crcs: [UInt32] = []
    var crc: uLong = 0
    var position = 0

    mutating func update(_ chunk: UnsafeRawBufferPointer) {
        let end = min(chunk.count, length - position)
        var offset = 0
        while offset < end {
            let count = min(end - offset, sliceSize - position % sliceSize)
            crc = crc32_z(
                crc, chunk.baseAddress!.advanced(by: offset).assumingMemoryBound(to: Bytef.self),
                count)
            offset += count
            position += count
            if position % sliceSize == 0 {
                crcs.append(UInt32(crc))
                crc = 0
            }
        }
    }

    /// Pads a partial last slice with zeros, as the set's checksums do.
    func finalize() -> [UInt32] {
        guard position % sliceSize != 0 else {
            return crcs
        }
        let zeros = [UInt8](repeating: 0, count: sliceSize - position % sliceSize)
        return crcs + [UInt32(crc32_z(crc, zeros, zeros.count))]
    }
}
