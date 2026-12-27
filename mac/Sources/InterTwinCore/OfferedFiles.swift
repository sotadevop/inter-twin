import Foundation

/// The files and folders of one drag, with everything inside the folders.
public struct OfferedFiles: Sendable {
    public struct Item: Equatable, Sendable {
        public let url: URL
        /// How the item is called on Windows, for example "Holiday/beach.jpg".
        public let path: String
        public let isFolder: Bool
        public let size: UInt64
        /// Windows then warns before opening it, as macOS does.
        public let isFromInternet: Bool
    }

    public enum Problem: Error { case tooMany }

    /// The same limit as on the PC. Listing more would also take too long while you hold the files.
    public static let maxItems = 10_000
    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]

    public private(set) var items: [Item] = []
    private let limit: Int

    public init(_ urls: [URL], limit: Int = OfferedFiles.maxItems) throws {
        self.limit = limit
        for url in urls { try add(url, in: "") }
    }

    private mutating func add(_ url: URL, in folder: String) throws {
        // Links are left out: they could point to anything, also outside the dragged folder.
        guard url.lastPathComponent != ".DS_Store",
              let values = try? url.resourceValues(forKeys: OfferedFiles.keys) else { return }
        // macOS may store "ä" as "a" plus dots. Windows expects one letter.
        let path = folder + url.lastPathComponent.precomposedStringWithCanonicalMapping
        let isFolder = values.isDirectory == true
        guard isFolder || values.isRegularFile == true else { return }
        guard items.count < limit else { throw Problem.tooMany }
        items.append(Item(url: url, path: path, isFolder: isFolder, size: isFolder ? 0 : UInt64(values.fileSize ?? 0),
                          isFromInternet: !isFolder && Quarantine.isDownload(url)))
        guard isFolder else { return }
        let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(OfferedFiles.keys))) ?? []
        for child in inside.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) { try add(child, in: path + "/") }
    }

    func frames(offer: UInt32) -> [Frame] {
        items.map { item in
            Frame(.offerItem, Frame.bytes(offer) + Data([(item.isFolder ? 1 : 0) | (item.isFromInternet ? 2 : 0)])
                + Frame.bytes(UInt32(item.size >> 32)) + Frame.bytes(UInt32(item.size & 0xffff_ffff)) + Data(item.path.utf8))
        } + [Frame(.offerEnd, Frame.bytes(offer) + Frame.bytes(UInt32(items.count)))]
    }
}
