import AppKit
import Carbon.HIToolbox
import InterTwinCore

/// Watches the Mac pointer and keyboard, and hands both to Windows while the pointer is over there.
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
    /// How close to an edge the link is woken up, and how often.
    private static let wakeDistance: CGFloat = 200
    private static let wakeInterval: TimeInterval = 0.03
    /// How far inside the Mac screen the pointer comes back.
    private static let returnInset: CGFloat = 4

    /// Receives everything that has to go to Windows.
    var send: ((Frame) -> Void)?
    var ping: (() -> Void)?
    /// Called before the pointer goes to Windows, with the place where it arrives.
    var willCross: ((PCPosition) -> Void)?
    /// Called when the pointer is on Windows, whichever mouse brought it there.
    var didArrive: (() -> Void)?
    /// Called after the trackpad brought the pointer back to the Mac, with the place where it is.
    var didReturn: ((CGPoint) -> Void)?
    /// Called when a mouse or trackpad of this Mac moves the pointer on the Mac.
    var onOwnMovement: ((CGPoint) -> Void)?
    let timer = CrossingTimer()

    var layout = DeskLayout(mac: [], pc: [], places: [:]) {
        didSet {
            guard layout != oldValue else { return }
            leaveWindows() // the screen under the remote pointer may be gone
        }
    }
    var protectsMenuBar = false {
        didSet { exit = MacExit(protectsMenuBar: protectsMenuBar) }
    }

    /// Set while the pointer is on Windows.
    private var remote: RemotePointer?
    private let files: FileSender
    private let fileDrag = FileDragWatcher()
    /// Set while you hold files over Windows.
    private var carriedOffer: UInt32?
    private var isEnabled = false
    private var exit = MacExit(protectsMenuBar: false)
    private var keys = KeyTranslator(isISOKeyboard: false)
    private var scrolling = DeltaAccumulator()
    private var heldButtons: [UInt8] = []
    private var leftClickSentAs: UInt8 = 0
    private var monitors: [Any] = []
    private var shields: [ShieldWindow] = []
    private var frozenAt = CGPoint.zero
    private var isCursorHidden = false
    private var skipsNextMovement = false
    private var lastWakeAt: TimeInterval = 0
    private var previousApp: NSRunningApplication?
    private var observers: [NSObjectProtocol] = []

    init(files: FileSender) { self.files = files }

    func enable() {
        guard !isEnabled else { return }
        isEnabled = true
        exit = MacExit(protectsMenuBar: protectsMenuBar)
        NSEvent.isMouseCoalescingEnabled = false // merged events would lose some movement
        // By default macOS ignores the trackpad for a quarter of a second after an app moves the pointer.
        CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0
        prepareShields()

        let pointerEvents: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel,
        ]
        // Global: events that go to other apps. Keys are never read there, only while you're on Windows.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: pointerEvents, handler: { [weak self] event in
            _ = self?.handle(event)
        }) {
            monitors.append(global)
        }
        // Local: events that go to this app or its invisible windows.
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: pointerEvents.union([.keyDown, .keyUp, .flagsChanged]),
            handler: { [weak self] event in self?.handle(event) == true ? nil : event }
        ) {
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
                self?.previousApp = nil // the person just chose another app, so don't bring back the old one
                self?.leaveWindows()
            },
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.prepareShields()
            },
        ]
    }

    func disable() {
        leaveWindows()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        shields = []
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isEnabled = false
    }

    // MARK: Crossing

    private func cross(to screen: DeskScreen, at point: CGPoint, eventTime: TimeInterval) {
        timer.start(eventTime: eventTime)
        let pointer = RemotePointer(layout: layout, screen: screen, point: point)
        willCross?(pointer.position)
        begin(with: pointer)
        ping?() // measures the link at this moment
    }

    /// The mouse of the PC went back to Windows. The trackpad and keyboard of the Mac come along, so
    /// there's only one pointer on the desk, and both keyboards type where it is.
    func join(at position: PCPosition) {
        guard isEnabled, remote == nil, let pointer = RemotePointer(layout: layout, position: position) else { return }
        begin(with: pointer)
    }

    private func begin(with pointer: RemotePointer) {
        remote = pointer
        scrolling = DeltaAccumulator()
        heldButtons = []
        keys = KeyTranslator(isISOKeyboard: KBGetLayoutType(Int16(LMGetKbdType())) == PhysicalKeyboardLayoutType(kKeyboardISO))
        skipsNextMovement = false
        frozenAt = NSEvent.mouseLocation
        send?(Frame(.enter))
        send?(pointer.frame)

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
        didArrive?()
    }

    /// The PC's own mouse moved the pointer that the Mac is steering over there.
    func remotePointerMoved(to position: PCPosition) { remote?.moved(to: position) }

    /// The PC's own mouse brings the pointer to the Mac.
    /// - Returns: false while you hold something over Windows, because letting go has to happen there
    func makeRoomForGuest() -> Bool {
        guard carriedOffer == nil, heldButtons.isEmpty else { return false }
        leaveWindows()
        return true
    }

    /// The PC doesn't want to be steered now, for example because its screen is locked.
    func stop() { leaveWindows() }

    /// - Parameter point: where on the desk the pointer comes back, or nil to leave it where it is.
    private func leaveWindows(to point: CGPoint? = nil) {
        guard remote != nil else { return }
        remote = nil
        if let carriedOffer { files.cancel(carriedOffer) } // you still hold the files, now on the Mac again
        carriedOffer = nil
        send?(Frame(.leave)) // Windows then lets go of all keys and buttons
        shields.forEach { $0.orderOut(nil) }
        if isCursorHidden {
            CGDisplayShowCursor(CGMainDisplayID())
            isCursorHidden = false
        }
        if let point, let screen = layout.macScreen(at: point) {
            let area = screen.frame.insetBy(dx: PointerCapture.returnInset, dy: PointerCapture.returnInset)
            // The desk uses the same coordinates as CoreGraphics, so nothing has to be converted.
            CGWarpMouseCursorPosition(CGPoint(x: min(max(point.x, area.minX), area.maxX), y: min(max(point.y, area.minY), area.maxY)))
        }
        CGAssociateMouseAndMouseCursorPosition(1)
        // Typing continues in the app you were using before.
        if let previousApp {
            if #available(macOS 14, *) { NSApp.yieldActivation(to: previousApp) }
            previousApp.activate(options: [])
        }
        previousApp = nil
    }

    /// Only has an effect while InterTwin is in front.
    private func freeze() {
        guard remote != nil else { return }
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
        if remote != nil { shields.forEach { $0.orderFrontRegardless() } } // a monitor was plugged in or out
    }

    /// Safety net in case macOS doesn't bring InterTwin to the front: pull the pointer back to the edge.
    private func holdInPlace() {
        let here = NSEvent.mouseLocation
        guard hypot(here.x - frozenAt.x, here.y - frozenAt.y) > PointerCapture.allowedDrift else { return }
        CGWarpMouseCursorPosition(Desk.point(fromAppKit: frozenAt))
        skipsNextMovement = true // the next event would report the jump as a movement
        NSApp.activate(ignoringOtherApps: true)
        freeze()
    }

    // MARK: Events

    /// Returns true if the event belongs to Windows and the Mac should ignore it.
    private func handle(_ event: NSEvent) -> Bool {
        // These come from the mouse of the PC, and GuestControl has already dealt with them.
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == GuestControl.signature { return false }
        guard remote != nil else {
            switch event.type {
            case .leftMouseDown, .leftMouseUp: fileDrag.buttonChanged()
            case .mouseMoved, .leftMouseDragged: watchForEdge(event)
            default: break
            }
            return false
        }
        if let carriedOffer {
            carry(carriedOffer, event)
            return true
        }

        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            timer.moved(eventTime: event.timestamp)
            move(event)
        case .leftMouseDown:
            leftClickSentAs = event.modifierFlags.contains(.control) ? 1 : 0 // Control-click is a right click
            press(leftClickSentAs, down: true)
        case .leftMouseUp:
            press(leftClickSentAs, down: false)
        case .rightMouseDown:
            press(1, down: true)
        case .rightMouseUp:
            press(1, down: false)
        case .otherMouseDown where event.buttonNumber == 2:
            press(2, down: true)
        case .otherMouseUp where event.buttonNumber == 2:
            press(2, down: false)
        case .scrollWheel:
            let units = event.hasPreciseScrollingDeltas
                ? PointerCapture.wheelUnitsPerPoint : PointerCapture.wheelUnitsPerLine
            // Windows counts sideways scrolling in the opposite direction.
            if let (dx, dy) = scrolling.add(-event.scrollingDeltaX * units, event.scrollingDeltaY * units) {
                send?(.scroll(dx, dy))
            }
        case .keyDown:
            sendAll(keys.keyDown(event.keyCode, characters: event.characters ?? "",
                                 plain: event.characters(byApplyingModifiers: []) ?? "", modifiers: event.modifierFlags.rawValue))
        case .keyUp:
            sendAll(keys.keyUp(event.keyCode))
        case .flagsChanged:
            sendAll(keys.modifiersChanged(event.keyCode, modifiers: event.modifierFlags.rawValue))
        default:
            break
        }
        return true
    }

    /// While you hold files, only moving, letting go and Escape make sense.
    private func carry(_ offer: UInt32, _ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged, .mouseMoved:
            move(event)
        case .leftMouseUp:
            fileDrag.buttonChanged()
            carriedOffer = nil
            files.drop(offer)
        case .keyDown where event.keyCode == UInt16(kVK_Escape):
            carriedOffer = nil
            files.cancel(offer)
        default:
            break
        }
    }

    private func sendAll(_ frames: [Frame]) { frames.forEach { send?($0) } }

    private func press(_ button: UInt8, down: Bool) {
        heldButtons.removeAll { $0 == button }
        if down { heldButtons.append(button) }
        send?(.button(button, down: down))
    }

    private func move(_ event: NSEvent) {
        guard !skipsNextMovement else {
            skipsNextMovement = false
            return
        }
        switch remote?.move(by: CGVector(dx: event.deltaX, dy: event.deltaY), staysOnPC: !heldButtons.isEmpty) {
        case .onPC(let frame):
            send?(frame)
            holdInPlace()
        case .backToMac(let point):
            leaveWindows(to: point)
            didReturn?(point)
        case nil:
            break
        }
    }

    private func watchForEdge(_ event: NSEvent) {
        let location = Desk.point(fromAppKit: NSEvent.mouseLocation)
        onOwnMovement?(location)
        guard let frame = layout.macScreen(at: location)?.frame else { return }
        let distance = min(location.x - frame.minX, frame.maxX - location.x, location.y - frame.minY, frame.maxY - location.y)
        timer.pointerIsAtEdge(distance <= 2)
        if distance < PointerCapture.wakeDistance { wakeLink(at: event.timestamp) }

        if let next = exit.moved(to: location, by: CGVector(dx: event.deltaX, dy: event.deltaY), in: layout) {
            // Selecting text or moving a Mac window stays on the Mac. Only files can come along.
            let urls = event.type == .leftMouseDragged ? fileDrag.files() : []
            guard event.type == .mouseMoved || !urls.isEmpty else { return }
            cross(to: next.screen, at: next.point, eventTime: event.timestamp)
            if !urls.isEmpty { carriedOffer = files.offer(urls) }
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

/// The Mac's own screens on the desk.
enum Desk {
    /// AppKit counts y from the bottom of the main screen, the desk and CoreGraphics from its top.
    static func point(fromAppKit point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    static func macScreens() -> [DeskScreen] {
        NSScreen.screens.enumerated().map { index, screen in
            let topLeft = point(fromAppKit: CGPoint(x: screen.frame.minX, y: screen.frame.maxY))
            return DeskScreen(id: "mac-\(index)", label: index == 0 ? "Mac" : "Mac \(index + 1)", owner: .mac,
                              frame: CGRect(origin: topLeft, size: screen.frame.size))
        }
    }
}
