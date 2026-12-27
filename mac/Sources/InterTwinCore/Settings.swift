import Foundation

/// What the Mac app remembers between starts.
public struct Settings: Codable, Equatable {
    public var macID: Data
    public var host: String
    public var pairedPC: PairedPC?
    /// Cross only after a short push at the edge, so the menu bar is easier to use.
    public var protectsMenuBar: Bool
    /// Where each Windows screen stands on the desk, by screen id.
    public var places: [String: CGPoint]

    public init() {
        macID = Pairing.randomBytes(Pairing.macIDSize)
        host = ""
        protectsMenuBar = false
        places = [:]
    }

    // Files from older versions don't have the newer settings, so those get their default.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        macID = try values.decode(Data.self, forKey: .macID)
        host = try values.decode(String.self, forKey: .host)
        pairedPC = try values.decodeIfPresent(PairedPC.self, forKey: .pairedPC)
        protectsMenuBar = try values.decodeIfPresent(Bool.self, forKey: .protectsMenuBar) ?? false
        places = try values.decodeIfPresent([String: CGPoint].self, forKey: .places) ?? [:]
    }
}
