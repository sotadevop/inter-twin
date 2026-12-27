import CoreGraphics

/// One screen on the desk.
///
/// All frames share the coordinates that macOS uses for its own screens: the main Mac screen
/// starts at 0/0, x grows to the right and y grows downwards.
public struct DeskScreen: Equatable, Sendable {
    public enum Owner: Equatable, Sendable {
        case mac
        /// The number is the screen's place in the list from Windows.
        case pc(Int)
    }

    public let id: String
    public let label: String
    public let owner: Owner
    public var frame: CGRect

    public init(id: String, label: String, owner: Owner, frame: CGRect) {
        self.id = id
        self.label = label
        self.owner = owner
        self.frame = frame
    }

    public var isMac: Bool { owner == .mac }

    /// The closest point that is still on this screen.
    func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, frame.minX), frame.maxX - 1), y: min(max(point.y, frame.minY), frame.maxY - 1))
    }
}

/// How all screens of both computers stand next to each other on the real desk.
public struct DeskLayout: Equatable, Sendable {
    /// Screens this close count as touching.
    private static let touchingDistance: CGFloat = 2
    /// How much of an edge two neighbours share at least, so there's a real passage between them.
    private static let smallestPassage: CGFloat = 0.2
    /// Edges and centres this close (relative to the screen) line up by themselves.
    private static let alignment: CGFloat = 0.06

    public private(set) var screens: [DeskScreen]

    /// - Parameter places: where the person put each Windows screen, by id
    public init(mac: [DeskScreen], pc: [PCScreen], places: [String: CGPoint]) {
        screens = mac
        let main = mac.first?.frame ?? .zero
        let indexed = Array(pc.enumerated())

        // First the ones with a known place. They are snapped again, because resolutions may have changed.
        for (index, screen) in indexed {
            guard let origin = places[screen.id] else { continue }
            add(screen, index, at: origin)
        }
        // New ones go in a row above the Mac, in the order they have in Windows.
        var nextX: CGFloat?
        for (index, screen) in indexed.sorted(by: { $0.element.origin.x < $1.element.origin.x }) where places[screen.id] == nil {
            let x = nextX ?? main.midX - screen.size.width / 2
            add(screen, index, at: CGPoint(x: x, y: main.minY - screen.size.height))
            nextX = x + screen.size.width
        }
    }

    private mutating func add(_ screen: PCScreen, _ index: Int, at origin: CGPoint) {
        let wanted = CGRect(origin: origin, size: screen.size)
        screens.append(DeskScreen(id: screen.id, label: screen.label, owner: .pc(index), frame: wanted))
        place(screen.id, at: origin)
    }

    /// Where the Windows screens are, to remember it.
    public var places: [String: CGPoint] {
        Dictionary(uniqueKeysWithValues: screens.filter { !$0.isMac }.map { ($0.id, $0.frame.origin) })
    }

    // MARK: Arranging

    /// Puts a Windows screen at the free spot closest to `origin` that touches another screen.
    public mutating func place(_ id: String, at origin: CGPoint) {
        guard let index = screens.firstIndex(where: { $0.id == id && !$0.isMac }) else { return }
        let size = screens[index].frame.size
        let others = screens.indices.filter { $0 != index }.map { screens[$0].frame }

        let spots = others.flatMap { DeskLayout.spots(for: CGRect(origin: origin, size: size), around: $0) }
        let free = spots.filter { spot in
            others.allSatisfy { other in
                let shared = spot.intersection(other)
                return shared.isNull || shared.width < 1 || shared.height < 1
            }
        }
        func distance(_ spot: CGRect) -> CGFloat { hypot(spot.minX - origin.x, spot.minY - origin.y) }
        if let best = free.min(by: { distance($0) < distance($1) }) { screens[index].frame = best }
    }

    private static func spots(for wanted: CGRect, around other: CGRect) -> [CGRect] {
        /// Slides along the edge, but keeps a passage and lines up when it's nearly aligned anyway.
        func slide(_ start: CGFloat, _ length: CGFloat, along otherStart: CGFloat, _ otherLength: CGFloat) -> CGFloat {
            let passage = min(length, otherLength) * smallestPassage
            let position = min(max(start, otherStart - length + passage), otherStart + otherLength - passage)
            let aligned = [otherStart, otherStart + otherLength - length, otherStart + (otherLength - length) / 2]
            let closest = aligned.min { abs($0 - position) < abs($1 - position) }!
            return abs(closest - position) <= length * alignment ? closest : position
        }
        let x = slide(wanted.minX, wanted.width, along: other.minX, other.width)
        let y = slide(wanted.minY, wanted.height, along: other.minY, other.height)
        return [
            CGPoint(x: x, y: other.minY - wanted.height), CGPoint(x: x, y: other.maxY),
            CGPoint(x: other.minX - wanted.width, y: y), CGPoint(x: other.maxX, y: y),
        ].map { CGRect(origin: $0, size: wanted.size) }
    }

    /// Windows screens that the pointer can't get to, because nothing connects them to the Mac.
    public var unreachable: Set<String> {
        var reached = Set(screens.filter(\.isMac).map(\.id))
        var isGrowing = true
        while isGrowing {
            isGrowing = false
            for screen in screens where !reached.contains(screen.id) {
                if screens.contains(where: { reached.contains($0.id) && DeskLayout.touch($0.frame, screen.frame) }) {
                    reached.insert(screen.id)
                    isGrowing = true
                }
            }
        }
        return Set(screens.map(\.id)).subtracting(reached)
    }

    private static func touch(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let overlapY = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return (overlapX > 1 && overlapY >= -touchingDistance) || (overlapY > 1 && overlapX >= -touchingDistance)
    }

    // MARK: Crossing

    /// The Mac screen under a point. The pointer can sit exactly on the outer edge, so the closest one counts.
    public func macScreen(at point: CGPoint) -> DeskScreen? {
        func distance(_ screen: DeskScreen) -> CGFloat {
            let inside = screen.clamp(point)
            return hypot(inside.x - point.x, inside.y - point.y)
        }
        return screens.filter(\.isMac).min { distance($0) < distance($1) }
    }

    func pcScreen(_ index: UInt8) -> DeskScreen? { screens.first { $0.owner == .pc(Int(index)) } }

    /// Finds the screen next door when a movement leaves `source`, or nil if there is none.
    func neighbour(of source: DeskScreen, towards target: CGPoint) -> (screen: DeskScreen, point: CGPoint)? {
        guard !source.frame.contains(target) else { return nil }
        // Look just behind the edge that was crossed, not at the target itself: a fast movement
        // could otherwise jump over a small screen.
        let inside = source.clamp(target)
        let overX = target.x - inside.x, overY = target.y - inside.y
        let step = DeskLayout.touchingDistance
        var probes = [CGPoint(x: inside.x + (overX < 0 ? -step : 1 + step), y: inside.y),
                      CGPoint(x: inside.x, y: inside.y + (overY < 0 ? -step : 1 + step))]
        if abs(overY) > abs(overX) { probes.reverse() }
        if overX == 0 { probes.removeAll { $0.x != inside.x } }
        if overY == 0 { probes.removeAll { $0.y != inside.y } }
        for probe in probes {
            if let screen = screens.first(where: { $0.id != source.id && $0.frame.contains(probe) }) {
                return (screen, screen.clamp(target))
            }
        }
        return nil
    }
}
