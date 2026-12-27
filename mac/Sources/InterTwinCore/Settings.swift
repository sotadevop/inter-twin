import Foundation

/// What the Mac app remembers between starts. The pairing itself is a secret, so it's in the keychain.
public struct Settings: Codable, Equatable {
    public var macID: Data
    public var host: String
    /// Known without asking the keychain, which may need the person's password.
    public var isPaired: Bool
    /// Versions before 0.6 kept the pairing here. It moves to the keychain at the next connection.
    public private(set) var oldPairing: PairedPC?
    /// Off until the person turns it on, because copied things can be private.
    public var sharesClipboard: Bool
    /// Cross only after a short push at the edge, so the menu bar is easier to use.
    public var protectsMenuBar: Bool
    /// Where each Windows screen stands on the desk, by screen id.
    public var places: [String: CGPoint]

    public init() {
        macID = Pairing.randomBytes(Pairing.macIDSize)
        host = ""
        isPaired = false
        sharesClipboard = false
        protectsMenuBar = false
        places = [:]
    }

    // Files from older versions don't have the newer settings, so those get their default.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        macID = try values.decode(Data.self, forKey: .macID)
        host = try values.decode(String.self, forKey: .host)
        oldPairing = try values.decodeIfPresent(PairedPC.self, forKey: .oldPairing)
        isPaired = try values.decodeIfPresent(Bool.self, forKey: .isPaired) ?? (oldPairing != nil)
        sharesClipboard = try values.decodeIfPresent(Bool.self, forKey: .sharesClipboard) ?? false
        protectsMenuBar = try values.decodeIfPresent(Bool.self, forKey: .protectsMenuBar) ?? false
        places = try values.decodeIfPresent([String: CGPoint].self, forKey: .places) ?? [:]
    }

    public mutating func forgetOldPairing() { oldPairing = nil }

    private enum CodingKeys: String, CodingKey {
        case macID, host, isPaired, oldPairing = "pairedPC", sharesClipboard, protectsMenuBar, places
    }
}
