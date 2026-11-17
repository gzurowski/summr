import Foundation

/// Provides utilities for exporting checksums of files, including default folder and file names, and relative paths.
public enum ChecksumExport {
    public struct HashedFile: Hashable, Sendable {
        public var url: URL
        /// Lower-case hex.
        public var digest: String
    }

    /// The deepest folder that contains all files.
    public static func defaultFolder(for files: [URL]) -> URL {
        let folders = files.map { components(ofFolder: $0.deletingLastPathComponent()) }
        var common = folders.first ?? []
        for folder in folders.dropFirst() {
            common = zip(common, folder).prefix { $0 == $1 }.map(\.0)
        }
        return URL(filePath: "/" + common.joined(separator: "/"), directoryHint: .isDirectory)
    }

    /// `<file name>.md5` for a single file, `<folder name>.md5` for several.
    public static func defaultFileName(for files: [URL], algorithm: HashAlgorithm) -> String {
        let name =
            files.count == 1
            ? files[0].lastPathComponent : defaultFolder(for: files).lastPathComponent
        guard name != "/" else {
            return "checksums.\(algorithm.fileExtension)"
        }
        return "\(name).\(algorithm.fileExtension)"
    }

    /// Paths are relative to `folder` for files inside it, and absolute for all others.
    public static func list(_ files: [HashedFile], savedIn folder: URL, algorithm: HashAlgorithm)
        -> ChecksumList
    {
        let base = components(ofFolder: folder)
        let entries = files.map { file in
            let components = Array(
                URL(filePath: file.url.pathResolvingFolderLinks).pathComponents.dropFirst())
            guard components.starts(with: base) else {
                return ChecksumList.Entry(
                    digest: file.digest, path: file.url.path(percentEncoded: false))
            }
            return ChecksumList.Entry(
                digest: file.digest, path: components.dropFirst(base.count).joined(separator: "/"))
        }
        return ChecksumList(algorithm: algorithm, entries: entries)
    }

    /// Resolved like `URL.pathResolvingFolderLinks`, so paths from the save panel and from the
    /// folder enumerator compare equal. Without the leading "/".
    private static func components(ofFolder folder: URL) -> [String] {
        Array(folder.resolvingSymlinksInPath().pathComponents.dropFirst())
    }
}

extension JobState where Preparation == [InputScanner.File], Outcome == CreateJob.Outcome {
    /// The files at `indices` that were hashed, in item order.
    public func hashedFiles(at indices: some Collection<Int>) -> [ChecksumExport.HashedFile] {
        guard let files = preparation else {
            return []
        }
        return indices.sorted().compactMap { index in
            guard case .finished(.hashed(let digest)) = statuses[index] else {
                return nil
            }
            return ChecksumExport.HashedFile(url: files[index].url, digest: digest)
        }
    }

    public var hashedFiles: [ChecksumExport.HashedFile] {
        hashedFiles(at: statuses.indices)
    }
}
