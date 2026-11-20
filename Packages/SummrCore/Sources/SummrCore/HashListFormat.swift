/// Reads the line styles of `md5sum`, `md5`, OpenSSL and their SHA counterparts such as `sha256sum`
/// and `shasum`, and writes those of `md5sum` and `md5`.
struct HashListFormat: LineFormat {
    let algorithm: HashAlgorithm
    let fileName: String

    // md5sum: "<hash>  <name>", or "<hash> *<name>" in binary mode. md5 -r: "<hash> <name>".
    let gnuLine = /(?<hash>[0-9A-Fa-f]+) [ *]?(?<name>.+)/
    // md5 and md5sum --tag: "MD5 (<name>) = <hash>". OpenSSL: "MD5(<name>)= <hash>", and
    // OpenSSL 3 "SHA2-256(<name>)= <hash>".
    let bsdLine = /(?<tag>[\w-]+) ?\((?<name>.+)\) ?= ?(?<hash>[0-9A-Fa-f]+)[ \t]*/
    // md5 -q: "<hash>" alone.
    let bareLine = /(?<hash>[0-9A-Fa-f]+)[ \t]*/

    func isComment(_ line: Substring) -> Bool {
        line.hasPrefix("#") || line.hasPrefix(";")
    }

    func fields(of line: Substring) -> (digest: Substring, path: String)? {
        if let match = line.wholeMatch(of: bareLine) {
            guard let barePath else {
                return nil
            }
            return (match.hash, barePath)
        }

        // md5sum starts the line with a backslash when it escaped characters in the name.
        let isEscaped = line.hasPrefix("\\")
        guard let fields = hashAndName(of: isEscaped ? line.dropFirst() : line),
            let path = isEscaped ? unescape(fields.name) : String(fields.name)
        else {
            return nil
        }
        return (fields.hash, path)
    }

    static let commentPrefix = "# "

    static func line(
        digest: String, path: String, algorithm: HashAlgorithm, style: ChecksumFormat.HashListStyle
    ) -> String {
        // Only line breaks are escaped: macOS md5sum -c rejects escaped lines, and both
        // md5sum variants read an unescaped backslash literally.
        let isEscaped = path.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
        let name = isEscaped ? escape(path) : path
        let line =
            switch style {
            case .gnu: "\(digest)  \(name)"
            case .gnuBinary: "\(digest) *\(name)"
            case .bsd: "\(algorithm.bsdTag) (\(name)) = \(digest)"
            }
        return isEscaped ? "\\" + line : line
    }

    private func hashAndName(of line: Substring) -> (hash: Substring, name: Substring)? {
        // OpenSSL 3 tags SHA-2 lines "SHA2-256" where the other tools write "SHA256".
        if let match = line.wholeMatch(of: bsdLine),
            match.tag.uppercased().replacing("SHA2-", with: "SHA") == algorithm.bsdTag
        {
            return (match.hash, match.name)
        }
        if let match = line.wholeMatch(of: gnuLine) {
            return (match.hash, match.name)
        }
        return nil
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
