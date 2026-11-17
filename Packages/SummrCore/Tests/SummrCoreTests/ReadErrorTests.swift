import Foundation
import Testing
@testable import SummrCore

struct ReadErrorTests {
    @Test func takesCodeFromErrorFoundationWraps() throws {
        let folder = try TemporaryDirectory()
        let error = try #require(throws: (any Error).self) {
            try Data(contentsOf: folder.url.appending(path: "missing.md5"))
        }

        #expect(ReadError(error) == ReadError(.ENOENT))
        #expect(ReadError(.ENOENT).reason == "No such file or directory")
    }

    @Test func describesErrorWithoutCode() {
        let error = CocoaError(.fileReadCorruptFile)

        #expect(ReadError(error).code == nil)
        #expect(ReadError(error).reason == error.localizedDescription)
    }

    @Test(arguments: [(POSIXErrorCode.EPERM, true), (.EACCES, false), (.ENOENT, false)])
    func recognisesBlockByPrivacySettings(code: POSIXErrorCode, isBlocked: Bool) {
        #expect(ReadError(code).isBlockedByPrivacySettings == isBlocked)
    }
}
