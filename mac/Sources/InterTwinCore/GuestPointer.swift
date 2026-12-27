import CoreGraphics

/// Follows the Mac pointer while the mouse of the PC moves it.
public struct GuestPointer {
    public enum Step: Equatable {
        case onMac(CGPoint)
        case backToPC(PCPosition)
    }

    /// On the desk, which has the same coordinates as the Mac screens.
    public private(set) var point: CGPoint
    private var exit: MacExit

    /// Decides whether a push against the edge of a Windows screen leads to the Mac.
    /// - Returns: the pointer where it comes in, or nil if there's no Mac screen on that side
    public init?(layout: DeskLayout, position: PCPosition, push: CGVector, protectsMenuBar: Bool) {
        guard let screen = layout.pcScreen(position.screen) else { return nil }
        let from = position.point(on: screen)
        guard let next = layout.neighbour(of: screen, towards: CGPoint(x: from.x + push.dx, y: from.y + push.dy)),
              next.screen.isMac else { return nil }
        point = next.point
        exit = MacExit(protectsMenuBar: protectsMenuBar)
    }

    /// For when the trackpad brought the pointer to the Mac. From here on, the mouse of the PC moves it too.
    public init(at point: CGPoint, protectsMenuBar: Bool) {
        self.point = point
        exit = MacExit(protectsMenuBar: protectsMenuBar)
    }

    /// The Mac's own trackpad moved the pointer.
    public mutating func moved(to point: CGPoint) { self.point = point }

    /// - Parameter staysOnMac: true while a button is held, so that dragging can't end on Windows
    public mutating func move(by delta: CGVector, in layout: DeskLayout, staysOnMac: Bool) -> Step {
        let target = CGPoint(x: point.x + delta.dx, y: point.y + delta.dy)
        if layout.screens.contains(where: { $0.isMac && $0.frame.contains(target) }) {
            point = target
            return .onMac(point)
        }
        // Stop at the edge first, as macOS does with its own mouse, and then see what's behind it.
        guard let source = layout.macScreen(at: point) else { return .onMac(point) }
        point = source.clamp(target)
        if !staysOnMac, let next = exit.moved(to: point, by: delta, in: layout) {
            return .backToPC(PCPosition(next.point, on: next.screen))
        }
        return .onMac(point)
    }
}
