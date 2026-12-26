import AppKit
import InterTwinCore

/// Watches the Mac pointer, and hands its movement to Windows after it crosses the top edge.
///
/// While you're on Windows, the Mac pointer is frozen and an invisible panel lies under it.
/// The panel catches clicks and scrolling, so nothing on the Mac reacts. This way no
/// Accessibility permission is needed.
final class PointerCapture {
    /// Windows counts 120 per wheel notch. This makes a trackpad swipe feel about the same.
    private static let wheelUnitsPerPoint: CGFloat = 3
    private static let wheelUnitsPerLine: CGFloat = 40

    /// Receives everything that has to go to Windows.
    var send: ((Frame) -> Void)?

    private(set) var isOnWindows = false
    private var isEnabled = false
    private var detector = EdgeDetector()
    private var movement = DeltaAccumulator(scale: 16)
    private var scrolling = DeltaAccumulator(scale: 1)
    private var leftClickSentAs: UInt8 = 0
    private var monitors: [Any] = []
    private let shield = ShieldPanel()

    func enable() {
        guard !isEnabled else { return }
        isEnabled = true
        detector = EdgeDetector()
        NSEvent.isMouseCoalescingEnabled = false // merged events would lose some movement

        let events: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel,
        ]
        // Global: events that go to other apps. Local: events that go to this app or its panel.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            _ = self?.handle(event)
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.handle(event) == true ? nil : event
        }) {
            monitors.append(local)
        }
    }

    func disable() {
        returnToMac(at: nil)
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isEnabled = false
    }

    /// - Parameter position: where along the edge the pointer comes back, or nil to leave it where it is.
    func returnToMac(at position: UInt16?) {
        guard isOnWindows else { return }
        isOnWindows = false
        shield.orderOut(nil)
        if let position, let screen = NSScreen.screens.first {
            let fraction = CGFloat(position) / 65535
            // CoreGraphics counts from the top of the main screen, so a small y is near the top edge.
            CGWarpMouseCursorPosition(CGPoint(x: screen.frame.minX + fraction * (screen.frame.width - 1), y: 10))
        }
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Returns true if the event belongs to Windows and the Mac should ignore it.
    private func handle(_ event: NSEvent) -> Bool {
        guard isOnWindows else {
            // Only a plain movement crosses. Dragging files comes in a later version.
            if event.type == .mouseMoved { watchForEdge(event) }
            return false
        }

        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if let (dx, dy) = movement.add(event.deltaX, event.deltaY) { send?(.pair(.move, dx, dy)) }
        case .leftMouseDown:
            leftClickSentAs = event.modifierFlags.contains(.control) ? 1 : 0 // Control-click is a right click
            send?(.button(leftClickSentAs, down: true))
        case .leftMouseUp:
            send?(.button(leftClickSentAs, down: false))
        case .rightMouseDown:
            send?(.button(1, down: true))
        case .rightMouseUp:
            send?(.button(1, down: false))
        case .otherMouseDown where event.buttonNumber == 2:
            send?(.button(2, down: true))
        case .otherMouseUp where event.buttonNumber == 2:
            send?(.button(2, down: false))
        case .scrollWheel:
            let units = event.hasPreciseScrollingDeltas
                ? PointerCapture.wheelUnitsPerPoint : PointerCapture.wheelUnitsPerLine
            // Windows counts sideways scrolling in the opposite direction.
            if let (dx, dy) = scrolling.add(-event.scrollingDeltaX * units, event.scrollingDeltaY * units) {
                send?(.pair(.scroll, dx, dy))
            }
        default:
            break
        }
        return true
    }

    private func watchForEdge(_ event: NSEvent) {
        guard let screen = NSScreen.screens.first,
              let position = detector.moved(to: NSEvent.mouseLocation, deltaY: event.deltaY, screen: screen.frame)
        else { return }

        isOnWindows = true
        movement = DeltaAccumulator(scale: 16)
        scrolling = DeltaAccumulator(scale: 1)
        CGAssociateMouseAndMouseCursorPosition(0)
        shield.cover(NSEvent.mouseLocation)
        send?(.enter(at: position))
    }
}

/// The invisible panel under the frozen pointer.
private final class ShieldPanel: NSPanel {
    private static let size: CGFloat = 120

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: ShieldPanel.size, height: ShieldPanel.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu // above the menu bar
        isOpaque = false
        backgroundColor = NSColor.black.withAlphaComponent(0.01)
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        contentView = ShieldView()
    }

    func cover(_ point: CGPoint) {
        setFrameOrigin(CGPoint(x: point.x - ShieldPanel.size / 2, y: point.y - ShieldPanel.size / 2))
        orderFrontRegardless()
    }

    // By default macOS pushes windows below the menu bar, but this one has to cover it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class ShieldView: NSView {
    private static let noCursor = NSCursor(image: NSImage(size: CGSize(width: 1, height: 1)), hotSpot: .zero)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // macOS may ignore this while another app is in front. Then the frozen pointer just stays visible.
    override func cursorUpdate(with event: NSEvent) { ShieldView.noCursor.set() }
}
