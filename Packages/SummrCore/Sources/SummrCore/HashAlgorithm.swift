import CryptoKit

public enum HashAlgorithm: CaseIterable, Sendable {
    case md5
    /// Checksum files with CRC-32 digests are SFV files.
    case crc32

    /// The algorithm whose checksum files have this extension, ignoring case.
    public init?(fileExtension: String) {
        let fileExtension = fileExtension.lowercased()
        guard let algorithm = Self.allCases.first(where: { $0.fileExtension == fileExtension }) else {
            return nil
        }
        self = algorithm
    }

    var hasher: any StreamingHasher.Type {
        switch self {
        case .md5: CryptoKitHasher<Insecure.MD5>.self
        case .crc32: CRC32.self
        }
    }

    var lineFormat: any LineFormat.Type {
        switch self {
        case .md5: HashListFormat.self
        case .crc32: SFVFormat.self
        }
    }

    /// Digest length in bytes.
    public var digestLength: Int {
        switch self {
        case .md5: 16
        case .crc32: 4
        }
    }

    /// Extension of checksum files, without the dot.
    public var fileExtension: String {
        switch self {
        case .md5: "md5"
        case .crc32: "sfv"
        }
    }

    /// Name used in BSD-style lines such as `MD5 (a.txt) = ...`.
    public var bsdTag: String {
        switch self {
        case .md5: "MD5"
        case .crc32: "CRC32"
        }
    }
}
