import Foundation

/// Why a file couldn't be read.
public struct ReadError: Hashable, Sendable {
    /// Nil for errors that don't come from the file system.
    public var code: POSIXErrorCode?
    /// A short description such as "Permission denied", for showing next to a file.
    public var reason: String

    public init(_ code: POSIXErrorCode) {
        self.init(code: code, reason: String(cString: strerror(code.rawValue)))
    }

    /// Takes the POSIX error from `error`, or from the error it wraps, as Foundation's file APIs do.
    init(_ error: any Error) {
        guard let code = Self.posixCode(of: error) else {
            self.init(code: nil, reason: error.localizedDescription)
            return
        }
        self.init(code)
    }

    private init(code: POSIXErrorCode?, reason: String) {
        self.code = code
        self.reason = reason
    }

    /// macOS privacy settings keep Summr out of the file's location, such as Downloads.
    /// Ordinary file permissions fail with `EACCES` instead.
    public var isBlockedByPrivacySettings: Bool {
        code == .EPERM
    }

    private static func posixCode(of error: any Error) -> POSIXErrorCode? {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain {
            return POSIXErrorCode(rawValue: Int32(error.code))
        }
        guard let underlying = error.userInfo[NSUnderlyingErrorKey] as? any Error else {
            return nil
        }
        return posixCode(of: underlying)
    }
}
