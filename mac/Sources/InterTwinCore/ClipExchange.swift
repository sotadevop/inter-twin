import Foundation

/// Something that was copied. Text is UTF-8 with \n as the line break.
public struct Clip: Equatable, Sendable {
    public enum Kind: UInt8, Sendable { case text = 0, png }

    public let kind: Kind
    public let contents: Data

    public init(_ kind: Kind, _ contents: Data) { (self.kind, self.contents) = (kind, contents) }

    static func limit(_ kind: Kind) -> Int { kind == .text ? 4 << 20 : 32 << 20 }
}

/// Moves copied things between the computers. The receiving side asks for one piece at a time, so a
/// large picture never holds up the pointer.
struct ClipExchange {
    private static let pieceSize = 60000

    private var lastID: UInt32 = 0
    private var offered: Data?
    private var expected: (id: UInt32, kind: Clip.Kind, size: Int)?
    private var arrived = Data()

    /// While this is off, nothing is given out or accepted.
    var isSharing = false {
        didSet {
            guard !isSharing else { return }
            offered = nil
            expected = nil
        }
    }

    /// Replaces what was offered before. Too large things stay here.
    mutating func offer(_ clip: Clip) -> Frame? {
        guard isSharing, !clip.contents.isEmpty, clip.contents.count <= Clip.limit(clip.kind) else { return nil }
        offered = Data(clip.contents) // a fresh copy, so its indices start at 0
        lastID += 1
        return Frame(.clipOffer, Frame.bytes(lastID) + Data([clip.kind.rawValue]) + Frame.bytes(UInt32(clip.contents.count)))
    }

    /// - Returns: what to answer, and the clip once it's complete
    mutating func handle(_ frame: Frame) throws -> (answer: Frame?, clip: Clip?) {
        var reader = PayloadReader(frame.payload)
        switch frame.type {
        case .clipOffer:
            _ = try frame.expect(size: 9)
            let id = try reader.uint32()
            guard let kind = Clip.Kind(rawValue: try reader.uint8()) else { throw ProtocolError.malformed("unknown kind of clip") }
            let size = Int(try reader.uint32())
            guard size > 0, size <= Clip.limit(kind) else { throw ProtocolError.malformed("wrong size of a clip") }
            guard isSharing else { return (nil, nil) }
            expected = (id, kind, size)
            arrived = Data()
            return (request(id), nil)
        case .clipRead:
            _ = try frame.expect(size: 8)
            let id = try reader.uint32(), offset = Int(try reader.uint32())
            // An older offer may still be asked for. Its answer isn't needed any more.
            guard let offered, id == lastID, offset < offered.count else { return (nil, nil) }
            return (Frame(.clipData, Frame.bytes(id) + offered[offset..<min(offset + ClipExchange.pieceSize, offered.count)]), nil)
        default:
            let id = try reader.uint32(), piece = frame.payload.dropFirst(4)
            guard !piece.isEmpty else { throw ProtocolError.malformed("empty piece of a clip") }
            guard let expected, id == expected.id else { return (nil, nil) }
            guard arrived.count + piece.count <= expected.size else { throw ProtocolError.malformed("too much of a clip") }
            arrived += piece
            if arrived.count < expected.size { return (request(id), nil) }
            self.expected = nil
            return (nil, Clip(expected.kind, arrived))
        }
    }

    private func request(_ id: UInt32) -> Frame { Frame(.clipRead, Frame.bytes(id) + Frame.bytes(UInt32(arrived.count))) }
}
