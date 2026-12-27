import Foundation
import Security

/// Keeps the pairing with the PC in the login keychain, where other apps can't read it without asking.
///
/// InterTwin's certificate isn't from Apple. So macOS treats each new version as a stranger to the
/// entry, and asks for the person's password at the first connection after an update.
public struct PairingStore {
    public enum Problem: LocalizedError {
        case refused, failed(OSStatus)

        public var errorDescription: String? {
            switch self {
            case .refused:
                return "macOS didn't give InterTwin the saved pairing. Connect again and enter your Mac password, or press \"Forget PC\" and pair again."
            case .failed(let status):
                let reason = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
                return "The keychain didn't work: \(reason)"
            }
        }
    }

    private let entry: [CFString: Any]

    public init(service: String = "InterTwin") {
        entry = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "Paired PC"]
    }

    /// May wait for the person to enter their password.
    public func load() throws -> PairedPC? {
        var found: CFTypeRef?
        switch SecItemCopyMatching(entry.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) {
        case errSecSuccess:
            guard let data = found as? Data, !data.isEmpty else { return nil }
            let pairing = try JSONDecoder().decode(PairedPC.self, from: data)
            // Writing makes the entry belong to this version, so macOS asks only once after an update.
            try save(pairing)
            return pairing
        case errSecItemNotFound: return nil
        case errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed: throw Problem.refused
        case let status: throw Problem.failed(status)
        }
    }

    public func save(_ pairing: PairedPC) throws { try write(JSONEncoder().encode(pairing)) }

    public func forget() throws {
        // A new version may overwrite the entry of an older one, but not delete it.
        try write(Data())
        SecItemDelete(entry as CFDictionary)
    }

    private func write(_ data: Data) throws {
        var status = SecItemUpdate(entry as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(entry.merging([kSecValueData: data]) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Problem.failed(status) }
    }
}
