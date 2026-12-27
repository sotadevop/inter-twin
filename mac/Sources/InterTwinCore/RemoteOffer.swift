import CoreServices
import Foundation

/// Files and folders that the person drags over from Windows.
public struct RemoteOffer: Sendable {
    public struct Item: Equatable, Sendable {
        /// The item's place in the list of the PC. The PC is only ever asked by number, never by path.
        let number: Int
        /// The folders it's in and its own name. Every part is checked.
        let path: [String]
        public let isFolder: Bool
        let size: UInt64

        public var name: String { path[path.count - 1] }
    }

    public enum Problem: LocalizedError {
        case alreadyThere(String)

        public var errorDescription: String? {
            switch self {
            case .alreadyThere(let name): return "There's already an item named \"\(name)\" here."
            }
        }
    }

    public let id: UInt32
    let items: [Item]
    /// Items whose names could be dangerous or don't fit on a Mac.
    public let skipped: Int
    let files: IncomingFiles

    init(id: UInt32, items: [Item], skipped: Int, files: IncomingFiles) {
        (self.id, self.items, self.skipped, self.files) = (id, items, skipped, files)
    }

    /// What the person took hold of, without the insides of folders.
    public var top: [Item] { items.filter { $0.path.count == 1 } }

    /// The PC won't be asked for these files any more.
    public func finish() { files.finish(offer: id) }

    /// Copies one of the top items, with everything inside it. Takes a while, so never call it on the main thread.
    /// It never replaces anything, and leaves nothing behind if it fails.
    public func write(_ top: Item, to destination: URL) throws {
        var hasStarted = false
        do {
            for item in items where item.path[0] == top.path[0] {
                let place = item.path.dropFirst().reduce(destination) { $0.appendingPathComponent($1) }
                let file = item.isFolder ? nil : try NewFile(at: place)
                if item.isFolder { try NewFile.makeFolder(at: place) }
                hasStarted = true
                try RemoteOffer.markAsReceived(place)
                if let file { try copy(item, to: file) }
            }
        } catch {
            if hasStarted { try? FileManager.default.removeItem(at: destination) }
            throw error
        }
    }

    /// Asks for a few pieces in advance, because waiting for every single one would make large files slow.
    private func copy(_ item: Item, to file: NewFile) throws {
        let pieceSize = UInt64(ReadRequest.maxLength), inAdvance = 8
        var next: UInt64 = 0
        var asked: [IncomingFiles.Piece] = []
        while next < item.size || !asked.isEmpty {
            while asked.count < inAdvance, next < item.size {
                let length = min(pieceSize, item.size - next)
                asked.append(files.ask(offer: id, item: item.number, offset: next, length: Int(length)))
                next += length
            }
            try file.handle.write(contentsOf: asked.removeFirst().wait())
        }
        try file.handle.close()
    }

    /// Browsers and mail apps set the same mark. It makes macOS check programs before their first start.
    private static func markAsReceived(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineAgentNameKey as String: "InterTwin",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherAttachment as String,
        ]
        try url.setResourceValues(values)
    }
}

/// Creates files and folders only where nothing is yet, and never follows links.
private struct NewFile {
    let handle: FileHandle

    init(at url: URL) throws {
        let number = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644) // never a program that can start
        guard number >= 0 else { throw NewFile.problem(at: url) }
        handle = FileHandle(fileDescriptor: number, closeOnDealloc: true)
    }

    static func makeFolder(at url: URL) throws {
        guard mkdir(url.path, 0o755) == 0 else { throw problem(at: url) }
    }

    private static func problem(at url: URL) -> Error {
        errno == EEXIST ? RemoteOffer.Problem.alreadyThere(url.lastPathComponent) : POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

/// Puts the list of an offer together, one message at a time.
struct OfferCollector {
    private static let folderFlag: UInt8 = 1

    private var offer: UInt32?
    private var received = 0
    private var items: [RemoteOffer.Item] = []
    private var folders: Set<[String]> = []

    /// Item: offer (4), flags (1), size (8), path (UTF-8, "/" between folders).
    mutating func add(_ frame: Frame) throws {
        var reader = PayloadReader(frame.payload)
        let id = try reader.uint32()
        if id != offer { self = OfferCollector(offer: id) }
        guard received < OfferedFiles.maxItems else { throw ProtocolError.malformed("too many files at once") }
        let isFolder = try reader.uint8() & OfferCollector.folderFlag != 0
        let size = try reader.uint64()
        guard size <= UInt64(Int64.max) else { throw ProtocolError.malformed("a file has an impossible size") }
        defer { received += 1 }

        guard let path = OfferCollector.safePath(frame.payload.dropFirst(13)),
              // Anything inside must be in a folder that came before, so it can't end up anywhere else.
              path.count == 1 || folders.contains(Array(path.dropLast())) else { return }
        if isFolder { folders.insert(path) }
        items.append(RemoteOffer.Item(number: received, path: path, isFolder: isFolder, size: isFolder ? 0 : size))
    }

    /// End of the list: offer (4), number of items (4).
    mutating func complete(_ frame: Frame, files: IncomingFiles) throws -> RemoteOffer {
        var reader = PayloadReader(try frame.expect(size: 8).payload)
        let id = try reader.uint32()
        guard id == offer, try reader.uint32() == UInt32(received) else { throw ProtocolError.malformed("the list of files is incomplete") }
        defer { self = OfferCollector() }
        return RemoteOffer(id: id, items: items, skipped: received - items.count, files: files)
    }

    init(offer: UInt32? = nil) { self.offer = offer }

    /// Names from the PC aren't trusted. ".." for example could lead out of the chosen folder.
    static func safePath(_ bytes: Data) -> [String]? {
        guard let text = String(bytes: bytes, encoding: .utf8) else { return nil }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let areSafe = parts.allSatisfy { part in
            part != "" && part != "." && part != ".." && part.utf8.count <= 255
                && !part.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }
        return areSafe ? parts : nil
    }
}
