import Foundation

/// Reads and writes checksum files in the line format of their algorithm, see `HashAlgorithm.lineFormat`.
public enum ChecksumFormat {
    public struct ParseResult: Hashable, Sendable {
        public var list: ChecksumList
        public var unreadableLines: [UnreadableLine]
    }

    public struct UnreadableLine: Hashable, Sendable {
        /// Indexed from 1.
        public var number: Int
        public var text: String
    }

    /// The line style of MD5 and SHA files. SFV files have only one.
    public enum HashListStyle: String, CaseIterable, Sendable {
        /// `<hash>  <name>`, as `md5sum` and `sha256sum` write it.
        case gnu
        /// `<hash> *<name>`, as `md5sum -b` and many Windows tools write it.
        case gnuBinary
        /// `MD5 (<name>) = <hash>`, as `md5` and `md5sum --tag` write it.
        case bsd
    }

    /// The line breaks and path separators for the target platform.
    public enum Platform: String, CaseIterable, Sendable {
        /// Unix line breaks (LF) and `/` separators.
        case unix
        /// Windows line breaks (CRLF) and `\` separators.
        case windows
    }

    /// The line style and letter case of checksum entries. Parsing reads every style regardless.
    public struct WriteOptions: Hashable, Sendable {
        public var hashListStyle: HashListStyle
        public var uppercase: Bool
        public var platform: Platform

        public init(
            hashListStyle: HashListStyle = .gnu, uppercase: Bool = false, platform: Platform = .unix
        ) {
            self.hashListStyle = hashListStyle
            self.uppercase = uppercase
            self.platform = platform
        }
    }

    /// Parses the contents of a checksum file.
    /// `fileName` is the checksum file's own name, which a bare hash refers to.
    public static func parse(_ data: Data, algorithm: HashAlgorithm, fileName: String)
        -> ParseResult
    {
        let format = algorithm.lineFormat.init(algorithm: algorithm, fileName: fileName)
        var entries: [ChecksumList.Entry] = []
        var unreadableLines: [UnreadableLine] = []

        // "\r\n" is a single Character in Swift, so it has to be named as a separator of its own.
        let lines = decode(data).split(omittingEmptySubsequences: false) {
            $0 == "\n" || $0 == "\r\n"
        }
        for (index, line) in lines.enumerated() {
            let content = line.drop { $0 == " " || $0 == "\t" }
            if content.isEmpty || format.isComment(content) {
                continue
            }
            guard let fields = format.fields(of: content),
                let entry = entry(digest: fields.digest, path: fields.path, algorithm: algorithm)
            else {
                unreadableLines.append(UnreadableLine(number: index + 1, text: String(line)))
                continue
            }
            entries.append(entry)
        }
        return ParseResult(
            list: ChecksumList(algorithm: algorithm, entries: entries),
            unreadableLines: unreadableLines)
    }

    /// Writes the comment, if any, then one line per entry, sorted by path. Save the result as UTF-8.
    public static func serialize(
        _ list: ChecksumList, options: WriteOptions, comment: String? = nil
    ) -> String {
        let format = list.algorithm.lineFormat
        let header = comment.map { [format.commentPrefix + $0] } ?? []
        let entries = list.entries
            .sorted { $0.path < $1.path }
            .map { entry in
                let digest = options.uppercase ? entry.digest.uppercased() : entry.digest
                let path = options.platform == .windows ? windowsPath(entry.path) : entry.path
                return switch list.algorithm {
                case .md5, .sha1, .sha256, .sha512:
                    HashListFormat.line(
                        digest: digest, path: path, algorithm: list.algorithm,
                        style: options.hashListStyle)
                case .crc32:
                    SFVFormat.line(digest: digest, path: path)
                }
            }
        let lineBreak = options.platform == .windows ? "\r\n" : "\n"
        return (header + entries).map { $0 + lineBreak }.joined()
    }

    /// Converts a relative path to use Windows-style separators.
    /// If the path starts with `/`, it means the path is an absolute
    /// on the current system and should not be modified.
    private static func windowsPath(_ path: String) -> String {
        guard !path.hasPrefix("/") else {
            return path
        }
        return path.replacing("/", with: #"\"#)
    }

    /// Nil unless the digest has the algorithm's length and the path names something.
    private static func entry(digest: Substring, path: String, algorithm: HashAlgorithm)
        -> ChecksumList.Entry?
    {
        let path = removingDotSlash(path)
        guard digest.count == algorithm.digestLength * 2, !path.isEmpty else {
            return nil
        }
        return ChecksumList.Entry(digest: String(digest), path: path)
    }

    private static func removingDotSlash(_ path: String) -> String {
        var path = Substring(path)
        while path.hasPrefix("./") {
            path = path.dropFirst(2)
        }
        return String(path)
    }

    /// Decodes a whole file: strips a UTF-8 byte-order mark, then decodes the rest like
    /// `decodeText(_:)`.
    static func decode(_ data: Data) -> String {
        decodeText(data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data)
    }

    /// Text that is not valid UTF-8 most likely comes from a Windows tool and is read as
    /// Windows-1252.
    static func decodeText(_ bytes: Data) -> String {
        if let text = String(validating: bytes, as: UTF8.self) {
            return text
        }
        return String(data: bytes, encoding: .windowsCP1252)
            ?? String(decoding: bytes, as: UTF8.self)
    }
}

/// The layout of a checksum file's lines. Parsing takes lines without their leading whitespace.
///
/// Parsing uses an instance per file to hold the line patterns: Regex isn't Sendable, so they
/// can't be static properties.
protocol LineFormat {
    /// `fileName` is the checksum file's own name.
    init(algorithm: HashAlgorithm, fileName: String)
    func isComment(_ line: Substring) -> Bool
    /// The digest and path as written, which `ChecksumFormat` then checks. Nil if the line doesn't fit.
    func fields(of line: Substring) -> (digest: Substring, path: String)?
    /// Starts a comment line written before the entries.
    static var commentPrefix: String { get }
}
