import AppKit
import InterTwinCore

/// Watches the Mac pointer, and hands its movement to Windows after it crosses the top edge.
///
/// macOS only lets the app in front freeze and hide the pointer. So while you're on Windows,
/// InterTwin comes to the front with an invisible window over all Mac screens. That window
/// also catches clicks, scrolling and typing, so nothing on the Mac reacts. This way no
/// Accessibility permission is needed.
final class PointerCapture {
    /// Windows counts 120 per wheel notch. This makes a trackpad swipe feel about the same.
    private static let wheelUnitsPerPoint: CGFloat = 3
    private static let wheelUnitsPerLine: CGFloat = 40
    /// How far the Mac pointer may wander if macOS refuses to freeze it.
    private static let allowedDrift: CGFloat = 100
    /// How close to the edge the link is woken up, and how often.
    private static let wakeDistance: CGFloat = 200
    private static let wakeInterval: TimeInterval = 0.03

    /// Receives everything that has to go to Windows.
    var send: ((Frame) -> Void)?
    var ping: (() -> Void)?
    let timer = CrossingTimer()

    var protectsMenuBar = false {
        didSet { detector = EdgeDetector(protectsMenuBar: protectsMenuBar) }
    }

    private(set) var isOnWindows = false
    private var isEnabled = false
    private var detector = EdgeDetector()
    private var movement = DeltaAccumulator(scale: 16)
    private var scrolling = DeltaAccumulator(scale: 1)
    private var leftClickSentAs: UInt8 = 0
    private var monitors: [Any] = []
    private var shields: [ShieldWindow] = []
    private var frozenAt = CGPoint.zero
    private var isCursorHidden = false
    private var skipsNextMovement = false
    private var lastWakeAt: TimeInterval = 0
    private var previousApp: NSRunningApplication?
    private var observers: [NSObjectProtocol] = []

    func enable() {
        guard !isEnabled else { return }
        isEnabled = true
        detector = EdgeDetector(protectsMenuBar: protectsMenuBar)
        NSEvent.isMouseCoalescingEnabled = false // merged events would lose some movement
        // By default macOS ignores the trackpad for a quarter of a second after an app moves the pointer.
        CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0
        prepareShields()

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

        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.timer.mark("in front")
                self?.freeze()
            },
            // Command-Tab to another Mac app also brings the pointer back, so you can never get stuck.
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.otherAppCameToFront()
            },
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.prepareShields()
            },
        ]
    }

    func disable() {
        returnToMac(at: nil)
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        shields = []
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isEnabled = false
    }

    /// - Parameter position: where along the edge the pointer comes back, or nil to leave it where it is.
    func returnToMac(at position: UInt16?) {
        guard isOnWindows else { return }
        endCrossing()
        if let position, let screen = NSScreen.screens.first {
            let fraction = CGFloat(position) / 65535
            // CoreGraphics counts from the top of the main screen, so a small y is near the top edge.
            CGWarpMouseCursorPosition(CGPoint(x: screen.frame.minX + fraction * (screen.frame.width - 1), y: 10))
        }
        CGAssociateMouseAndMouseCursorPosition(1)
        // Typing continues in the app you were using before.
        if let previousApp {
            if #available(macOS 14, *) { NSApp.yieldActivation(to: previousApp) }
            previousApp.activate(options: [])
        }
        previousApp = nil
    }

    private func otherAppCameToFront() {
        guard isOnWindows else { return }
        previousApp = nil // the person just chose another app, so don't bring back the old one
        send?(Frame(.leave))
        returnToMac(at: nil)
    }

    private func endCrossing() {
        isOnWindows = false
        shields.forEach { $0.orderOut(nil) }
        if isCursorHidden {
            CGDisplayShowCursor(CGMainDisplayID())
            isCursorHidden = false
        }
    }

    /// Only has an effect while InterTwin is in front.
    private func freeze() {
        guard isOnWindows else { return }
        CGAssociateMouseAndMouseCursorPosition(0)
        if !isCursorHidden {
            CGDisplayHideCursor(CGMainDisplayID())
            isCursorHidden = true
        }
    }

    /// Creating windows as large as the screen takes time, so it happens before the first crossing.
    private func prepareShields() {
        shields.forEach { $0.orderOut(nil) }
        shields = NSScreen.screens.map(ShieldWindow.init(covering:))
        if isOnWindows { shields.forEach { $0.orderFrontRegardless() } } // a monitor was plugged in or out
    }

    private func cross(at position: UInt16, eventTime: TimeInterval) {
        timer.start(eventTime: eventTime)
        isOnWindows = true
        movement = DeltaAccumulator(scale: 16)
        scrolling = DeltaAccumulator(scale: 1)
        skipsNextMovement = false
        frozenAt = NSEvent.mouseLocation
        send?(.enter(at: position))
        ping?() // measures the link at this moment

        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front == NSRunningApplication.current ? nil : front
        shields.forEach { $0.orderFrontRegardless() }
        // The shield becomes the main window, so the InterTwin window stays where it was.
        shields.first?.makeKey()
        shields.first?.makeMain()
        timer.mark("window shown")
        // The newer activate() leaves background apps in the background, so it doesn't fit here.
        NSApp.activate(ignoringOtherApps: true)
        timer.mark("activation asked")
        freeze()
    }

    /// Safety net in case macOS doesn't bring InterTwin to the front: pull the pointer back to the edge.
    private func holdInPlace() {
        let here = NSEvent.mouseLocation
        guard hypot(here.x - frozenAt.x, here.y - frozenAt.y) > PointerCapture.allowedDrift,
              let screen = NSScreen.screens.first else { return }
        // AppKit counts y from the bottom of the main screen, CoreGraphics from its top.
        CGWarpMouseCursorPosition(CGPoint(x: frozenAt.x, y: max(screen.frame.maxY - frozenAt.y, 0)))
        skipsNextMovement = true // the next event would report the jump as a movement
        NSApp.activate(ignoringOtherApps: true)
        freeze()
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
            timer.moved(eventTime: event.timestamp)
            if skipsNextMovement {
                skipsNextMovement = false
            } else if let (dx, dy) = movement.add(event.deltaX, event.deltaY) {
                send?(.pair(.move, dx, dy))
            }
            holdInPlace()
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
        guard let screen = NSScreen.screens.first else { return }
        let location = NSEvent.mouseLocation
        let distance = screen.frame.maxY - location.y
        timer.pointerIsAtEdge(distance <= 2)
        if distance < PointerCapture.wakeDistance && event.deltaY < 0 { wakeLink(at: event.timestamp) }

        if let position = detector.moved(to: location, deltaY: event.deltaY, screen: screen.frame) {
            cross(at: position, eventTime: event.timestamp)
            // The movement that hit the edge goes on over there, so the pointer keeps its speed.
            if let (dx, dy) = movement.add(event.deltaX, event.deltaY) { send?(.pair(.move, dx, dy)) }
        }
    }

    /// Wi-Fi sleeps between messages, and the first one after a pause can take a tenth of a second
    /// longer. A few pings on the way to the edge make sure it's awake when you cross.
    private func wakeLink(at time: TimeInterval) {
        guard time - lastWakeAt > PointerCapture.wakeInterval else { return }
        lastWakeAt = time
        ping?()
    }
}

/// An invisible window over one Mac screen. It catches everything while you're on Windows.
private final class ShieldWindow: NSWindow {
    init(covering screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .screenSaver // above everything, including the menu bar
        isOpaque = false
        // Fully clear windows let clicks through, so it's black at 1%.
        backgroundColor = NSColor.black.withAlphaComponent(0.01)
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        contentView = ShieldView()
        setFrame(screen.frame, display: true)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // By default macOS pushes windows below the menu bar, but this one has to cover it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    // Typing doesn't go to Windows yet. Without this, every key would make the Mac beep.
    override func keyDown(with event: NSEvent) {}
}

private final class ShieldView: NSView {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
