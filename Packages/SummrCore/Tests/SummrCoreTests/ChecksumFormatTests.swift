import Foundation
import Testing

@testable import SummrCore

private let empty = ChecksumList.Entry(
    digest: "d41d8cd98f00b204e9800998ecf8427e", path: "files/empty.txt")
private let hello = ChecksumList.Entry(
    digest: "8658cffc88d1b27072412553e706d4e5", path: "files/hello.txt")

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
        Sample(
            "md5sum",
            """
            d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
            8658cffc88d1b27072412553e706d4e5  files/hello.txt

            """),
        Sample(
            "md5sum -b",
            """
            d41d8cd98f00b204e9800998ecf8427e *files/empty.txt
            8658cffc88d1b27072412553e706d4e5 *files/hello.txt

            """),
        Sample(
            "md5 -r",
            """
            d41d8cd98f00b204e9800998ecf8427e files/empty.txt
            8658cffc88d1b27072412553e706d4e5 files/hello.txt

            """),
        Sample(
            "md5",
            """
            MD5 (files/empty.txt) = d41d8cd98f00b204e9800998ecf8427e
            MD5 (files/hello.txt) = 8658cffc88d1b27072412553e706d4e5

            """),
        Sample(
            "openssl md5",
            """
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
        #expect(
            result.list.entries == [ChecksumList.Entry(digest: hello.digest, path: "hello.txt")])
    }

    @Test(arguments: [
        Sample(
            "CRLF line endings",
            "d41d8cd98f00b204e9800998ecf8427e  files/empty.txt\r\n8658cffc88d1b27072412553e706d4e5  files/hello.txt\r\n"
        ),
        Sample(
            "byte-order mark",
            bytes: [0xEF, 0xBB, 0xBF]
                + Array(
                    """
                    d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
                    8658cffc88d1b27072412553e706d4e5  files/hello.txt
                    """.utf8)),
        Sample(
            "blank lines and comments",
            "# md5sum\n; Windows tool\n\nd41d8cd98f00b204e9800998ecf8427e  files/empty.txt\n  \t\n8658cffc88d1b27072412553e706d4e5  files/hello.txt\n\n"
        ),
        Sample(
            "upper-case hex",
            """
            D41D8CD98F00B204E9800998ECF8427E  files/empty.txt
            MD5 (files/hello.txt) = 8658CFFC88D1B27072412553E706D4E5
            """),
        Sample(
            "leading ./",
            """
            d41d8cd98f00b204e9800998ecf8427e  ./files/empty.txt
            MD5 (./files/hello.txt) = 8658cffc88d1b27072412553e706d4e5
            """),
        Sample(
            "leading whitespace",
            "  d41d8cd98f00b204e9800998ecf8427e  files/empty.txt\n\tMD5 (files/hello.txt) = 8658cffc88d1b27072412553e706d4e5\n"
        ),
    ])
    func toleratesVariation(_ sample: Sample) {
        let result = parse(sample)
        #expect(result.list.entries == [empty, hello])
        #expect(result.unreadableLines.isEmpty)
    }

    @Test func readsInvalidUTF8AsWindows1252() {
        // "café.txt" from a Windows tool: é is the single byte 0xE9, which is not valid UTF-8.
        let sample = Sample(
            "Windows-1252",
            bytes: Array("d41d8cd98f00b204e9800998ecf8427e  caf".utf8) + [0xE9]
                + Array(".txt\n".utf8))
        #expect(parse(sample).list.entries.map(\.path) == ["café.txt"])
    }

    @Test func readsEscapedNames() {
        // GNU md5sum's escaping, written by hand: the macOS tools don't escape.
        let result = parse(
            #"""
            \d41d8cd98f00b204e9800998ecf8427e  back\\slash.txt
            \d41d8cd98f00b204e9800998ecf8427e  new\nline.txt
            \d41d8cd98f00b204e9800998ecf8427e  carriage\rreturn.txt
            \MD5 (tagged\\name.txt) = d41d8cd98f00b204e9800998ecf8427e
            """#)
        #expect(
            result.list.entries.map(\.path) == [
                #"back\slash.txt"#, "new\nline.txt", "carriage\rreturn.txt", #"tagged\name.txt"#,
            ])
        #expect(result.unreadableLines.isEmpty)
    }

    @Test func readsUnescapedBackslashLiterally() {
        // Real output of macOS md5sum for a file named back\slash.txt.
        let result = parse(#"9dd4e461268c8034f5c8564e155c67a6  back\slash.txt"# + "\n")
        #expect(result.list.entries.map(\.path) == [#"back\slash.txt"#])
    }

    @Test func reportsUnreadableLines() {
        let result = parse(
            #"""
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
        #expect(
            result.unreadableLines.first?.text == "d41d8cd98f00b204e9800998ecf8427  too-short.txt")
    }
}

struct ChecksumFormatSerializeTests {
    @Test func writesLowerCaseLinesSortedByPath() {
        let list = ChecksumList(
            algorithm: .md5,
            entries: [
                ChecksumList.Entry(
                    digest: "8658CFFC88D1B27072412553E706D4E5", path: "files/hello.txt"),
                empty,
            ])
        #expect(
            ChecksumFormat.serialize(list, options: ChecksumFormat.WriteOptions()) == """
                d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
                8658cffc88d1b27072412553e706d4e5  files/hello.txt

                """)
    }

    // The same output as the tools in `readsToolOutput`.
    @Test(arguments: [
        (
            ChecksumFormat.HashListStyle.gnu,
            """
            d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
            8658cffc88d1b27072412553e706d4e5  files/hello.txt

            """
        ),
        (
            .gnuBinary,
            """
            d41d8cd98f00b204e9800998ecf8427e *files/empty.txt
            8658cffc88d1b27072412553e706d4e5 *files/hello.txt

            """
        ),
        (
            .bsd,
            """
            MD5 (files/empty.txt) = d41d8cd98f00b204e9800998ecf8427e
            MD5 (files/hello.txt) = 8658cffc88d1b27072412553e706d4e5

            """
        ),
    ])
    func writesToolOutput(_ style: ChecksumFormat.HashListStyle, _ expected: String) {
        let list = ChecksumList(algorithm: .md5, entries: [empty, hello])
        #expect(
            ChecksumFormat.serialize(
                list, options: ChecksumFormat.WriteOptions(hashListStyle: style)) == expected)
    }

    @Test func writesCommentAndUpperCase() {
        let list = ChecksumList(algorithm: .md5, entries: [empty, hello])
        let options = ChecksumFormat.WriteOptions(uppercase: true)
        #expect(
            ChecksumFormat.serialize(list, options: options, comment: "Summr") == """
                # Summr
                D41D8CD98F00B204E9800998ECF8427E  files/empty.txt
                8658CFFC88D1B27072412553E706D4E5  files/hello.txt

                """)
    }

    @Test func writesForWindowsKeepingAbsolutePaths() {
        let list = ChecksumList(
            algorithm: .md5,
            entries: [hello, ChecksumList.Entry(digest: empty.digest, path: "/absolute/path.txt")])
        let options = ChecksumFormat.WriteOptions(platform: .windows)
        #expect(
            ChecksumFormat.serialize(list, options: options, comment: "Summr")
                == "# Summr\r\n"
                + "d41d8cd98f00b204e9800998ecf8427e  /absolute/path.txt\r\n"
                + #"8658cffc88d1b27072412553e706d4e5  files\hello.txt"# + "\r\n")
    }

    @Test(arguments: [
        (
            ChecksumFormat.HashListStyle.gnu,
            #"""
            d41d8cd98f00b204e9800998ecf8427e  back\slash.txt
            \d41d8cd98f00b204e9800998ecf8427e  new\nline.txt

            """#
        ),
        (
            .gnuBinary,
            #"""
            d41d8cd98f00b204e9800998ecf8427e *back\slash.txt
            \d41d8cd98f00b204e9800998ecf8427e *new\nline.txt

            """#
        ),
        (
            .bsd,
            #"""
            MD5 (back\slash.txt) = d41d8cd98f00b204e9800998ecf8427e
            \MD5 (new\nline.txt) = d41d8cd98f00b204e9800998ecf8427e

            """#
        ),
    ])
    func escapesOnlyNamesWithLineBreaks(_ style: ChecksumFormat.HashListStyle, _ expected: String) {
        let list = ChecksumList(
            algorithm: .md5,
            entries: [
                ChecksumList.Entry(digest: empty.digest, path: #"back\slash.txt"#),
                ChecksumList.Entry(digest: empty.digest, path: "new\nline.txt"),
            ])
        #expect(
            ChecksumFormat.serialize(
                list, options: ChecksumFormat.WriteOptions(hashListStyle: style)) == expected)
    }

    @Test(arguments: ChecksumFormat.HashListStyle.allCases)
    func roundTrips(_ style: ChecksumFormat.HashListStyle) {
        let paths = [
            "a.txt", "folder/b c.txt", " leading space.txt", "trailing space.txt ", "*star.txt",
            "(parens) = x.txt", #"back\slash.txt"#, "new\nline.txt", "café.txt",
            "/absolute/path.txt",
        ]
        let list = ChecksumList(
            algorithm: .md5,
            entries: paths.sorted().map { ChecksumList.Entry(digest: hello.digest, path: $0) })
        let options = ChecksumFormat.WriteOptions(hashListStyle: style, uppercase: true)

        let result = parse(ChecksumFormat.serialize(list, options: options, comment: "Summr"))
        #expect(result.list == list)
        #expect(result.unreadableLines.isEmpty)
    }
}

private let shaDigests: [HashAlgorithm: (empty: String, hello: String)] = [
    .sha1: ("da39a3ee5e6b4b0d3255bfef95601890afd80709", "716fd6f95f33511ed5d68babb7ee3dd7579c85fe"),
    .sha256: (
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        "eaae0b36b043b62d5f16e454f54cf94c6caf45959064ef04cdccfc6165bcf33c"
    ),
    .sha512: (
        "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e",
        "5847ecc075b3453d7fefe56e65ec904d60d2468c665de0f3405cb054c68f995fa76a04f8f022ea90f162cde3e910f0820f41d2b51ee1e0ca872122fae2462da3"
    ),
]

private func shaEntries(_ algorithm: HashAlgorithm) -> [ChecksumList.Entry] {
    let digests = shaDigests[algorithm]!
    return [
        ChecksumList.Entry(digest: digests.empty, path: "files/empty.txt"),
        ChecksumList.Entry(digest: digests.hello, path: "files/hello.txt"),
    ]
}

struct ChecksumFormatSHATests {
    // Real output on macOS, run in Fixtures/ as `<command> files/empty.txt files/hello.txt`.
    // OpenSSL 3 is Homebrew's, LibreSSL is /usr/bin/openssl.
    @Test(arguments: [
        (
            HashAlgorithm.sha1,
            Sample(
                "sha1sum",
                """
                da39a3ee5e6b4b0d3255bfef95601890afd80709  files/empty.txt
                716fd6f95f33511ed5d68babb7ee3dd7579c85fe  files/hello.txt

                """)
        ),
        (
            .sha1,
            Sample(
                "openssl sha1",
                """
                SHA1(files/empty.txt)= da39a3ee5e6b4b0d3255bfef95601890afd80709
                SHA1(files/hello.txt)= 716fd6f95f33511ed5d68babb7ee3dd7579c85fe

                """)
        ),
        (
            .sha256,
            Sample(
                "shasum -a 256 -b",
                """
                e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 *files/empty.txt
                eaae0b36b043b62d5f16e454f54cf94c6caf45959064ef04cdccfc6165bcf33c *files/hello.txt

                """)
        ),
        (
            .sha256,
            Sample(
                "sha256",
                """
                SHA256 (files/empty.txt) = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
                SHA256 (files/hello.txt) = eaae0b36b043b62d5f16e454f54cf94c6caf45959064ef04cdccfc6165bcf33c

                """)
        ),
        (
            .sha256,
            Sample(
                "LibreSSL openssl sha256",
                """
                SHA256(files/empty.txt)= e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
                SHA256(files/hello.txt)= eaae0b36b043b62d5f16e454f54cf94c6caf45959064ef04cdccfc6165bcf33c

                """)
        ),
        (
            .sha256,
            Sample(
                "OpenSSL 3 openssl sha256",
                """
                SHA2-256(files/empty.txt)= e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
                SHA2-256(files/hello.txt)= eaae0b36b043b62d5f16e454f54cf94c6caf45959064ef04cdccfc6165bcf33c

                """)
        ),
        (
            .sha512,
            Sample(
                "sha512sum",
                """
                cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e  files/empty.txt
                5847ecc075b3453d7fefe56e65ec904d60d2468c665de0f3405cb054c68f995fa76a04f8f022ea90f162cde3e910f0820f41d2b51ee1e0ca872122fae2462da3  files/hello.txt

                """)
        ),
        (
            .sha512,
            Sample(
                "OpenSSL 3 openssl sha512",
                """
                SHA2-512(files/empty.txt)= cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e
                SHA2-512(files/hello.txt)= 5847ecc075b3453d7fefe56e65ec904d60d2468c665de0f3405cb054c68f995fa76a04f8f022ea90f162cde3e910f0820f41d2b51ee1e0ca872122fae2462da3

                """)
        ),
    ])
    func readsToolOutput(_ algorithm: HashAlgorithm, _ sample: Sample) {
        let result = ChecksumFormat.parse(
            Data(sample.bytes), algorithm: algorithm, fileName: "sums.\(algorithm.fileExtension)")
        #expect(result.list.entries == shaEntries(algorithm))
        #expect(result.unreadableLines.isEmpty)
    }

    @Test func reportsLinesOfOtherAlgorithms() {
        let sha256 = shaDigests[.sha256]!
        let text = """
            \(sha256.empty)  files/empty.txt
            d41d8cd98f00b204e9800998ecf8427e  md5.txt
            SHA512 (sha512-tag.txt) = \(sha256.hello)
            SHA2-512(openssl-sha512-tag.txt)= \(sha256.hello)
            \(sha256.hello)  files/hello.txt
            """
        let result = ChecksumFormat.parse(
            Data(text.utf8), algorithm: .sha256, fileName: "sums.sha256")
        #expect(result.list.entries == shaEntries(.sha256))
        #expect(result.unreadableLines.map(\.number) == [2, 3, 4])
    }

    @Test(arguments: [(HashAlgorithm.sha1, "SHA1"), (.sha256, "SHA256"), (.sha512, "SHA512")])
    func writesBSDTag(_ algorithm: HashAlgorithm, _ tag: String) {
        let list = ChecksumList(algorithm: algorithm, entries: shaEntries(algorithm))
        let options = ChecksumFormat.WriteOptions(hashListStyle: .bsd)
        let digests = shaDigests[algorithm]!
        #expect(
            ChecksumFormat.serialize(list, options: options) == """
                \(tag) (files/empty.txt) = \(digests.empty)
                \(tag) (files/hello.txt) = \(digests.hello)

                """)
    }
}

private let emptySFV = ChecksumList.Entry(digest: "00000000", path: "files/empty.txt")
private let helloSFV = ChecksumList.Entry(digest: "A04D239E", path: "files/hello.txt")

private func parseSFV(_ text: String) -> ChecksumFormat.ParseResult {
    parseSFV(Sample("", text))
}

private func parseSFV(_ sample: Sample) -> ChecksumFormat.ParseResult {
    ChecksumFormat.parse(Data(sample.bytes), algorithm: .crc32, fileName: "sums.sfv")
}

struct ChecksumFormatSFVTests {
    // Written by hand in the layout of cksfv and RHash, for files/empty.txt and files/hello.txt in Fixtures/.
    @Test(arguments: [
        Sample(
            "comment header",
            """
            ; Generated by cksfv v1.3.15 on 2026-11-17 at 14:02.31
            ;
            ;            0  19:40.00 2026-11-16 files/empty.txt
            ;           14  19:40.00 2026-11-16 files/hello.txt
            files/empty.txt 00000000
            files/hello.txt A04D239E

            """),
        Sample("lower-case hex", "files/empty.txt 00000000\nfiles/hello.txt a04d239e\n"),
        Sample(
            "several spaces and tabs", "files/empty.txt   00000000\nfiles/hello.txt\tA04D239E \n"),
        Sample("CRLF line endings", "files/empty.txt 00000000\r\nfiles/hello.txt A04D239E\r\n"),
        Sample("leading ./", "./files/empty.txt 00000000\n./files/hello.txt A04D239E\n"),
    ])
    func readsLines(_ sample: Sample) {
        let result = parseSFV(sample)
        #expect(result.list.entries == [emptySFV, helloSFV])
        #expect(result.unreadableLines.isEmpty)
    }

    @Test func readsNamesWithSpacesAndBackslashesAsWritten() {
        let result = parseSFV(
            #"""
            my folder/my fox.txt 414FA339
            a 1234 b.txt 414FA339
            folder\fox.txt 414FA339
            """#)
        #expect(
            result.list.entries.map(\.path) == [
                "my folder/my fox.txt", "a 1234 b.txt", #"folder\fox.txt"#,
            ])
    }

    @Test func reportsUnreadableLines() {
        let result = parseSFV(
            """
            ; Line numbers count comments too.
            files/empty.txt 00000000
            414FA339
            fox.txt 414FA33
            fox.txt
            d41d8cd98f00b204e9800998ecf8427e  files/empty.txt
            files/hello.txt A04D239E
            """)
        #expect(result.list.entries == [emptySFV, helloSFV])
        #expect(result.unreadableLines.map(\.number) == [3, 4, 5, 6])
    }

    @Test func writesUpperCaseLinesSortedByPath() {
        let list = ChecksumList(algorithm: .crc32, entries: [helloSFV, emptySFV])
        #expect(
            ChecksumFormat.serialize(list, options: ChecksumFormat.WriteOptions(uppercase: true))
                == """
                files/empty.txt 00000000
                files/hello.txt A04D239E

                """)
    }

    @Test func writesCommentAndLowerCase() {
        let list = ChecksumList(algorithm: .crc32, entries: [emptySFV, helloSFV])
        let options = ChecksumFormat.WriteOptions()
        #expect(
            ChecksumFormat.serialize(list, options: options, comment: "Generated by Summr") == """
                ; Generated by Summr
                files/empty.txt 00000000
                files/hello.txt a04d239e

                """)
    }

    @Test func roundTrips() {
        let paths = [
            "a.txt", "folder/b c.txt", "a 1234 b.txt", "*star.txt", "(parens) = x.txt",
            #"back\slash.txt"#,
            "#1 hash.txt", "café.txt", "/absolute/path.txt",
        ]
        let list = ChecksumList(
            algorithm: .crc32,
            entries: paths.sorted().map { ChecksumList.Entry(digest: "414fa339", path: $0) })
        let options = ChecksumFormat.WriteOptions(uppercase: true)

        let result = parseSFV(ChecksumFormat.serialize(list, options: options, comment: "Summr"))
        #expect(result.list == list)
        #expect(result.unreadableLines.isEmpty)
    }
}
