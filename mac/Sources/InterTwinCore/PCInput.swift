import CoreGraphics
import Foundation

/// A place on a Windows screen, as it travels between the computers: 0 to 65535 along each side.
public struct PCPosition: Equatable, Sendable {
    /// The screen's place in the list from Windows.
    public let screen: UInt8
    public let x: UInt16
    public let y: UInt16

    public init(screen: UInt8, x: UInt16, y: UInt16) { (self.screen, self.x, self.y) = (screen, x, y) }

    init(_ point: CGPoint, on screen: DeskScreen) {
        guard case .pc(let index) = screen.owner else { preconditionFailure("this is a Mac screen") }
        func share(_ value: CGFloat, _ start: CGFloat, _ length: CGFloat) -> UInt16 {
            UInt16((min(max((value - start) / (length - 1), 0), 1) * 65535).rounded())
        }
        self.init(screen: UInt8(index), x: share(point.x, screen.frame.minX, screen.frame.width),
                  y: share(point.y, screen.frame.minY, screen.frame.height))
    }

    func point(on screen: DeskScreen) -> CGPoint {
        CGPoint(x: screen.frame.minX + CGFloat(x) / 65535 * (screen.frame.width - 1),
                y: screen.frame.minY + CGFloat(y) / 65535 * (screen.frame.height - 1))
    }

    var bytes: Data { Data([screen]) + Frame.bytes(x) + Frame.bytes(y) }
}

/// What the mouse and keyboard of the PC do.
public enum PCInput: Equatable, Sendable {
    /// The Windows pointer pushes against the outer edge of a screen.
    /// `withFiles` is true if the person drags files against it.
    case edge(PCPosition, CGVector, withFiles: Bool)
    /// The PC's own mouse moved the pointer while the Mac steers it.
    case moved(PCPosition)
    // These only arrive while the PC steers the Mac.
    case move(CGVector)
    case button(UInt8, down: Bool)
    case scroll(dx: Int16, dy: Int16)
    /// `plain` and `typed` say what the key types on the PC, see `Frame.key`.
    case key(UInt16, extended: Bool, down: Bool, plain: UInt16, typed: UInt16)
    case text(String)
    /// The PC took its mouse and keyboard back by itself.
    case back

    /// Returns nil for frames that aren't input.
    init?(_ frame: Frame) throws {
        var reader = PayloadReader(frame.payload)
        func position() throws -> PCPosition { PCPosition(screen: try reader.uint8(), x: try reader.uint16(), y: try reader.uint16()) }
        func number() throws -> Int16 { Int16(bitPattern: try reader.uint16()) }
        /// Movements travel in sixteenths of a point.
        func vector() throws -> CGVector { CGVector(dx: CGFloat(try number()) / 16, dy: CGFloat(try number()) / 16) }

        switch frame.type {
        case .edge, .dragEdge: self = .edge(try position(), try vector(), withFiles: frame.type == .dragEdge)
        case .moved: self = .moved(try position())
        case .move: self = .move(try vector())
        case .button:
            let button = try reader.uint8()
            guard button <= 2 else { throw ProtocolError.malformed("unknown mouse button") }
            self = .button(button, down: try reader.uint8() != 0)
        case .scroll: self = .scroll(dx: try number(), dy: try number())
        case .key:
            let flags = try reader.uint8()
            self = .key(try reader.uint16(), extended: flags & 2 != 0, down: flags & 1 != 0,
                        plain: try reader.uint16(), typed: try reader.uint16())
        case .text:
            guard let text = String(data: frame.payload, encoding: .utf16BigEndian) else { throw ProtocolError.malformed("broken text") }
            self = .text(text)
            return
        case .back: self = .back
        default: return nil
        }
        guard reader.isAtEnd else { throw ProtocolError.malformed("\(frame.type) is too long") }
    }
}
