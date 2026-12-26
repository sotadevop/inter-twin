import CryptoKit
import Foundation
import Security

/// The calculations behind the 6-digit pairing code. See protocol/README.md.
public enum Pairing {
    public static let secretSize = 32
    public static let macIDSize = 16

    public static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        // Never continue with predictable numbers.
        precondition(status == errSecSuccess, "macOS gave no random numbers")
        return Data(bytes)
    }

    public static func commitment(pcNonce: Data) -> Data {
        hash(Data("InterTwin commit v1".utf8) + pcNonce)
    }

    public static func code(certificateHash: Data, macNonce: Data, pcNonce: Data) -> String {
        let digest = hash(Data("InterTwin code v1".utf8) + certificateHash + macNonce + pcNonce)
        let number = digest.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return String(format: "%06u", number % 1_000_000)
    }

    public static func hash(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
}
