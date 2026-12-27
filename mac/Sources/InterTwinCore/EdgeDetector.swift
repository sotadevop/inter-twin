import CoreGraphics

/// Decides when the pointer crosses the top edge.
///
/// Moving up at the very edge is enough. Asking for more of a push would protect the menu bar
/// better, but measurements showed that even 25 points felt like a stop of a quarter second.
public struct EdgeDetector {
    /// In points. Higher means fewer accidental crossings, lower means less waiting at the edge.
    public static let requiredPush: CGFloat = 1
    private static let edgeThickness: CGFloat = 2

    private var push: CGFloat = 0

    public init() {}

    /// - Parameters:
    ///   - location: the pointer in screen coordinates, where y grows upwards
    ///   - deltaY: the movement, where negative means up
    /// - Returns: the position along the edge (0 = left, 65535 = right) when the pointer crosses
    public mutating func moved(to location: CGPoint, deltaY: CGFloat, screen: CGRect) -> UInt16? {
        let isAtEdge = location.x >= screen.minX && location.x <= screen.maxX
            && screen.maxY - location.y <= EdgeDetector.edgeThickness
        guard isAtEdge, deltaY <= 0 else {
            push = 0
            return nil
        }
        push -= deltaY
        guard push >= EdgeDetector.requiredPush else { return nil }
        push = 0
        let fraction = min(max((location.x - screen.minX) / screen.width, 0), 1)
        return UInt16((fraction * 65535).rounded())
    }
}

/// Turns movements with decimals into whole numbers without losing the remainder.
public struct DeltaAccumulator {
    private let scale: CGFloat
    private var restX: CGFloat = 0
    private var restY: CGFloat = 0

    public init(scale: CGFloat) { self.scale = scale }

    public mutating func add(_ dx: CGFloat, _ dy: CGFloat) -> (Int16, Int16)? {
        restX += dx * scale
        restY += dy * scale
        let wholeX = min(max(restX.rounded(.towardZero), -32768), 32767)
        let wholeY = min(max(restY.rounded(.towardZero), -32768), 32767)
        guard wholeX != 0 || wholeY != 0 else { return nil }
        restX -= wholeX
        restY -= wholeY
        return (Int16(wholeX), Int16(wholeY))
    }
}
