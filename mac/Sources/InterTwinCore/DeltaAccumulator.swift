import CoreGraphics

/// Turns movements with decimals into whole numbers without losing the remainder.
public struct DeltaAccumulator {
    private var restX: CGFloat = 0
    private var restY: CGFloat = 0

    public init() {}

    public mutating func add(_ dx: CGFloat, _ dy: CGFloat) -> (Int16, Int16)? {
        restX += dx
        restY += dy
        let wholeX = min(max(restX.rounded(.towardZero), -32768), 32767)
        let wholeY = min(max(restY.rounded(.towardZero), -32768), 32767)
        guard wholeX != 0 || wholeY != 0 else { return nil }
        restX -= wholeX
        restY -= wholeY
        return (Int16(wholeX), Int16(wholeY))
    }
}
