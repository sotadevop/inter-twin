import Foundation

public enum FrameType: UInt8, Sendable {
    case hello = 1, commit, nonce, reveal, confirm, token, welcome, reject, ping
    case enter = 20, move, button, scroll, leave
}

public enum RejectReason: UInt8, Sendable {
    case version = 1, unknownMac, pairingClosed, declined
}

public enum ProtocolError: Error {
    case malformed(String)
}

/// One message of the protocol described in protocol/README.md.
public struct Frame: Equatable, Sendable {
    public static let protocolVersion: UInt8 = 1
    public static let maxPayload = 1024
    static let headerSize = 3

    public let type: FrameType
    public let payload: Data

    public init(_ type: FrameType, _ payload: Data = Data()) {
        precondition(payload.count <= Frame.maxPayload)
        self.type = type
        self.payload = Data(payload) // a fresh copy, so its indices start at 0
    }

    public static func enter(at position: UInt16) -> Frame { Frame(.enter, bytes(position)) }

    public static func button(_ button: UInt8, down: Bool) -> Frame {
        Frame(.button, Data([button, down ? 1 : 0]))
    }

    public static func pair(_ type: FrameType, _ first: Int16, _ second: Int16) -> Frame {
        Frame(type, bytes(UInt16(bitPattern: first)) + bytes(UInt16(bitPattern: second)))
    }

    public func uint16(at offset: Int) -> UInt16 {
        UInt16(payload[offset]) << 8 | UInt16(payload[offset + 1])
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

    private static func bytes(_ value: UInt16) -> Data { Data([UInt8(value >> 8), UInt8(value & 0xff)]) }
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
        guard length <= Frame.maxPayload else { throw ProtocolError.malformed("a frame of \(length) bytes is too large") }
        guard let type = FrameType(rawValue: header[0]) else { throw ProtocolError.malformed("unknown type \(header[0])") }
        guard buffer.count >= Frame.headerSize + length else { return nil }
        let payload = buffer.dropFirst(Frame.headerSize).prefix(length)
        let frame = Frame(type, Data(payload))
        buffer = Data(buffer.dropFirst(Frame.headerSize + length))
        return frame
    }
}
