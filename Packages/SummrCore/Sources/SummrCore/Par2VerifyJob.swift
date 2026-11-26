import CryptoKit
import Foundation

/// Checks the files of a PAR2 recovery set, and whether it has enough recovery slices to repair
/// them.
public enum Par2VerifyJob {
    public enum Outcome: Hashable, Sendable {
        case intact
        /// `damagedSlices` counts the slices that differ from the set's checksums, including those
        /// missing from the file's end. 0 if only data past its end differs. Nil if the set doesn't
        /// list the checksums of the file's slices, and data within its length differs.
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
        /// One per file of the set, in name order as Finder sorts names. The set orders its files
        /// by their IDs, which are hashes.
        public var items: [Item]
    }

    public typealias Event = JobEvent<Preparation, Outcome>
    public typealias State = JobState<Preparation, Outcome>

    /// How many finished items ended in each outcome, and how many recovery slices repairing them
    /// takes.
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

        /// Whether there are enough recovery slices to restore every failed file, as par2cmdline's
        /// verify reports it. Repair can still fail: recovery slices with some combinations of
        /// exponents can't rebuild some combinations of damaged slices, which only shows when
        /// repair solves for them.
        public var hasEnoughRecoverySlices: Bool {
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
        let preparation = prepare(par2File, report: report)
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

    /// Reads the set, reporting how much of its .par2 files it has read: their recovery slices
    /// can take a while.
    private static func prepare(_ par2File: URL, report: (Event) -> Void) -> Preparation {
        let urls = Par2Set.par2Files(alongside: par2File)
        let sizes = urls.map { (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        let totalBytes = sizes.reduce(0, +)
        report(.preparing(bytesRead: 0, totalBytes: totalBytes))
        var bytesBefore = 0
        var lastReport = ContinuousClock.now
        func progress(_ bytesRead: Int) {
            let now = ContinuousClock.now
            guard now - lastReport >= Job.progressInterval else {
                return
            }
            lastReport = now
            report(.preparing(bytesRead: bytesBefore + bytesRead, totalBytes: totalBytes))
        }

        let set: Par2Set
        do {
            var packets = try Par2Packet.read(from: par2File, progress: progress)
            // Each .par2 file of a set repeats the packets that describe its files, so the others
            // only add recovery slices.
            for index in urls.indices.dropFirst() {
                bytesBefore += sizes[index - 1]
                packets += (try? Par2Packet.read(from: urls[index], progress: progress)) ?? []
            }
            set = try Par2Set(packets)
        } catch {
            return Preparation(failure: ReadError(error), items: [])
        }

        let folder = par2File.deletingLastPathComponent()
        let items = set.files
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { file in
                let url = VerifyJob.resolve(file.name, in: folder)
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                return Item(file: file, url: url, size: size)
            }
        return Preparation(set: set, items: items)
    }

    /// Reads the file once to compare the MD5 hash of each slice, as par2cmdline does: if they all
    /// match and the file has its length, its whole MD5 hash adds nothing. CRC-32s would be faster,
    /// but a damaged slice can have the same CRC-32.
    /// A file of one slice is compared by its whole MD5 hash instead, which needs no padding: a set
    /// can declare slices far larger than its files.
    private static func check(_ item: Item, sliceSize: Int, progress: (Int) -> Void) throws
        -> Outcome
    {
        guard let slices = item.file.slices, slices.count > 1 else {
            return try checkWhole(item, progress: progress)
        }

        var hashes = SliceHashes(sliceSize: sliceSize, length: item.file.length)
        var bytesRead = 0
        try FileDigester.forEachChunk(of: item.url, progress: progress) { chunk in
            hashes.update(chunk)
            bytesRead += chunk.count
        }
        let actual = try hashes.finalize()
        let damaged = slices.indices.count { $0 >= actual.count || actual[$0] != slices[$0].md5 }
        if damaged > 0 || bytesRead != item.file.length {
            return .damaged(damagedSlices: damaged)
        }
        return .intact
    }

    /// Compares the MD5 hash of the file, up to its length in the set.
    private static func checkWhole(_ item: Item, progress: (Int) -> Void) throws -> Outcome {
        let length = item.file.length
        var md5 = Insecure.MD5()
        var bytesRead = 0
        try FileDigester.forEachChunk(of: item.url, progress: progress) { chunk in
            md5.update(bufferPointer: UnsafeRawBufferPointer(rebasing: chunk.prefix(max(length - bytesRead, 0))))
            bytesRead += chunk.count
        }
        if Par2Set.Hash(md5.finalize()) != item.file.md5 {
            return .damaged(damagedSlices: item.file.slices?.count)
        }
        if bytesRead != length {
            return .damaged(damagedSlices: 0)
        }
        return .intact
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

/// The MD5 hash of each slice of a file, from its contents chunk by chunk.
/// Data past the file's length in the set is left out, so it doesn't damage the last slice.
private struct SliceHashes {
    let sliceSize: Int
    let length: Int
    var hashes: [Par2Set.Hash] = []
    var md5 = Insecure.MD5()
    var position = 0

    mutating func update(_ chunk: UnsafeRawBufferPointer) {
        let end = min(chunk.count, length - position)
        var offset = 0
        while offset < end {
            let count = min(end - offset, sliceSize - position % sliceSize)
            md5.update(bufferPointer: UnsafeRawBufferPointer(rebasing: chunk[offset..<offset + count]))
            offset += count
            position += count
            if position % sliceSize == 0 {
                hashes.append(Par2Set.Hash(md5.finalize()))
                md5 = Insecure.MD5()
            }
        }
    }

    /// Pads a partial last slice with zeros, as the set's checksums do. That padding is shorter
    /// than the file, which has more than one slice. A slice that the file ends in early is left
    /// out instead, so it counts as damaged: its padding could be as long as a slice.
    /// Throws `CancellationError` if the current task is cancelled.
    func finalize() throws -> [Par2Set.Hash] {
        guard position % sliceSize != 0, position == length else {
            return hashes
        }
        var md5 = md5
        var padding = sliceSize - position % sliceSize
        // In chunks, since a set can declare slices larger than memory.
        let zeros = [UInt8](repeating: 0, count: min(padding, FileDigester.chunkSize))
        while padding > 0 {
            try Task.checkCancellation()
            let count = min(padding, zeros.count)
            md5.update(data: zeros[..<count])
            padding -= count
        }
        return hashes + [Par2Set.Hash(md5.finalize())]
    }
}
