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

    /// The line style of MD5 files. SFV files have only one.
    public enum HashListStyle: String, CaseIterable, Sendable {
        /// `<hash>  <name>`, as `md5sum` writes it.
        case gnu
        /// `<hash> *<name>`, as `md5sum -b` and many Windows tools write it.
        case gnuBinary
        /// `MD5 (<name>) = <hash>`, as `md5` and `md5sum --tag` write it.
        case bsd
    }

    /// How `serialize` writes a checksum file. Parsing reads every style regardless.
    public struct WriteOptions: Hashable, Sendable {
        public var hashListStyle: HashListStyle
        public var uppercase: Bool
        /// Written as a comment line before the entries.
        public var comment: String?

        public init(hashListStyle: HashListStyle = .gnu, uppercase: Bool = false, comment: String? = nil) {
            self.hashListStyle = hashListStyle
            self.uppercase = uppercase
            self.comment = comment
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
    public static func serialize(_ list: ChecksumList, options: WriteOptions) -> String {
        let format = list.algorithm.lineFormat
        let comment = options.comment.map { [format.commentPrefix + $0] } ?? []
        let entries = list.entries
            .sorted { $0.path < $1.path }
            .map { entry in
                format.line(
                    digest: options.uppercase ? entry.digest.uppercased() : entry.digest, path: entry.path,
                    algorithm: list.algorithm, style: options.hashListStyle)
            }
        return (comment + entries).map { $0 + "\n" }.joined()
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

    /// Strips a UTF-8 byte-order mark. Text that is not valid UTF-8 most likely comes from a
    /// Windows tool and is read as Windows-1252.
    private static func decode(_ data: Data) -> String {
        let bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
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
    /// One line without its line break. `digest` is in the letter case to write.
    static func line(
        digest: String, path: String, algorithm: HashAlgorithm, style: ChecksumFormat.HashListStyle
    ) -> String
}
