import Foundation
import InterTwinCore

struct Settings: Codable {
    var macID = Pairing.randomBytes(Pairing.macIDSize)
    var host = ""
    var pairedPC: PairedPC?
}

/// Keeps the settings in ~/Library/Application Support/InterTwin, readable only by your account.
///
/// The keychain would be the better place for the token, but it ties access to a stable code
/// signature, which a version started with `swift run` doesn't have. See the README.
struct Storage {
    private let folder = URL.applicationSupportDirectory.appending(path: "InterTwin", directoryHint: .isDirectory)
    private var file: URL { folder.appending(path: "settings.json") }

    func load() throws -> Settings {
        guard FileManager.default.fileExists(atPath: file.path) else {
            let settings = Settings()
            try save(settings)
            return settings
        }
        return try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))
    }

    func save(_ settings: Settings) throws {
        // The folder is private from the start, so the file is never readable by others.
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(settings).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
