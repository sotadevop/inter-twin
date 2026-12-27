import CoreGraphics
import Foundation

/// A Windows monitor, as the PC describes it.
public struct PCScreen: Equatable, Sendable {
    /// Stays the same for the same monitor, so its place on the desk can be remembered.
    public let id: String
    public let label: String
    /// Position in the Windows display settings, in pixels.
    public let origin: CGPoint
    /// In logical units: pixels divided by the display scaling. That's how large things look.
    public let size: CGSize

    public init(id: String, label: String, origin: CGPoint, size: CGSize) {
        self.id = id
        self.label = label
        self.origin = origin
        self.size = size
    }

    public static func list(from frame: Frame) throws -> [PCScreen] {
        var reader = PayloadReader(frame.payload)
        let count = Int(try reader.uint8())
        let screens = try (0..<count).map { _ -> PCScreen in
            let x = Int32(bitPattern: try reader.uint32())
            let y = Int32(bitPattern: try reader.uint32())
            let width = try reader.uint16(), height = try reader.uint16(), percent = try reader.uint16()
            // Real monitors are much larger. Tiny ones would break the calculations with positions.
            guard width >= 100, height >= 100, (50...1000).contains(percent) else {
                throw ProtocolError.malformed("a screen has an impossible size")
            }
            let scale = CGFloat(percent) / 100
            let id = try reader.string(), label = try reader.string()
            return PCScreen(id: id, label: label, origin: CGPoint(x: Int(x), y: Int(y)),
                            size: CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale))
        }
        guard reader.isAtEnd, Set(screens.map(\.id)).count == screens.count else {
            throw ProtocolError.malformed("the screen list is broken")
        }
        return screens
    }
}

/// Reads numbers and texts from a payload, and refuses to read past its end.
struct PayloadReader {
    private var rest: ArraySlice<UInt8>

    init(_ payload: Data) { rest = [UInt8](payload)[...] }

    var isAtEnd: Bool { rest.isEmpty }

    mutating func uint8() throws -> UInt8 {
        guard let byte = rest.popFirst() else { throw ProtocolError.malformed("the message is too short") }
        return byte
    }

    mutating func uint16() throws -> UInt16 { UInt16(try uint8()) << 8 | UInt16(try uint8()) }
    mutating func uint32() throws -> UInt32 { UInt32(try uint16()) << 16 | UInt32(try uint16()) }

    mutating func uint64() throws -> UInt64 { UInt64(try uint32()) << 32 | UInt64(try uint32()) }

    /// A text with its length in one byte.
    mutating func string() throws -> String {
        let bytes = try (0..<Int(try uint8())).map { _ in try uint8() }
        guard let text = String(bytes: bytes, encoding: .utf8) else { throw ProtocolError.malformed("broken text") }
        return text
    }
}
