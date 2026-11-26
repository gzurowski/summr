import Foundation

/// What a create or verify job reports while it runs.
/// Items are referred to by their index in the list reported by `prepared`.
public enum JobEvent<Preparation: Sendable, Outcome: Sendable>: Sendable {
    /// How much a job that reads a lot to find its items has read, before `prepared`. Reported
    /// first with nothing read, then at most every `Job.progressInterval`.
    case preparing(bytesRead: Int, totalBytes: Int)
    /// Everything the job will hash, reported once before any item starts.
    case prepared(Preparation)
    case started(index: Int)
    /// Reported at most every `Job.progressInterval` per item, so thousands of chunks don't flood the UI.
    case progress(index: Int, bytesRead: Int)
    case finished(index: Int, Outcome)
}

extension JobEvent: Equatable where Preparation: Equatable, Outcome: Equatable {}

enum Job {
    static let progressInterval: Duration = .milliseconds(100)

    /// Runs `work` in a new task that reports through the returned stream.
    /// The task is cancelled when the consumer stops listening.
    static func stream<Event: Sendable>(
        _ work: @escaping @Sendable (_ report: @escaping @Sendable (Event) -> Void) async -> Void
    ) -> AsyncStream<Event> {
        AsyncStream { continuation in
            let task = Task {
                await work { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Hashes each file with its algorithm, see `process`.
    @concurrent
    static func digest<Preparation, Outcome>(
        _ files: [(url: URL, algorithm: HashAlgorithm)],
        parallelism: Parallelism,
        report: @escaping @Sendable (JobEvent<Preparation, Outcome>) -> Void,
        outcome: @escaping @Sendable (_ index: Int, Result<String, any Error>) -> Outcome
    ) async {
        await process(files.map(\.url), parallelism: parallelism, report: report) {
            index, progress throws(CancellationError) in
            let file = files[index]
            let result = Result { try FileDigester.digest(of: file.url, algorithm: file.algorithm, progress: progress) }
            if case .failure(let error as CancellationError) = result {
                throw error
            }
            return outcome(index, result)
        }
    }

    /// Runs `work` on each file, as many at a time as `parallelism` allows, and reports each one's
    /// start, progress and outcome. `work` gets the file's index and reports the bytes it has read
    /// to `progress`. Returns early when the current task is cancelled, without reporting outcomes
    /// for the files that `work` stopped.
    @concurrent
    static func process<Preparation, Outcome>(
        _ urls: [URL],
        parallelism: Parallelism,
        report: @escaping @Sendable (JobEvent<Preparation, Outcome>) -> Void,
        work: @escaping @Sendable (_ index: Int, _ progress: (Int) -> Void) throws(CancellationError) -> Outcome
    ) async {
        let limit = parallelism.limit(for: urls)
        await withTaskGroup(of: Void.self) { group in
            for index in urls.indices {
                if index >= limit {
                    await group.next()
                }
                guard !Task.isCancelled else {
                    break
                }
                group.addTask {
                    report(.started(index: index))
                    var lastReport = ContinuousClock.now
                    let outcome = try? work(index) { bytesRead in
                        let now = ContinuousClock.now
                        guard now - lastReport >= progressInterval else {
                            return
                        }
                        lastReport = now
                        report(.progress(index: index, bytesRead: bytesRead))
                    }
                    guard let outcome else {
                        return
                    }
                    report(.finished(index: index, outcome))
                }
            }
        }
    }
}
