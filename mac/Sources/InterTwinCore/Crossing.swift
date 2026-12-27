import CoreGraphics

/// Decides when the pointer leaves the Mac.
///
/// Normally, moving outwards at the very edge is enough. With menu bar protection you have to
/// keep pushing at the top for a moment, which avoids accidental crossings but feels like a stop.
public struct MacExit {
    private static let edgeThickness: CGFloat = 2
    /// In points. 25 takes up to a quarter of a second when you move slowly.
    private static let protectedPush: CGFloat = 25

    private let protectsMenuBar: Bool
    private var push: CGFloat = 0

    public init(protectsMenuBar: Bool) { self.protectsMenuBar = protectsMenuBar }

    /// - Parameter location: the pointer after the movement. macOS has already stopped it at the edge.
    /// - Returns: the Windows screen and the point on the desk where the pointer comes in
    public mutating func moved(to location: CGPoint, by delta: CGVector, in layout: DeskLayout) -> (screen: DeskScreen, point: CGPoint)? {
        guard let source = layout.macScreen(at: location) else { return nil }
        let frame = source.frame, edge = MacExit.edgeThickness
        let inside = source.clamp(location)

        // Only the part of the movement that really pushes against an edge counts.
        let leavesX = (delta.dx < 0 && location.x - frame.minX <= edge) || (delta.dx > 0 && frame.maxX - location.x <= edge)
        let leavesTop = delta.dy < 0 && location.y - frame.minY <= edge
        let leavesY = leavesTop || (delta.dy > 0 && frame.maxY - location.y <= edge)
        guard leavesX || leavesY else {
            push = 0
            return nil
        }
        var target = inside
        if leavesX { target.x = (delta.dx < 0 ? frame.minX : frame.maxX) + delta.dx }
        if leavesY { target.y = (delta.dy < 0 ? frame.minY : frame.maxY) + delta.dy }

        guard let found = layout.neighbour(of: source, towards: target), !found.screen.isMac else {
            push = 0
            return nil
        }
        if protectsMenuBar && leavesTop {
            push -= delta.dy
            guard push >= MacExit.protectedPush else { return nil }
        }
        push = 0
        return found
    }
}

/// Follows the pointer while it's on the Windows screens.
public struct RemotePointer {
    /// How far to push before returning to the Mac, so a trembling finger doesn't switch computers.
    private static let returnPush: CGFloat = 5

    public enum Step: Equatable {
        case onPC(Frame)
        case backToMac(CGPoint)
    }

    private let layout: DeskLayout
    private var screen: DeskScreen
    private var point: CGPoint
    private var push: CGFloat = 0

    public init(layout: DeskLayout, screen: DeskScreen, point: CGPoint) {
        self.layout = layout
        self.screen = screen
        self.point = point
    }

    /// Continues where the PC's own mouse is. Nil if that screen is gone.
    public init?(layout: DeskLayout, position: PCPosition) {
        guard let screen = layout.pcScreen(position.screen) else { return nil }
        self.init(layout: layout, screen: screen, point: position.point(on: screen))
    }

    /// Where the pointer is, as a message to Windows.
    public var frame: Frame { .point(position) }
    public var position: PCPosition { PCPosition(point, on: screen) }

    /// The PC's own mouse moved the pointer too.
    public mutating func moved(to position: PCPosition) {
        guard let screen = layout.pcScreen(position.screen) else { return }
        self.screen = screen
        point = position.point(on: screen)
        push = 0
    }

    /// - Parameter staysOnPC: true while a button is held, so that dragging a window can't end on the Mac
    public mutating func move(by delta: CGVector, staysOnPC: Bool) -> Step {
        let target = CGPoint(x: point.x + delta.dx, y: point.y + delta.dy)
        guard !screen.frame.contains(target) else {
            point = target
            push = 0
            return .onPC(frame)
        }
        let inside = screen.clamp(target)
        let next = layout.neighbour(of: screen, towards: target)
        if let next, !next.screen.isMac {
            screen = next.screen
            point = next.point
            push = 0
        } else if let next, !staysOnPC {
            push += hypot(target.x - inside.x, target.y - inside.y)
            point = inside
            if push >= RemotePointer.returnPush { return .backToMac(next.point) }
        } else {
            point = inside
            push = 0
        }
        return .onPC(frame)
    }
}
