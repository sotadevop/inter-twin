import Foundation

public enum FrameType: UInt8, Sendable {
    case hello = 1, commit, nonce, reveal, confirm, token, welcome, reject, ping
    case screens = 19, enter, point, button, scroll, leave, key, text
    case offerItem = 30, offerEnd, drop, offerCancel, offerDone, read, data, readFailed
    case edge = 40, moved, move, back, capture, release, dragEdge
    case clipSharing = 50, clipOffer, clipRead, clipData
}

public enum RejectReason: UInt8, Sendable {
    case version = 1, unknownMac, pairingClosed, declined
}

public enum ProtocolError: Error {
    case malformed(String)
}

/// One message of the protocol described in protocol/README.md.
public struct Frame: Equatable, Sendable {
    public static let protocolVersion: UInt8 = 7
    public static let maxPayload = 65535
    static let headerSize = 3

    public let type: FrameType
    public let payload: Data

    public init(_ type: FrameType, _ payload: Data = Data()) {
        precondition(payload.count <= Frame.maxPayload)
        self.type = type
        self.payload = Data(payload) // a fresh copy, so its indices start at 0
    }

    public static func point(_ position: PCPosition) -> Frame { Frame(.point, position.bytes) }

    /// The PC gets its mouse and keyboard back, and its pointer continues there.
    public static func release(_ position: PCPosition) -> Frame { Frame(.release, position.bytes) }

    /// - Parameters:
    ///   - plain: what the key types here without any modifiers, or 0
    ///   - typed: what the person typed with it, or 0 if it's a shortcut or not a symbol
    public static func key(_ code: UInt16, extended: Bool, down: Bool, plain: UInt16 = 0, typed: UInt16 = 0) -> Frame {
        Frame(.key, Data([(down ? 1 : 0) | (extended ? 2 : 0)]) + bytes(code) + bytes(plain) + bytes(typed))
    }

    public static func text(_ text: String) -> Frame {
        Frame(.text, text.utf16.prefix(maxPayload / 2).reduce(into: Data()) { $0 += bytes($1) })
    }

    public static func button(_ button: UInt8, down: Bool) -> Frame {
        Frame(.button, Data([button, down ? 1 : 0]))
    }

    public static func scroll(_ dx: Int16, _ dy: Int16) -> Frame {
        Frame(.scroll, bytes(UInt16(bitPattern: dx)) + bytes(UInt16(bitPattern: dy)))
    }

    public func expect(size: Int) throws -> Frame {
        guard payload.count == size else {
            throw ProtocolError.malformed("\(type) has \(payload.count) bytes instead of \(size)")
        }
        return self
    }

    public func encoded() -> Data {
        Data([type.rawValue]) + Frame.bytes(UInt16(payload.count)) + payload
    }

    static func bytes(_ value: UInt16) -> Data { Data([UInt8(value >> 8), UInt8(value & 0xff)]) }
    static func bytes(_ value: UInt32) -> Data { bytes(UInt16(value >> 16)) + bytes(UInt16(value & 0xffff)) }
}

/// Cuts the incoming byte stream into frames.
public struct FrameReader {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) { buffer.append(data) }

    /// Returns nil until a whole frame has arrived.
    public mutating func next() throws -> Frame? {
        guard buffer.count >= Frame.headerSize else { return nil }
        let header = [UInt8](buffer.prefix(Frame.headerSize))
        let length = Int(header[1]) << 8 | Int(header[2])
        guard let type = FrameType(rawValue: header[0]) else { throw ProtocolError.malformed("unknown type \(header[0])") }
        guard buffer.count >= Frame.headerSize + length else { return nil }
        let payload = buffer.dropFirst(Frame.headerSize).prefix(length)
        let frame = Frame(type, Data(payload))
        buffer = Data(buffer.dropFirst(Frame.headerSize + length))
        return frame
    }
}
