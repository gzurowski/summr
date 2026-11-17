/// Reads the line styles of `md5sum`, `md5` and OpenSSL, and writes the `md5sum` style.
struct HashListFormat: LineFormat {
    let algorithm: HashAlgorithm
    let fileName: String

    // md5sum: "<hash>  <name>", or "<hash> *<name>" in binary mode. md5 -r: "<hash> <name>".
    let gnuLine = /(?<hash>[0-9A-Fa-f]+) [ *]?(?<name>.+)/
    // md5 and md5sum --tag: "MD5 (<name>) = <hash>". OpenSSL: "MD5(<name>)= <hash>".
    let bsdLine = /(?<tag>\w+) ?\((?<name>.+)\) ?= ?(?<hash>[0-9A-Fa-f]+)[ \t]*/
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

    static func line(for entry: ChecksumList.Entry) -> String {
        // Only line breaks are escaped: macOS md5sum -c rejects escaped lines, and both
        // md5sum variants read an unescaped backslash literally.
        if entry.path.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
            return "\\\(entry.digest)  \(escape(entry.path))\n"
        }
        return "\(entry.digest)  \(entry.path)\n"
    }

    private func hashAndName(of line: Substring) -> (hash: Substring, name: Substring)? {
        if let match = line.wholeMatch(of: bsdLine), match.tag.uppercased() == algorithm.bsdTag {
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
