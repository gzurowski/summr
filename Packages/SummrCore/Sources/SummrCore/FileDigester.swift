import Foundation

/// Hashes a file in chunks through one reused buffer, so memory stays flat for any file size.
public enum FileDigester {
    static let chunkSize = 1 << 20  // 1 MiB

    /// Returns the file's digest as lower-case hex.
    /// `progress` receives the number of bytes read so far after each chunk.
    /// Throws `CancellationError` if the current task is cancelled, checked before each chunk,
    /// and `POSIXError` if the file can't be opened or read.
    public static func digest(
        of url: URL, algorithm: HashAlgorithm, progress: (Int) -> Void = { _ in }
    ) throws -> String {
        try digest(of: url, using: algorithm.hasher, progress: progress)
    }

    private static func digest<H: StreamingHasher>(
        of url: URL, using _: H.Type, progress: (Int) -> Void
    ) throws -> String {
        var hasher = H()
        try forEachChunk(of: url, progress: progress) { hasher.update(bufferPointer: $0) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Passes the file's contents to `body` chunk by chunk.
    /// `progress` and errors as for `digest(of:algorithm:progress:)`.
    // POSIX reads rather than memory-mapping: an I/O error on a network or removable volume
    // would crash a mapped read instead of throwing.
    static func forEachChunk(
        of url: URL, progress: (Int) -> Void, _ body: (UnsafeRawBufferPointer) -> Void
    ) throws {
        let file = open(url.path(percentEncoded: false), O_RDONLY | O_CLOEXEC)
        guard file >= 0 else {
            throw POSIXError.current
        }
        defer { close(file) }

        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunkSize, alignment: 1)
        defer { buffer.deallocate() }

        var bytesRead = 0
        while true {
            try Task.checkCancellation()
            let count = read(file, buffer.baseAddress, buffer.count)
            if count < 0, errno == EINTR {
                continue
            }
            guard count >= 0 else {
                throw POSIXError.current
            }
            if count == 0 {
                break
            }
            body(UnsafeRawBufferPointer(rebasing: buffer[..<count]))
            bytesRead += count
            progress(bytesRead)
        }
    }
}

extension POSIXError {
    /// The error in `errno`.
    static var current: POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
