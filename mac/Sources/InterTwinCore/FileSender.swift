import Foundation

/// Windows asks for a piece of a file, by its place in the offered list.
public struct ReadRequest: Equatable, Sendable {
    static let maxLength: UInt32 = 60_000

    public let number: UInt32
    public let offer: UInt32
    public let item: Int
    public let offset: UInt64
    public let length: Int

    init(_ frame: Frame) throws {
        var reader = PayloadReader(try frame.expect(size: 24).payload)
        number = try reader.uint32()
        offer = try reader.uint32()
        item = Int(try reader.uint32())
        offset = try reader.uint64()
        let length = try reader.uint32()
        guard length <= ReadRequest.maxLength else { throw ProtocolError.malformed("a piece of \(length) bytes is too large") }
        self.length = Int(length)
    }
}

/// Offers dragged files to Windows and, after the drop, sends the contents Windows asks for.
/// Use it from the main queue only. Slow work on the disk happens elsewhere, so the pointer keeps moving.
public final class FileSender {
    private struct Offer {
        /// Nil while the folders are still being listed.
        var files: OfferedFiles?
        var isDropped = false
    }

    public var send: ((Frame) -> Void)?
    public var onProblem: ((String) -> Void)?

    private let disk = DispatchQueue(label: "InterTwin files", qos: .userInitiated)
    private let reader = PieceReader()
    private var offers: [UInt32: Offer] = [:]
    private var lastOffer: UInt32 = 0

    public init() {}

    /// - Returns: the number of the offer, for `drop` and `cancel`
    public func offer(_ urls: [URL]) -> UInt32 {
        lastOffer &+= 1
        let id = lastOffer
        offers[id] = Offer()
        disk.async {
            let result = Result { try OfferedFiles(urls) }
            DispatchQueue.main.async { [weak self] in self?.listed(result, for: id) }
        }
        return id
    }

    public func drop(_ id: UInt32) {
        guard let offer = offers[id] else { return }
        offers[id]?.isDropped = true
        if offer.files != nil { send?(Frame(.drop, Frame.bytes(id))) }
    }

    public func cancel(_ id: UInt32) {
        guard let offer = offers.removeValue(forKey: id), offer.files != nil else { return }
        send?(Frame(.offerCancel, Frame.bytes(id)))
    }

    /// Windows has everything it needs. From now on it can't read these files any more.
    public func finish(_ id: UInt32) {
        offers[id] = nil
        disk.async { [reader] in reader.close(offer: id) }
    }

    public func finishAll() { offers.keys.forEach(finish) }

    public func read(_ request: ReadRequest) {
        // Only dropped files may be read. Just dragging something across doesn't share its contents.
        guard let offer = offers[request.offer], offer.isDropped,
              let items = offer.files?.items, items.indices.contains(request.item), !items[request.item].isFolder else {
            send?(Frame(.readFailed, Frame.bytes(request.number)))
            return
        }
        let url = items[request.item].url
        disk.async { [reader] in
            let piece = try? reader.read(request, from: url)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let piece {
                    self.send?(Frame(.data, Frame.bytes(request.number) + piece))
                } else {
                    self.send?(Frame(.readFailed, Frame.bytes(request.number)))
                }
            }
        }
    }

    private func listed(_ result: Result<OfferedFiles, Error>, for id: UInt32) {
        guard let offer = offers[id] else { return } // cancelled in the meantime
        guard case .success(let files) = result, !files.items.isEmpty else {
            offers[id] = nil
            if case .failure = result {
                onProblem?("That's more than \(OfferedFiles.maxItems) files at once. Drag fewer, or put them in a ZIP first.")
            } else {
                onProblem?("InterTwin can't read these files.")
            }
            return
        }
        offers[id]?.files = files
        files.frames(offer: id).forEach { send?($0) }
        if offer.isDropped { send?(Frame(.drop, Frame.bytes(id))) } // you were faster than the list
    }
}

/// Keeps the latest file open, because Windows asks for its pieces one after the other.
private final class PieceReader: @unchecked Sendable { // only used on the disk queue
    private var open: (offer: UInt32, item: Int, handle: FileHandle)?

    func read(_ request: ReadRequest, from url: URL) throws -> Data {
        if open?.offer != request.offer || open?.item != request.item {
            open = nil // closes the file before
            open = (request.offer, request.item, try PieceReader.openFile(url))
        }
        guard let handle = open?.handle else { return Data() }
        try handle.seek(toOffset: request.offset)
        return try handle.read(upToCount: request.length) ?? Data()
    }

    /// The list was made a moment ago. If something else is in the file's place now, such as a link to
    /// another file, it isn't what the person dropped.
    private static func openFile(_ url: URL) throws -> FileHandle {
        let file = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnknown) }
        return handle
    }

    func close(offer: UInt32) {
        if open?.offer == offer { open = nil }
    }
}
