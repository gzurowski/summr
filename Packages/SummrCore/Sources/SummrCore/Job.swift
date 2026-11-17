import Foundation

/// What a create or verify job reports while it runs.
/// Items are referred to by their index in the list reported by `prepared`.
public enum JobEvent<Preparation: Sendable, Outcome: Sendable>: Sendable {
    /// Everything the job will hash, reported once before any item starts.
    case prepared(Preparation)
    case started(index: Int)
    /// Reported at most every `Job.progressInterval` per item, so thousands of chunks don't flood the UI.
    case progress(index: Int, bytesRead: Int)
    case finished(index: Int, Outcome)
}

extension JobEvent: Equatable where Preparation: Equatable, Outcome: Equatable {}

enum Job {
    static let maxParallelFiles = 4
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

    /// Hashes the files at `urls`, up to `maxParallelFiles` at a time, and reports each one's
    /// start, progress and outcome. Returns early when the current task is cancelled, without
    /// reporting outcomes for the files it stopped.
    @concurrent
    static func digest<Preparation, Outcome>(
        _ urls: [URL], algorithm: HashAlgorithm,
        report: @escaping @Sendable (JobEvent<Preparation, Outcome>) -> Void,
        outcome: @escaping @Sendable (_ index: Int, Result<String, any Error>) -> Outcome
    ) async {
        await withTaskGroup(of: Void.self) { group in
            for (index, url) in urls.enumerated() {
                if index >= maxParallelFiles {
                    await group.next()
                }
                guard !Task.isCancelled else {
                    break
                }
                group.addTask {
                    report(.started(index: index))
                    var lastReport = ContinuousClock.now
                    let result = Result {
                        try FileDigester.digest(of: url, algorithm: algorithm) { bytesRead in
                            let now = ContinuousClock.now
                            guard now - lastReport >= progressInterval else {
                                return
                            }
                            lastReport = now
                            report(.progress(index: index, bytesRead: bytesRead))
                        }
                    }
                    if case .failure(is CancellationError) = result {
                        return
                    }
                    report(.finished(index: index, outcome(index, result)))
                }
            }
        }
    }
}

/// Reasons for unreadable files that need more than showing them.
public enum UnreadableReason {
    /// Given when macOS privacy settings keep Summr out of a location such as Downloads.
    /// Ordinary file permissions give "Permission denied" instead.
    public static let notPermitted = POSIXError(.EPERM).reason
}

extension Error {
    /// A short description such as "Permission denied", for showing next to a file.
    var reason: String {
        let error = self as NSError
        if error.domain == NSPOSIXErrorDomain {
            return String(cString: strerror(Int32(error.code)))
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? any Error {
            return underlying.reason
        }
        return error.localizedDescription
    }
}
