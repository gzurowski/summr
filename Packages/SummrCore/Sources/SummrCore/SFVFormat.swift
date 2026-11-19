/// SFV lines, `<name> <crc>`. SFV has no escaping.
struct SFVFormat: LineFormat {
    // Several spaces or tabs may separate name and CRC, so a name can't end in whitespace,
    // which Windows doesn't allow anyway.
    let entryLine = /(?<name>.+?)[ \t]+(?<hash>[0-9A-Fa-f]+)[ \t]*/

    /// SFV has neither algorithm tags nor bare hashes, so it needs neither argument.
    init(algorithm _: HashAlgorithm, fileName _: String) {}

    /// The line starts with the name, which may start with "#", so only ";" marks a comment.
    func isComment(_ line: Substring) -> Bool {
        line.hasPrefix(";")
    }

    func fields(of line: Substring) -> (digest: Substring, path: String)? {
        guard let match = line.wholeMatch(of: entryLine) else {
            return nil
        }
        return (match.hash, String(match.name))
    }

    static let commentPrefix = "; "

    /// SFV has a single line style.
    static func line(
        digest: String, path: String, algorithm _: HashAlgorithm, style _: ChecksumFormat.HashListStyle
    ) -> String {
        "\(path) \(digest)"
    }
}
