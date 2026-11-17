import Foundation
import Testing
@testable import SummrCore

private func files(sizes: [Int]) -> [InputScanner.File] {
    sizes.enumerated().map { InputScanner.File(url: URL(filePath: "/\($0.offset).txt"), size: $0.element) }
}

struct JobStateTests {
    @Test func tracksEachItemAndTheBytesProcessed() {
        var state = CreateJob.State()
        state.apply(.prepared(files(sizes: [10, 0, 5])))
        #expect(state.statuses == [.waiting, .waiting, .waiting])
        #expect(state.totalBytes == 15)

        state.apply(.started(index: 0))
        state.apply(.progress(index: 0, bytesRead: 4))
        #expect(state.statuses[0] == .running(bytesRead: 4))
        #expect(state.processedBytes == 4)

        state.apply(.finished(index: 0, .hashed(digest: "a")))
        state.apply(.started(index: 1))
        state.apply(.finished(index: 1, .unreadable(ReadError(.EACCES))))
        #expect(state.statuses == [.finished(.hashed(digest: "a")), .finished(.unreadable(ReadError(.EACCES))), .waiting])
        #expect(state.finishedCount == 2)
        #expect(state.processedBytes == 10)
        #expect(state.fractionCompleted == 10.0 / 15.0)
    }

    @Test func capsBytesOfFileThatGrewAtItsScannedSize() {
        var state = CreateJob.State()
        state.apply(.prepared(files(sizes: [5])))

        state.apply(.started(index: 0))
        state.apply(.progress(index: 0, bytesRead: 8))
        #expect(state.processedBytes == 5)

        state.apply(.finished(index: 0, .hashed(digest: "a")))
        #expect(state.processedBytes == 5)
        #expect(state.fractionCompleted == 1)
    }

    @Test func keepsTheFurthestItemStarted() {
        var state = CreateJob.State()
        state.apply(.prepared(files(sizes: [1, 1, 1])))
        #expect(state.lastStartedIndex == nil)

        state.apply(.started(index: 0))
        state.apply(.started(index: 2))
        state.apply(.started(index: 1))
        #expect(state.lastStartedIndex == 2)

        state.apply(.finished(index: 2, .hashed(digest: "a")))
        #expect(state.lastStartedIndex == 2)
    }

    @Test func countsItemsWhenAllAreEmpty() {
        var state = CreateJob.State()
        #expect(state.fractionCompleted == 0)

        state.apply(.prepared(files(sizes: [0, 0])))
        state.apply(.started(index: 0))
        state.apply(.finished(index: 0, .hashed(digest: "a")))
        #expect(state.fractionCompleted == 0.5)
    }

    @Test func talliesVerifyOutcomes() {
        let item = VerifyJob.Item(path: "a.txt", url: URL(filePath: "/a.txt"), size: 0, expectedDigest: "a", algorithm: .md5)
        var state = VerifyJob.State()
        state.apply(.prepared(VerifyJob.Preparation(items: Array(repeating: item, count: 6), checksumFiles: [])))
        let outcomes: [VerifyJob.Outcome] = [.match, .match, .mismatch(actual: "b"), .missing, .unreadable(ReadError(.EACCES))]
        for (index, outcome) in outcomes.enumerated() {
            state.apply(.finished(index: index, outcome))
        }

        #expect(VerifyJob.tally(state) == VerifyJob.Tally(matched: 2, mismatched: 1, missing: 1, unreadable: 1))
        #expect(VerifyJob.tally(state).failed == 3)
    }
}
