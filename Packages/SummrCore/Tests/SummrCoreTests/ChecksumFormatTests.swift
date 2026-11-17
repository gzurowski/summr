import Foundation
import Testing
@testable import SummrCore

private let empty = ChecksumList.Entry(digest: "d41d8cd98f00b204e9800998ecf8427e", path: "files/empty.txt")
private let hello = ChecksumList.Entry(digest: "8658cffc88d1b27072412553e706d4e5", path: "files/hello.txt")

/// Checksum file contents, named so test results show what each argument covers.
struct Sample: CustomTestStringConvertible {
    let testDescription: String
    let bytes: [UInt8]

    init(_ name: String, _ text: String) {
        self.init(name, bytes: Array(text.utf8))
    }

    init(_ name: String, bytes: [UInt8]) {
        testDescription = name
        self.bytes = bytes
    }
}

private func parse(_ text: String, fileName: String = "sums.md5") -> ChecksumFormat.ParseResult {
    parse(Sample("", text), fileName: fileName)
}

private func parse(_ sample: Sample, fileName: String = "sums.md5") -> ChecksumFormat.ParseResult {
    ChecksumFormat.parse(Data(sample.bytes), algorithm: .md5, fileName: fileName)
}

struct ChecksumFormatParseTests {
    // Real output on macOS, run in Fixtures/ as `<command> files/empty.txt files/hello.txt`.
    @Test(arguments: [
        Sample("md5sum", """
            d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
            8658cffc88d1b27072412553e706d4e5  files/hello.txt

            """),
        Sample("md5sum -b", """
            d41d8cd98f00b204e9800998ecf8427e *files/empty.txt
            8658cffc88d1b27072412553e706d4e5 *files/hello.txt

            """),
        Sample("md5 -r", """
            d41d8cd98f00b204e9800998ecf8427e files/empty.txt
            8658cffc88d1b27072412553e706d4e5 files/hello.txt

            """),
        Sample("md5", """
            MD5 (files/empty.txt) = d41d8cd98f00b204e9800998ecf8427e
            MD5 (files/hello.txt) = 8658cffc88d1b27072412553e706d4e5

            """),
        Sample("openssl md5", """
            MD5(files/empty.txt)= d41d8cd98f00b204e9800998ecf8427e
            MD5(files/hello.txt)= 8658cffc88d1b27072412553e706d4e5

            """),
    ])
    func readsToolOutput(_ sample: Sample) {
        let result = parse(sample)
        #expect(result.list.entries == [empty, hello])
        #expect(result.unreadableLines.isEmpty)
    }

    @Test func readsBareHashForTheFileItIsNamedAfter() {
        // Real output of `md5 -q files/hello.txt`, saved as hello.txt.md5.
        let result = parse("8658cffc88d1b27072412553e706d4e5\n", fileName: "hello.txt.md5")
        #expect(result.list.entries == [ChecksumList.Entry(digest: hello.digest, path: "hello.txt")])
    }

    @Test(arguments: [
        Sample("CRLF line endings", "d41d8cd98f00b204e9800998ecf8427e  files/empty.txt\r\n8658cffc88d1b27072412553e706d4e5  files/hello.txt\r\n"),
        Sample("byte-order mark", bytes: [0xEF, 0xBB, 0xBF] + Array("""
            d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
            8658cffc88d1b27072412553e706d4e5  files/hello.txt
            """.utf8)),
        Sample("blank lines and comments", "# md5sum\n; Windows tool\n\nd41d8cd98f00b204e9800998ecf8427e  files/empty.txt\n  \t\n8658cffc88d1b27072412553e706d4e5  files/hello.txt\n\n"),
        Sample("upper-case hex", """
            D41D8CD98F00B204E9800998ECF8427E  files/empty.txt
            MD5 (files/hello.txt) = 8658CFFC88D1B27072412553E706D4E5
            """),
        Sample("leading ./", """
            d41d8cd98f00b204e9800998ecf8427e  ./files/empty.txt
            MD5 (./files/hello.txt) = 8658cffc88d1b27072412553e706d4e5
            """),
        Sample("leading whitespace", "  d41d8cd98f00b204e9800998ecf8427e  files/empty.txt\n\tMD5 (files/hello.txt) = 8658cffc88d1b27072412553e706d4e5\n"),
    ])
    func toleratesVariation(_ sample: Sample) {
        let result = parse(sample)
        #expect(result.list.entries == [empty, hello])
        #expect(result.unreadableLines.isEmpty)
    }

    @Test func readsInvalidUTF8AsWindows1252() {
        // "café.txt" from a Windows tool: é is the single byte 0xE9, which is not valid UTF-8.
        let sample = Sample("Windows-1252", bytes: Array("d41d8cd98f00b204e9800998ecf8427e  caf".utf8) + [0xE9] + Array(".txt\n".utf8))
        #expect(parse(sample).list.entries.map(\.path) == ["café.txt"])
    }

    @Test func readsEscapedNames() {
        // GNU md5sum's escaping, written by hand: the macOS tools don't escape.
        let result = parse(#"""
            \d41d8cd98f00b204e9800998ecf8427e  back\\slash.txt
            \d41d8cd98f00b204e9800998ecf8427e  new\nline.txt
            \d41d8cd98f00b204e9800998ecf8427e  carriage\rreturn.txt
            \MD5 (tagged\\name.txt) = d41d8cd98f00b204e9800998ecf8427e
            """#)
        #expect(result.list.entries.map(\.path) == [#"back\slash.txt"#, "new\nline.txt", "carriage\rreturn.txt", #"tagged\name.txt"#])
        #expect(result.unreadableLines.isEmpty)
    }

    @Test func readsUnescapedBackslashLiterally() {
        // Real output of macOS md5sum for a file named back\slash.txt.
        let result = parse(#"9dd4e461268c8034f5c8564e155c67a6  back\slash.txt"# + "\n")
        #expect(result.list.entries.map(\.path) == [#"back\slash.txt"#])
    }

    @Test func reportsUnreadableLines() {
        let result = parse(#"""
            # Line numbers count comments and blank lines too.
            d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
            d41d8cd98f00b204e9800998ecf8427  too-short.txt
            not a checksum
            SHA256 (files/hello.txt) = 8658cffc88d1b27072412553e706d4e5
            \d41d8cd98f00b204e9800998ecf8427e  unknown\escape.txt
            8658cffc88d1b27072412553e706d4e5  files/hello.txt
            """#)
        #expect(result.list.entries == [empty, hello])
        #expect(result.unreadableLines.map(\.number) == [3, 4, 5, 6])
        #expect(result.unreadableLines.first?.text == "d41d8cd98f00b204e9800998ecf8427  too-short.txt")
    }
}

struct ChecksumFormatSerializeTests {
    @Test func writesLowerCaseLinesSortedByPath() {
        let list = ChecksumList(algorithm: .md5, entries: [
            ChecksumList.Entry(digest: "8658CFFC88D1B27072412553E706D4E5", path: "files/hello.txt"),
            empty,
        ])
        #expect(ChecksumFormat.serialize(list) == """
            d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
            8658cffc88d1b27072412553e706d4e5  files/hello.txt

            """)
    }

    @Test func escapesOnlyNamesWithLineBreaks() {
        let list = ChecksumList(algorithm: .md5, entries: [
            ChecksumList.Entry(digest: empty.digest, path: #"back\slash.txt"#),
            ChecksumList.Entry(digest: empty.digest, path: "new\nline.txt"),
        ])
        #expect(ChecksumFormat.serialize(list) == #"""
            d41d8cd98f00b204e9800998ecf8427e  back\slash.txt
            \d41d8cd98f00b204e9800998ecf8427e  new\nline.txt

            """#)
    }

    @Test func roundTrips() {
        let paths = [
            "a.txt", "folder/b c.txt", " leading space.txt", "trailing space.txt ", "*star.txt",
            "(parens) = x.txt", #"back\slash.txt"#, "new\nline.txt", "café.txt", "/absolute/path.txt",
        ]
        let list = ChecksumList(algorithm: .md5, entries: paths.sorted().map { ChecksumList.Entry(digest: hello.digest, path: $0) })

        let result = parse(ChecksumFormat.serialize(list))
        #expect(result.list == list)
        #expect(result.unreadableLines.isEmpty)
    }
}
