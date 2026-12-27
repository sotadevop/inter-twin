import Darwin
import Foundation

/// Reads the mark that macOS puts on downloads, called "quarantine".
enum Quarantine {
    private static let name = "com.apple.quarantine"
    private static let downloaded = 0x1

    static func isDownload(_ url: URL) -> Bool {
        var value = [UInt8](repeating: 0, count: 1024)
        let length = getxattr(url.path, name, &value, value.count, 0, XATTR_NOFOLLOW)
        if length < 0 { return errno != ENOATTR && errno != ENOTSUP } // when in doubt, warn
        return isDownload(mark: String(decoding: value.prefix(length), as: UTF8.self))
    }

    /// The text starts with flags, such as "0083;". Apps in a sandbox mark everything they save, but only
    /// downloads have the lowest bit.
    static func isDownload(mark: String) -> Bool {
        Int(mark.prefix { $0 != ";" }, radix: 16).map { $0 & downloaded != 0 } ?? true
    }
}
