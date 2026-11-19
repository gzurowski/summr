import Foundation

/// Hashes files and folders to create a checksum file.
public enum CreateJob {
    public enum Outcome: Hashable, Sendable {
        /// Lower-case hex.
        case hashed(digest: String)
        case unreadable(ReadError)
    }

    /// `prepared` reports the scanned files, see `InputScanner.scan`.
    public typealias Event = JobEvent<[InputScanner.File], Outcome>
    public typealias State = JobState<[InputScanner.File], Outcome>

    public static func events(
        for urls: [URL], algorithm: HashAlgorithm, parallelism: Parallelism = .automatic
    ) -> AsyncStream<Event> {
        Job.stream { report in
            await run(urls, algorithm: algorithm, parallelism: parallelism, report: report)
        }
    }

    @concurrent
    static func run(
        _ urls: [URL], algorithm: HashAlgorithm, parallelism: Parallelism = .automatic,
        report: @escaping @Sendable (Event) -> Void
    ) async {
        guard let files = try? InputScanner.scan(urls) else {
            return
        }
        report(.prepared(files))

        await Job.digest(files.map { ($0.url, algorithm) }, parallelism: parallelism, report: report) { _, result in
            switch result {
            case .success(let digest): .hashed(digest: digest)
            case .failure(let error): .unreadable(ReadError(error))
            }
        }
    }
}
