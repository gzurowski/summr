import Foundation

/// Checks files against the digests listed in checksum files.
public enum VerifyJob {
    public enum Outcome: Hashable, Sendable {
        case match
        /// `actual` is lower-case hex.
        case mismatch(actual: String)
        case missing
        case unreadable(ReadError)
    }

    public struct Item: Hashable, Sendable {
        /// As written in the checksum file.
        public var path: String
        public var url: URL
        /// In bytes; 0 if the file can't be inspected.
        public var size: Int
        /// Lower-case hex.
        public var expectedDigest: String
        /// From the checksum file's extension.
        public var algorithm: HashAlgorithm
    }

    public struct ChecksumFile: Hashable, Sendable {
        public var url: URL
        public var unreadableLines: [ChecksumFormat.UnreadableLine]
        /// Why the checksum file itself couldn't be read, if it couldn't.
        public var failure: ReadError?
    }

    public struct Preparation: Hashable, Sendable {
        /// The entries of all checksum files, in order.
        public var items: [Item]
        public var checksumFiles: [ChecksumFile]
    }

    public typealias Event = JobEvent<Preparation, Outcome>
    public typealias State = JobState<Preparation, Outcome>

    /// How many finished items ended in each outcome.
    public struct Tally: Hashable, Sendable {
        public var matched = 0
        public var mismatched = 0
        public var missing = 0
        public var unreadable = 0

        public var failed: Int { mismatched + missing + unreadable }
    }

    /// Each checksum file's extension names its algorithm, see `HashAlgorithm(fileExtension:)`.
    public static func events(for checksumFiles: [URL], parallelism: Parallelism = .automatic)
        -> AsyncStream<Event>
    {
        Job.stream { report in
            await run(checksumFiles, parallelism: parallelism, report: report)
        }
    }

    @concurrent
    static func run(
        _ checksumFiles: [URL], parallelism: Parallelism = .automatic,
        report: @escaping @Sendable (Event) -> Void
    ) async {
        let preparation = prepare(checksumFiles)
        report(.prepared(preparation))

        let items = preparation.items
        await Job.digest(items.map { ($0.url, $0.algorithm) }, parallelism: parallelism, report: report) { index, result in
            switch result {
            case .success(items[index].expectedDigest): .match
            case .success(let digest): .mismatch(actual: digest)
            case .failure(let error as POSIXError) where [.ENOENT, .ENOTDIR].contains(error.code): .missing
            case .failure(let error): .unreadable(ReadError(error))
            }
        }
    }

    private static func prepare(_ checksumFiles: [URL]) -> Preparation {
        var items: [Item] = []
        var files: [ChecksumFile] = []
        for checksumFile in checksumFiles {
            guard let algorithm = HashAlgorithm(fileExtension: checksumFile.pathExtension) else {
                // Not a checksum file: "Inappropriate file type or format".
                files.append(ChecksumFile(url: checksumFile, unreadableLines: [], failure: ReadError(.EFTYPE)))
                continue
            }
            let data: Data
            do {
                data = try Data(contentsOf: checksumFile)
            } catch {
                files.append(ChecksumFile(url: checksumFile, unreadableLines: [], failure: ReadError(error)))
                continue
            }

            let result = ChecksumFormat.parse(data, algorithm: algorithm, fileName: checksumFile.lastPathComponent)
            files.append(ChecksumFile(url: checksumFile, unreadableLines: result.unreadableLines))
            let folder = checksumFile.deletingLastPathComponent()
            for entry in result.list.entries {
                let url = resolve(entry.path, in: folder)
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                items.append(
                    Item(path: entry.path, url: url, size: size, expectedDigest: entry.digest, algorithm: algorithm))
            }
        }
        return Preparation(items: items, checksumFiles: files)
    }

    public static func tally(_ state: State) -> Tally {
        var tally = Tally()
        for case .finished(let outcome) in state.statuses {
            switch outcome {
            case .match: tally.matched += 1
            case .mismatch: tally.mismatched += 1
            case .missing: tally.missing += 1
            case .unreadable: tally.unreadable += 1
            }
        }
        return tally
    }

    /// Resolves relative paths against the checksum file's folder. A path containing `\` is tried
    /// as written first, then with `/` separators, for files written by Windows tools.
    static func resolve(_ path: String, in folder: URL) -> URL {
        let url = URL(filePath: path, relativeTo: folder).absoluteURL
        guard path.contains("\\"), !FileManager.default.fileExists(atPath: url.path) else {
            return url
        }
        let path = path.replacing("\\", with: "/")
        return URL(filePath: path, relativeTo: folder).absoluteURL
    }
}
