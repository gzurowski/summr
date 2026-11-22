import Foundation
import Testing
@testable import SummrCore

struct HashAlgorithmTests {
    @Test(arguments: [
        ("photos.sha256", HashAlgorithm.sha256),
        ("OLD.MD5", .md5),
        ("photos.sfv", .crc32),
        // Debian and Ubuntu
        ("SHA256SUMS", .sha256),
        ("SHA512SUMS", .sha512),
        ("SHA1SUMS", .sha1),
        ("MD5SUMS", .md5),
        // Arch
        ("sha256sums.txt", .sha256),
        ("SHA256SUMS.txt", .sha256),
        // HashiCorp
        ("terraform_1.9.0_SHA256SUMS", .sha256),
    ])
    func recognisesChecksumFile(name: String, algorithm: HashAlgorithm) {
        #expect(HashAlgorithm(checksumFile: URL(filePath: "/downloads/\(name)")) == algorithm)
    }

    @Test(arguments: ["SHA256SUMS.gpg", "sha256sums.txt.sig", "sums.txt", "notes.txt", "checksums", "photo.jpg"])
    func rejectsOtherFile(name: String) {
        #expect(HashAlgorithm(checksumFile: URL(filePath: "/downloads/\(name)")) == nil)
    }
}
