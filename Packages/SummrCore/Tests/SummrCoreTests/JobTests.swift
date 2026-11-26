import Foundation
import Synchronization
import Testing
@testable import SummrCore

private let emptyDigest = "d41d8cd98f00b204e9800998ecf8427e"
private let fox = Array("The quick brown fox jumps over the lazy dog".utf8)
private let foxDigest = "9e107d9d372bb6826bd81d3542a419d6"

extension AsyncStream {
    func all() async -> [Element] {
        await reduce(into: []) { $0.append($1) }
    }
}

/// Collects the events a job reports from several tasks at once.
private final class EventLog<Event: Sendable>: Sendable {
    private let storage = Mutex<[Event]>([])

    var events: [Event] { storage.withLock { $0 } }

    func append(_ event: Event) {
        storage.withLock { $0.append(event) }
    }
}

private func preparation<P, O>(of events: [JobEvent<P, O>]) throws -> P {
    let preparation = events.lazy.compactMap { if case .prepared(let preparation) = $0 { preparation } else { nil } }.first
    return try #require(preparation)
}

/// Each item's outcome, in item order.
private func outcomes<P, O>(of events: [JobEvent<P, O>]) -> [O] {
    events
        .compactMap { if case .finished(let index, let outcome) = $0 { (index, outcome) } else { nil } }
        .sorted { $0.0 < $1.0 }
        .map(\.1)
}

struct CreateJobTests {
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
    }

    @Test func hashesScannedFiles() async throws {
        try folder.file("files/empty.txt")
        try folder.file("files/fox.txt", fox)

        let events = await CreateJob.events(
            for: [folder.url.appending(path: "files"), folder.url.appending(path: "missing.txt")],
            algorithm: .md5
        ).all()

        #expect(try preparation(of: events).map(\.url.lastPathComponent) == ["empty.txt", "fox.txt", "missing.txt"])
        #expect(outcomes(of: events) == [
            .hashed(digest: emptyDigest),
            .hashed(digest: foxDigest),
            .unreadable(ReadError(.ENOENT)),
        ])
    }

    @Test func reportsEachFileInOrderWithLimitedParallelism() async throws {
        for number in 0..<10 {
            try folder.file("files/\(number).txt", Array("\(number)".utf8))
        }

        let events = await CreateJob.events(
            for: [folder.url.appending(path: "files")], algorithm: .md5, parallelism: .files(2)
        ).all()

        #expect(try preparation(of: events).count == 10)
        var running: Set<Int> = []
        var finished: Set<Int> = []
        var mostRunning = 0
        for event in events.dropFirst() {
            switch event {
            case .preparing:
                Issue.record("Reported reading before scanning")
            case .prepared:
                Issue.record("Prepared twice")
            case .started(let index):
                #expect(!finished.contains(index))
                running.insert(index)
                mostRunning = max(mostRunning, running.count)
            case .progress(let index, _):
                #expect(running.contains(index))
            case .finished(let index, _):
                #expect(running.remove(index) != nil)
                finished.insert(index)
            }
        }
        #expect(finished == Set(0..<10))
        #expect(mostRunning <= 2)
    }

    @Test func reportsNothingWhenCancelled() async throws {
        try folder.file("files/fox.txt", fox)
        let log = EventLog<CreateJob.Event>()
        withUnsafeCurrentTask { $0?.cancel() }

        await CreateJob.run([folder.url.appending(path: "files")], algorithm: .md5, report: log.append)

        #expect(log.events.isEmpty)
    }
}

struct VerifyJobTests {
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
    }

    @Test func reportsEachOutcome() async throws {
        try folder.file("match.txt", fox)
        try folder.file("mismatch.txt", fox)
        let locked = try folder.file("locked.txt", fox)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let sums = try folder.file("sums.md5", Array("""
            \(foxDigest)  match.txt
            \(emptyDigest)  mismatch.txt
            \(foxDigest)  missing.txt
            \(foxDigest)  locked.txt
            """.utf8))

        let events = await VerifyJob.events(for: [sums]).all()

        let items = try preparation(of: events).items
        #expect(items.map(\.path) == ["match.txt", "mismatch.txt", "missing.txt", "locked.txt"])
        #expect(items.map(\.size) == [fox.count, fox.count, 0, fox.count])
        #expect(outcomes(of: events) == [
            .match,
            .mismatch(actual: foxDigest),
            .missing,
            .unreadable(ReadError(.EACCES)),
        ])
    }

    @Test func usesEachChecksumFilesAlgorithm() async throws {
        try folder.file("fox.txt", fox)
        let md5 = try folder.file("fox.md5", Array("\(foxDigest)  fox.txt\n".utf8))
        let sfv = try folder.file("fox.sfv", Array("fox.txt 414FA339\n".utf8))
        let sums = try folder.file(
            "SHA256SUMS", Array("d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592  fox.txt\n".utf8))

        let events = await VerifyJob.events(for: [md5, sfv, sums]).all()

        #expect(try preparation(of: events).items.map(\.algorithm) == [.md5, .crc32, .sha256])
        #expect(outcomes(of: events) == [.match, .match, .match])
    }

    @Test func resolvesPathsAgainstEachChecksumFilesFolder() async throws {
        try folder.file("one/a.txt")
        try folder.file("two/a.txt", fox)
        let one = try folder.file("one/sums.md5", Array("\(emptyDigest)  a.txt\n".utf8))
        let two = try folder.file("two/sums.md5", Array("\(foxDigest)  a.txt\n".utf8))

        let events = await VerifyJob.events(for: [one, two]).all()

        #expect(outcomes(of: events) == [.match, .match])
    }

    @Test func resolvesBareHashesAbsolutePathsAndWindowsSeparators() async throws {
        try folder.file("fox.txt", fox)
        try folder.file("absolute.txt", fox)
        try folder.file("windows/fox.txt", fox)
        try folder.file(#"back\slash.txt"#, fox)
        let bare = try folder.file("fox.txt.md5", Array("\(foxDigest)\n".utf8))
        let sums = try folder.file("sums.md5", Array(#"""
            \#(foxDigest)  \#(folder.url.path)/absolute.txt
            \#(foxDigest)  windows\fox.txt
            \#(foxDigest)  back\slash.txt
            """#.utf8))

        let events = await VerifyJob.events(for: [bare, sums]).all()

        #expect(outcomes(of: events) == [.match, .match, .match, .match])
    }

    @Test func reportsProblemsWithChecksumFiles() async throws {
        let sums = try folder.file("sums.md5", Array("not a checksum\n\(emptyDigest)  missing.txt\n".utf8))
        let missing = folder.url.appending(path: "missing.md5")
        let unknown = try folder.file("notes.txt", Array("\(emptyDigest)  missing.txt\n".utf8))

        let events = await VerifyJob.events(for: [sums, missing, unknown]).all()

        let checksumFiles = try preparation(of: events).checksumFiles
        #expect(checksumFiles.map(\.unreadableLines) == [[ChecksumFormat.UnreadableLine(number: 1, text: "not a checksum")], [], []])
        #expect(checksumFiles.map(\.failure) == [nil, ReadError(.ENOENT), ReadError(.EFTYPE)])
    }

    @Test func hashesNothingWhenCancelled() async throws {
        try folder.file("fox.txt", fox)
        let sums = try folder.file("sums.md5", Array("\(foxDigest)  fox.txt\n".utf8))
        let log = EventLog<VerifyJob.Event>()
        withUnsafeCurrentTask { $0?.cancel() }

        await VerifyJob.run([sums], report: log.append)

        #expect(log.events.count == 1)
        #expect(try preparation(of: log.events).items.count == 1)
    }
}

private func tally(of events: [Par2VerifyJob.Event]) -> Par2VerifyJob.Tally {
    var state = Par2VerifyJob.State()
    for event in events {
        state.apply(event)
    }
    return Par2VerifyJob.tally(state)
}

struct Par2VerifyJobTests {
    private let folder: TemporaryDirectory
    private let digits = Array("0123456789".utf8)

    init() throws {
        folder = try TemporaryDirectory()
    }

    @Test func reportsEachOutcome() async throws {
        let names = ["damaged.txt", "extended.txt", "intact.txt", "locked.txt", "missing.txt", "truncated.txt"]
        let writer = Par2Writer(names.map { ($0, fox) })
        try folder.file("intact.txt", fox)
        try folder.file("damaged.txt", damaged(fox))
        try folder.file("truncated.txt", fox.prefix(20))
        try folder.file("extended.txt", fox + [0])
        let locked = try folder.file("locked.txt", fox)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let par2File = try folder.file("files.par2", writer.index)

        let events = await Par2VerifyJob.events(for: par2File).all()

        let items = try preparation(of: events).items
        #expect(items.map(\.file.name) == names)
        #expect(items.map(\.size) == [43, 44, 43, 43, 0, 20])
        #expect(outcomes(of: events) == [
            .damaged(damagedSlices: 1),
            // Only the data past its end differs.
            .damaged(damagedSlices: 0),
            .intact,
            .unreadable(ReadError(.EACCES)),
            .missing,
            // Its third slice ends early, and the three after it are missing.
            .damaged(damagedSlices: 4),
        ])
    }

    @Test func listsFilesByName() async throws {
        let writer = Par2Writer([("track 10.flac", fox), ("cover.jpg", fox), ("track 2.flac", fox)])
        let par2File = try folder.file("files.par2", writer.index)

        let events = await Par2VerifyJob.events(for: par2File).all()

        let preparation = try preparation(of: events)
        #expect(preparation.items.map(\.file.name) == ["cover.jpg", "track 2.flac", "track 10.flac"])
        // The set keeps its own order, which repair numbers the slices by.
        #expect(preparation.set?.files.map(\.name) == ["track 10.flac", "cover.jpg", "track 2.flac"])
    }

    @Test func verifiesSetWrittenByPar2cmdline() async throws {
        let copy = folder.url.appending(path: "Par2")
        try FileManager.default.copyItem(at: Fixtures.par2Folder, to: copy)
        let par2File = copy.appending(path: "files.par2")

        let intact = await Par2VerifyJob.events(for: par2File).all()
        var data = try Data(contentsOf: copy.appending(path: "data.bin"))
        data[100] ^= 0xFF
        try data.write(to: copy.appending(path: "data.bin"))
        let readme = try FileHandle(forWritingTo: copy.appending(path: "docs/readme.txt"))
        try readme.truncate(atOffset: 100)
        try readme.close()
        try FileManager.default.removeItem(at: copy.appending(path: "fox.txt"))
        let damaged = await Par2VerifyJob.events(for: par2File).all()

        #expect(outcomes(of: intact) == [.intact, .intact, .intact])
        #expect(tally(of: intact) == Par2VerifyJob.Tally(intact: 3, recoverySlices: 4))
        // data.bin, docs/readme.txt, fox.txt
        #expect(outcomes(of: damaged) == [.damaged(damagedSlices: 1), .damaged(damagedSlices: 3), .missing])
        // As `par2 verify` reports it: 16 of 21 slices available, and 4 recovery slices.
        let tally = tally(of: damaged)
        #expect(tally == Par2VerifyJob.Tally(damaged: 2, missing: 1, neededSlices: 5, recoverySlices: 4))
        #expect(!tally.hasEnoughRecoverySlices)
    }

    @Test func checksSlicesAcrossChunks() async throws {
        // Slices of 12 bytes don't divide the 1 MiB chunks that files are read in.
        let contents = (0..<FileDigester.chunkSize + 100).map { UInt8(truncatingIfNeeded: $0) }
        let writer = Par2Writer([("large.bin", contents)], sliceSize: 12)
        var damagedContents = contents
        damagedContents[0] ^= 0xFF
        try folder.file("large.bin", damagedContents)
        let par2File = try folder.file("files.par2", writer.index)

        let events = await Par2VerifyJob.events(for: par2File).all()

        #expect(outcomes(of: events) == [.damaged(damagedSlices: 1)])
    }

    @Test func padsSlicesLargerThanAChunk() async throws {
        let sliceSize = 2 * FileDigester.chunkSize + 4
        let contents = (0..<sliceSize + 43).map { UInt8(truncatingIfNeeded: $0) }
        let writer = Par2Writer([("damaged.bin", contents), ("intact.bin", contents)], sliceSize: sliceSize)
        try folder.file("damaged.bin", damaged(contents))
        try folder.file("intact.bin", contents)
        let par2File = try folder.file("files.par2", writer.index)

        let events = await Par2VerifyJob.events(for: par2File).all()

        #expect(outcomes(of: events) == [.damaged(damagedSlices: 1), .intact])
    }

    @Test func comparesFileOfOneSliceByItsMD5() async throws {
        // Padding these files to the slice size would take forever.
        let writer = Par2Writer([("damaged.txt", fox), ("intact.txt", fox)], sliceSize: Int.max - 3)
        try folder.file("damaged.txt", damaged(fox))
        try folder.file("intact.txt", fox)
        // Not the checksums of the slices, which would take as long.
        let checksums = (0..<2).map {
            writer.packet("PAR 2.0\0IFSC\0\0\0\0", writer.fileID($0) + Array(repeating: 0, count: 20))
        }
        let par2File = try folder.file(
            "files.par2",
            writer.main + writer.description(0) + checksums[0] + writer.description(1) + checksums[1])

        let events = await Par2VerifyJob.events(for: par2File).all()

        #expect(outcomes(of: events) == [.damaged(damagedSlices: 1), .intact])
    }

    @Test func findsDamagedSliceWithMatchingCRC() async throws {
        // The second slices have the same CRC-32, 4DDB0C25.
        let writer = Par2Writer([("words.txt", Array("abcdefghplumless".utf8))])
        try folder.file("words.txt", Array("abcdefghbuckeroo".utf8))
        let par2File = try folder.file("files.par2", writer.index)

        let events = await Par2VerifyJob.events(for: par2File).all()

        #expect(outcomes(of: events) == [.damaged(damagedSlices: 1)])
        #expect(!tally(of: events).hasEnoughRecoverySlices)
    }

    @Test func reportsHowMuchItReadsFirst() async throws {
        let writer = Par2Writer([("fox.txt", fox)])
        try folder.file("fox.txt", fox)
        let par2File = try folder.file("files.par2", writer.index)
        let recoverySlices = writer.recoverySlice(0) + writer.recoverySlice(1)
        try folder.file("files.vol00+02.par2", recoverySlices)

        let events = await Par2VerifyJob.events(for: par2File).all()

        #expect(events.first == .preparing(bytesRead: 0, totalBytes: writer.index.count + recoverySlices.count))
        #expect(try preparation(of: events).items.count == 1)
    }

    @Test func talliesTheRecoverySlicesRepairNeeds() async throws {
        let writer = Par2Writer([("damaged.txt", fox), ("missing.txt", digits)])
        try folder.file("damaged.txt", damaged(fox))
        let par2File = try folder.file("files.par2", writer.index)
        let recoveryFile = try folder.file("files.vol00+02.par2", writer.recoverySlice(0) + writer.recoverySlice(1))

        let tooFew = tally(of: await Par2VerifyJob.events(for: par2File).all())
        try folder.file("files.vol02+01.par2", writer.recoverySlice(2))
        let enough = tally(of: await Par2VerifyJob.events(for: par2File).all())
        let fromRecoveryFile = tally(of: await Par2VerifyJob.events(for: recoveryFile).all())

        // One slice of damaged.txt, both of missing.txt.
        #expect(tooFew == Par2VerifyJob.Tally(damaged: 1, missing: 1, neededSlices: 3, recoverySlices: 2))
        #expect(!tooFew.hasEnoughRecoverySlices)
        #expect(enough.recoverySlices == 3)
        #expect(enough.hasEnoughRecoverySlices)
        #expect(fromRecoveryFile == enough)
    }

    @Test func cannotRepairFilesTheSetOnlyVerifies() async throws {
        let writer = Par2Writer([("fox.txt", fox), ("digits.txt", digits)], recoverableCount: 1)
        try folder.file("fox.txt", fox)
        try folder.file("digits.txt", damaged(digits))
        // Without the checksums of the slices of digits.txt.
        let par2File = try folder.file(
            "files.par2", writer.main + writer.description(0) + writer.checksums(0) + writer.description(1))

        let events = await Par2VerifyJob.events(for: par2File).all()

        // digits.txt, fox.txt
        #expect(outcomes(of: events) == [.damaged(damagedSlices: nil), .intact])
        let tally = tally(of: events)
        #expect(tally == Par2VerifyJob.Tally(intact: 1, damaged: 1, unrecoverable: 1))
        #expect(!tally.hasEnoughRecoverySlices)
    }

    @Test func cannotRepairWithoutTheDetailsOfEveryRecoverableFile() async throws {
        let writer = Par2Writer([("fox.txt", fox), ("digits.txt", digits)])
        try folder.file("fox.txt", damaged(fox))
        try folder.file("digits.txt", digits)
        // Without the description of digits.txt.
        let par2File = try folder.file(
            "files.par2",
            writer.main + writer.description(0) + writer.checksums(0) + writer.checksums(1) + writer.recoverySlice(0))

        let events = await Par2VerifyJob.events(for: par2File).all()

        #expect(try preparation(of: events).items.map(\.file.name) == ["fox.txt"])
        let tally = tally(of: events)
        #expect(
            tally == Par2VerifyJob.Tally(damaged: 1, neededSlices: 1, recoverySlices: 1, hasUnknownRecoverableFiles: true))
        #expect(!tally.hasEnoughRecoverySlices)
    }

    @Test func reportsWhyTheSetCantBeRead() async throws {
        let notPar2 = try folder.file("notes.par2", Array("not a recovery set".utf8))
        let missing = folder.url.appending(path: "missing.par2")

        for (par2File, failure) in [(notPar2, ReadError(Par2Error.noRecoverySet)), (missing, ReadError(.ENOENT))] {
            let events = await Par2VerifyJob.events(for: par2File).all()

            // Reading, then the failure.
            #expect(events.count == 2)
            #expect(try preparation(of: events).failure == failure)
        }
    }

    @Test func reportsNoSetWhenCancelled() async throws {
        try folder.file("fox.txt", fox)
        let index = Par2Writer([("fox.txt", fox)]).index
        let par2File = try folder.file("files.par2", index)
        let log = EventLog<Par2VerifyJob.Event>()
        withUnsafeCurrentTask { $0?.cancel() }

        await Par2VerifyJob.run(par2File, report: log.append)

        // Only what it was about to read.
        #expect(log.events == [.preparing(bytesRead: 0, totalBytes: index.count)])
    }
}
