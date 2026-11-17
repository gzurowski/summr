import CryptoKit

public enum HashAlgorithm: Sendable {
    case md5

    /// The corresponding CryptoKit hash function type.
    var hashFunction: any HashFunction.Type {
        switch self {
        case .md5: Insecure.MD5.self
        }
    }

    /// Digest length in bytes.
    public var digestLength: Int {
        switch self {
        case .md5: 16
        }
    }

    /// Extension of checksum files, without the dot.
    public var fileExtension: String {
        switch self {
        case .md5: "md5"
        }
    }

    /// Name used in BSD-style lines such as `MD5 (a.txt) = ...`.
    public var bsdTag: String {
        switch self {
        case .md5: "MD5"
        }
    }
}
