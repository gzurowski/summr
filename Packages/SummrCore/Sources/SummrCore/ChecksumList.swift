/// The contents of a checksum file: one digest per file.
public struct ChecksumList: Hashable, Sendable {
    public struct Entry: Hashable, Sendable {
        /// Lower-case hex.
        public let digest: String
        /// Relative to the checksum file's folder, or absolute.
        public let path: String

        public init(digest: String, path: String) {
            self.digest = digest.lowercased()
            self.path = path
        }
    }

    public var algorithm: HashAlgorithm
    public var entries: [Entry]

    public init(algorithm: HashAlgorithm, entries: [Entry]) {
        self.algorithm = algorithm
        self.entries = entries
    }
}
