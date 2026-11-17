import Foundation

/// Hashes files and folders to create a checksum file.
public enum CreateJob {
    public enum Outcome: Hashable, Sendable {
        /// Lower-case hex.
        case hashed(digest: String)
        case unreadable(reason: String)
    }

    /// `prepared` reports the scanned files, see `InputScanner.scan`.
    public typealias Event = JobEvent<[InputScanner.File], Outcome>
    public typealias State = JobState<[InputScanner.File], Outcome>

    public static func events(for urls: [URL], algorithm: HashAlgorithm) -> AsyncStream<Event> {
        Job.stream { report in
            await run(urls, algorithm: algorithm, report: report)
        }
    }

    @concurrent
    static func run(
        _ urls: [URL], algorithm: HashAlgorithm, report: @escaping @Sendable (Event) -> Void
    ) async {
        guard let files = try? InputScanner.scan(urls, algorithm: algorithm) else {
            return
        }
        report(.prepared(files))

        await Job.digest(files.map(\.url), algorithm: algorithm, report: report) { _, result in
            switch result {
            case .success(let digest): .hashed(digest: digest)
            case .failure(let error): .unreadable(reason: error.reason)
            }
        }
    }
}
