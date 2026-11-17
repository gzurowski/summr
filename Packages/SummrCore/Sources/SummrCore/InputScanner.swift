import Foundation

/// Expands the files and folders given to a create job into the flat list of files to hash.
public enum InputScanner {
    public struct File: Hashable, Sendable {
        public var url: URL
        /// In bytes.
        public var size: Int
    }

    /// Scans the given URLs and returns the flat list of files to hash.
    /// Files given explicitly are always included.
    /// Folders are searched recursively and keep only regular files that aren't hidden and
    /// aren't checksum files of `algorithm`, so re-hashing a folder doesn't list its own checksum file.
    /// Symbolic links inside folders are skipped.
    ///
    /// Anything that can't be inspected or listed is returned with size 0, so hashing it reports
    /// why it is unreadable instead of it going missing silently.
    ///
    /// Throws `CancellationError` if the current task is cancelled, checked before each item.
    public static func scan(_ urls: [URL], algorithm: HashAlgorithm) throws -> [File] {
        var seenPaths: Set<String> = []
        var files: [File] = []
        for url in urls {
            for file in try expand(url, algorithm: algorithm)
            where seenPaths.insert(file.url.pathResolvingFolderLinks).inserted {
                files.append(file)
            }
        }
        return files
    }

    /// Expands a single URL into the flat list of files to hash, following the same rules as `scan`.
    private static func expand(_ url: URL, algorithm: HashAlgorithm) throws -> [File] {
        let isLink =
            (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        let target = isLink ? url.resolvingSymlinksInPath() : url
        guard let values = try? target.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        else {
            return [File(url: url, size: 0)]
        }
        if values.isDirectory == true {
            return try contents(of: target, algorithm: algorithm)
        }
        return [File(url: url, size: values.fileSize ?? 0)]
    }

    /// Returns the contents of a folder, filtering out hidden files and checksum files of `algorithm`.
    private static func contents(of folder: URL, algorithm: HashAlgorithm) throws -> [File] {
        // Describes the item itself, so symbolic links, devices and pipes are not regular files.
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        var files: [File] = []
        let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys),
            errorHandler: { url, _ in
                files.append(File(url: url, size: 0))
                return true
            })
        guard let enumerator else {
            return [File(url: folder, size: 0)]
        }

        for case let url as URL in enumerator {
            try Task.checkCancellation()
            if url.lastPathComponent.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: keys) else {
                files.append(File(url: url, size: 0))
                continue
            }
            guard values.isRegularFile == true,
                url.pathExtension.lowercased() != algorithm.fileExtension
            else {
                continue
            }
            files.append(File(url: url, size: values.fileSize ?? 0))
        }
        return files.sorted {
            $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
        }
    }
}

extension URL {
    /// The path with links resolved in the folders above the item, but not in the item itself,
    /// so a link and its destination stay distinct. The folder enumerator resolves links in the
    /// path it was given, so paths are compared in this form.
    var pathResolvingFolderLinks: String {
        deletingLastPathComponent().resolvingSymlinksInPath().appending(path: lastPathComponent)
            .path
    }
}
