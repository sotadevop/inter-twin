import AppKit
import Carbon.HIToolbox
import InterTwinCore
import IOKit.pwr_mgt

/// Lets the mouse and keyboard of the PC steer this Mac.
///
/// The PC only sends movements. Where the pointer goes is decided here, because the Mac knows how
/// all screens stand on the desk.
final class GuestControl {
    /// Marks InterTwin's own events ("ITwn"), so it doesn't mistake them for the trackpad's.
    static let signature: Int64 = 0x4954_776E
    /// Windows counts 120 per wheel notch. This scrolls about three lines of text.
    private static let pointsPerWheelUnit = 0.4
    /// How far to push at the edge, so that reaching for the taskbar doesn't switch computers.
    private static let neededPush: CGFloat = 5
    /// Pushes with a longer break between them don't belong together.
    private static let pushBreak: TimeInterval = 0.25
    private static let doubleClickDistance: CGFloat = 5

    var send: ((Frame) -> Void)?
    /// Brings the pointer of this Mac home first. Returns false if that isn't possible now.
    var makeRoom: (() -> Bool)?
    /// Called when the mouse of the PC goes back to Windows, with the place where it arrives.
    var onReturn: ((PCPosition) -> Void)?
    var onMissingPermission: (() -> Void)?
    var onProblem: ((String) -> Void)? {
        get { files.onProblem }
        set { files.onProblem = newValue }
    }
    var layout = DeskLayout(mac: [], pc: [], places: [:])
    var protectsMenuBar = false

    /// Set while the PC steers the Mac.
    private var pointer: GuestPointer?
    private var keys = GuestKeys(isISOKeyboard: false, layout: nil)
    private var heldButtons: Set<UInt8> = []
    private let files = RemoteFileDrag()
    /// The person brought files along, and Windows is still listing them.
    private var awaitsFiles = false
    private var push: (length: CGFloat, at: TimeInterval) = (0, 0)
    private var lastClick: (button: UInt8, at: TimeInterval, point: CGPoint, count: Int64) = (0, 0, .zero, 0)
    private var userActivity: IOPMAssertionID = 0

    private let source: CGEventSource? = {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.userData = GuestControl.signature
        source?.localEventsSuppressionInterval = 0 // the Mac's own trackpad keeps working at the same time
        return source
    }()

    init() {
        files.press = { [weak self] down in self?.press(0, down: down) }
    }

    /// The list of the files that the person holds.
    func receive(_ offer: RemoteOffer) {
        guard awaitsFiles else { return offer.finish() } // already let go
        awaitsFiles = false
        files.begin(offer) { [weak self] in self?.pointer?.point }
    }

    /// Windows has nothing to offer after all.
    func forgetFiles() { awaitsFiles = false }

    func handle(_ input: PCInput) {
        if case .edge(let position, let push, let withFiles) = input {
            start(at: position, push: push, withFiles: withFiles)
            return
        }
        guard pointer != nil else { return } // was still on its way when the PC got its mouse back
        switch input {
        case .move(let delta): move(by: delta)
        case .button(0, down: false):
            awaitsFiles = false
            files.letGo()
            press(0, down: false)
        case .button(let button, let down): press(button, down: down)
        case .scroll(let dx, let dy): scroll(dx, dy)
        case .key(let code, let extended, down: true, let plain, let typed):
            switch keys.keyDown(code, extended: extended, plain: plain, typed: typed) {
            case .press(let stroke): post(stroke)
            case .type(let text): type(text)
            case nil: break
            }
        case .key(let code, let extended, down: false, _, _):
            if let stroke = keys.keyUp(code, extended: extended) { post(stroke) }
        case .text(let text): type(text)
        case .edge, .moved, .back: break // not for the pointer on the Mac
        }
    }

    /// The PC gets its mouse back, and its pointer continues at that place.
    func giveBack(at position: PCPosition) {
        guard pointer != nil else { return }
        stop()
        send?(.release(position))
    }

    /// Lets go of everything on the Mac.
    func stop() {
        guard pointer != nil else { return }
        awaitsFiles = false
        files.cancel() // before letting go, so nothing is dropped by accident
        for button in heldButtons { press(button, down: false) }
        keys.releaseAll().forEach(post)
        pointer = nil
    }

    /// Both can move the pointer. The PC then continues from the new place.
    func ownPointerMoved(to point: CGPoint) { pointer?.moved(to: point) }

    private func start(at position: PCPosition, push delta: CGVector, withFiles: Bool) {
        guard pointer == nil,
              let new = GuestPointer(layout: layout, position: position, push: delta, protectsMenuBar: protectsMenuBar) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        push = (now - push.at > GuestControl.pushBreak ? 0 : push.length, now)
        push.length += hypot(delta.dx, delta.dy)
        guard push.length >= GuestControl.neededPush else { return }
        push.length = 0

        guard ControlPermission.status == .granted else {
            onMissingPermission?()
            return
        }
        guard makeRoom?() == true else { return }
        awaitsFiles = withFiles
        takeOver(with: new)
        // A sleeping screen should wake up, as it does for the Mac's own mouse.
        IOPMAssertionDeclareUserActivity("InterTwin" as CFString, kIOPMUserActiveLocal, &userActivity)
        postMovement(to: new.point, by: .zero)
    }

    /// The trackpad brought the pointer back to the Mac. The mouse and keyboard of the PC come along,
    /// so there's only one pointer on the desk, and both keyboards type where it is.
    func join(at point: CGPoint) {
        guard pointer == nil, ControlPermission.status == .granted else { return }
        takeOver(with: GuestPointer(at: point, protectsMenuBar: protectsMenuBar))
    }

    private func takeOver(with new: GuestPointer) {
        pointer = new
        keys = GuestKeys(isISOKeyboard: KBGetLayoutType(Int16(LMGetKbdType())) == PhysicalKeyboardLayoutType(kKeyboardISO), layout: .current())
        send?(Frame(.capture))
    }

    private func move(by delta: CGVector) {
        switch pointer?.move(by: delta, in: layout, staysOnMac: !heldButtons.isEmpty || awaitsFiles) {
        case .onMac(let point): postMovement(to: point, by: delta)
        case .backToPC(let position):
            giveBack(at: position)
            onReturn?(position)
        case nil: break
        }
    }

    // MARK: Events for macOS

    private func postMovement(to point: CGPoint, by delta: CGVector) {
        let type: CGEventType, button: CGMouseButton
        if heldButtons.contains(0) { (type, button) = (.leftMouseDragged, .left) }
        else if heldButtons.contains(1) { (type, button) = (.rightMouseDragged, .right) }
        else if heldButtons.contains(2) { (type, button) = (.otherMouseDragged, .center) }
        else { (type, button) = (.mouseMoved, .left) }
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        // Games and 3D programs look at the movement instead of the position.
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.dx.rounded()))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.dy.rounded()))
        post(event)
    }

    private func press(_ button: UInt8, down: Bool) {
        guard let point = pointer?.point else { return }
        if down { heldButtons.insert(button) } else if heldButtons.remove(button) == nil { return }
        if down {
            // macOS expects the sender to count, otherwise a double click is just two clicks.
            let now = ProcessInfo.processInfo.systemUptime
            let belongsTogether = button == lastClick.button && now - lastClick.at <= NSEvent.doubleClickInterval
                && hypot(point.x - lastClick.point.x, point.y - lastClick.point.y) <= GuestControl.doubleClickDistance
            lastClick = (button, now, point, belongsTogether ? lastClick.count + 1 : 1)
        }
        let types: (down: CGEventType, up: CGEventType, button: CGMouseButton) = switch button {
        case 0: (.leftMouseDown, .leftMouseUp, .left)
        case 1: (.rightMouseDown, .rightMouseUp, .right)
        default: (.otherMouseDown, .otherMouseUp, .center)
        }
        let event = CGEvent(mouseEventSource: source, mouseType: down ? types.down : types.up,
                            mouseCursorPosition: point, mouseButton: types.button)
        event?.setIntegerValueField(.mouseEventClickState, value: lastClick.count)
        post(event)
    }

    private func scroll(_ dx: Int16, _ dy: Int16) {
        func points(_ units: Int16) -> Int32 { Int32((Double(units) * GuestControl.pointsPerWheelUnit).rounded()) }
        // Windows counts sideways scrolling in the opposite direction.
        post(CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: points(dy), wheel2: -points(dx), wheel3: 0))
    }

    private func post(_ stroke: GuestKeys.Stroke) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: stroke.keyCode, keyDown: stroke.down)
        event?.setIntegerValueField(.keyboardEventAutorepeat, value: stroke.isRepeat ? 1 : 0)
        event?.flags = stroke.flags
        event?.post(tap: .cghidEventTap)
    }

    private func type(_ text: String) {
        let units = Array(text.utf16)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event?.flags = [] // otherwise a held key could turn the symbol into a shortcut
            event?.post(tap: .cghidEventTap)
        }
    }

    private func post(_ event: CGEvent?) {
        event?.flags = keys.flags // for example Command-click
        event?.post(tap: .cghidEventTap)
    }
}
