import Foundation

/// Reads the line styles of `md5sum`, `md5` and OpenSSL, and writes the `md5sum` style.
/// CRC-32 lists use the SFV layout instead, `<name> <crc>`.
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

    /// Parses the contents of a checksum file.
    /// `fileName` is the checksum file's own name, which a bare hash refers to.
    public static func parse(_ data: Data, algorithm: HashAlgorithm, fileName: String)
        -> ParseResult
    {
        let parser = LineParser(algorithm: algorithm, fileName: fileName)
        var entries: [ChecksumList.Entry] = []
        var unreadableLines: [UnreadableLine] = []

        // "\r\n" is a single Character in Swift, so it has to be named as a separator of its own.
        let lines = decode(data).split(omittingEmptySubsequences: false) {
            $0 == "\n" || $0 == "\r\n"
        }
        for (index, line) in lines.enumerated() {
            let content = line.drop { $0 == " " || $0 == "\t" }
            if content.isEmpty || parser.isComment(content) {
                continue
            }
            guard let entry = parser.entry(from: content) else {
                unreadableLines.append(UnreadableLine(number: index + 1, text: String(line)))
                continue
            }
            entries.append(entry)
        }
        return ParseResult(
            list: ChecksumList(algorithm: algorithm, entries: entries),
            unreadableLines: unreadableLines)
    }

    /// Writes one line per entry, sorted by path. Save the result as UTF-8.
    public static func serialize(_ list: ChecksumList) -> String {
        let makeLine = list.algorithm == .crc32 ? sfvLine(for:) : line(for:)
        return list.entries
            .sorted { $0.path < $1.path }
            .map(makeLine)
            .joined()
    }

    /// SFV has no escaping
    private static func sfvLine(for entry: ChecksumList.Entry) -> String {
        "\(entry.path) \(entry.digest.uppercased())\n"
    }

    private static func line(for entry: ChecksumList.Entry) -> String {
        // Only line breaks are escaped: macOS md5sum -c rejects escaped lines, and both
        // md5sum variants read an unescaped backslash literally.
        if entry.path.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
            return "\\\(entry.digest)  \(escape(entry.path))\n"
        }
        return "\(entry.digest)  \(entry.path)\n"
    }

    /// GNU md5sum's escaping: `\\`, `\n` and `\r`.
    private static func escape(_ path: String) -> String {
        var escaped = ""
        for scalar in path.unicodeScalars {
            switch scalar {
            case "\\": escaped += #"\\"#
            case "\n": escaped += #"\n"#
            case "\r": escaped += #"\r"#
            default: escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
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

    /// Holds the line patterns per parse: Regex isn't Sendable, so they can't be static properties.
    private struct LineParser {
        let algorithm: HashAlgorithm
        let fileName: String

        // md5sum: "<hash>  <name>", or "<hash> *<name>" in binary mode. md5 -r: "<hash> <name>".
        let gnuLine = /(?<hash>[0-9A-Fa-f]+) [ *]?(?<name>.+)/
        // md5 and md5sum --tag: "MD5 (<name>) = <hash>". OpenSSL: "MD5(<name>)= <hash>".
        let bsdLine = /(?<tag>\w+) ?\((?<name>.+)\) ?= ?(?<hash>[0-9A-Fa-f]+)[ \t]*/
        // md5 -q: "<hash>" alone.
        let bareLine = /(?<hash>[0-9A-Fa-f]+)[ \t]*/
        // SFV: "<name> <crc>". Several spaces or tabs may separate them, so a name can't end in
        // whitespace, which Windows doesn't allow anyway.
        let sfvLine = /(?<name>.+?)[ \t]+(?<hash>[0-9A-Fa-f]+)[ \t]*/

        /// An SFV line starts with the name, which may start with "#", so only ";" marks a comment there.
        func isComment(_ line: Substring) -> Bool {
            if algorithm == .crc32 {
                return line.hasPrefix(";")
            }
            return line.hasPrefix("#") || line.hasPrefix(";")
        }

        func entry(from line: Substring) -> ChecksumList.Entry? {
            if algorithm == .crc32 {
                return sfvEntry(from: line)
            }
            if let match = line.wholeMatch(of: bareLine) {
                return makeEntry(hash: match.hash, path: barePath)
            }

            // md5sum starts the line with a backslash when it escaped characters in the name.
            let isEscaped = line.hasPrefix("\\")
            guard let fields = fields(of: isEscaped ? line.dropFirst() : line) else {
                return nil
            }
            let name = isEscaped ? unescape(fields.name) : String(fields.name)
            return makeEntry(hash: fields.hash, path: name.map(removingDotSlash))
        }

        /// SFV has neither bare hashes nor escaped names.
        private func sfvEntry(from line: Substring) -> ChecksumList.Entry? {
            guard let match = line.wholeMatch(of: sfvLine) else {
                return nil
            }
            return makeEntry(hash: match.hash, path: removingDotSlash(String(match.name)))
        }

        private func fields(of line: Substring) -> (hash: Substring, name: Substring)? {
            if let match = line.wholeMatch(of: bsdLine), match.tag.uppercased() == algorithm.bsdTag
            {
                return (match.hash, match.name)
            }
            if let match = line.wholeMatch(of: gnuLine) {
                return (match.hash, match.name)
            }
            return nil
        }

        private func makeEntry(hash: Substring, path: String?) -> ChecksumList.Entry? {
            guard hash.count == algorithm.digestLength * 2, let path, !path.isEmpty else {
                return nil
            }
            return ChecksumList.Entry(digest: String(hash), path: path)
        }

        /// A bare hash refers to the checksum file's name minus its extension: `a.txt.md5` checks `a.txt`.
        private var barePath: String? {
            guard let dot = fileName.lastIndex(of: "."),
                fileName[fileName.index(after: dot)...].lowercased() == algorithm.fileExtension
            else {
                return nil
            }
            return String(fileName[..<dot])
        }

        private func removingDotSlash(_ path: String) -> String {
            var path = Substring(path)
            while path.hasPrefix("./") {
                path = path.dropFirst(2)
            }
            return String(path)
        }

        /// Reverses `escape(_:)`. Returns nil for an unknown escape sequence.
        private func unescape(_ name: Substring) -> String? {
            var unescaped = ""
            var scalars = name.unicodeScalars.makeIterator()
            while let scalar = scalars.next() {
                guard scalar == "\\" else {
                    unescaped.unicodeScalars.append(scalar)
                    continue
                }
                switch scalars.next() {
                case "\\"?: unescaped += "\\"
                case "n"?: unescaped += "\n"
                case "r"?: unescaped += "\r"
                default: return nil
                }
            }
            return unescaped
        }
    }
}
