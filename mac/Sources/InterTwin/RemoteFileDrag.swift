import AppKit
import Carbon.HIToolbox
import InterTwinCore
import UniformTypeIdentifiers

/// Continues a drag from Windows as a real Mac drag, so that Finder highlights folders and takes the
/// files as usual.
///
/// macOS only starts a drag from a pressed mouse button in one of the app's own windows. So a tiny,
/// invisible window appears under the pointer, and the button is pressed on it.
final class RemoteFileDrag: NSObject {
    private static let side: CGFloat = 24
    /// How often to press again if the click doesn't arrive, and how long to wait for each.
    private static let attempts = 5
    private static let patience: TimeInterval = 0.2

    var onProblem: ((String) -> Void)?
    /// Presses or lets go of the button that the PC holds.
    var press: ((_ down: Bool) -> Void)?

    private let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private var waiting: RemoteOffer?
    /// The person let go before the drag could start.
    private var isLetGo = false
    private var current: Delivery?
    private var earlier: [Delivery] = []

    override init() {
        super.init()
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.draggingWindow)) - 1)
        window.isOpaque = false
        window.backgroundColor = NSColor.black.withAlphaComponent(0.01) // fully clear windows let clicks through
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let handle = HandleView()
        handle.onPress = { [weak self] event, view in self?.start(with: event, in: view) }
        window.contentView = handle
    }

    /// - Parameter pointer: where the pointer is now, asked again before each attempt
    func begin(_ offer: RemoteOffer, at pointer: @escaping () -> CGPoint?) {
        if offer.skipped > 0 { onProblem?("\(offer.skipped) file(s) left out: a Mac can't store their names.") }
        guard !offer.top.isEmpty else {
            offer.finish()
            return
        }
        // A drop that never asked for its files won't do it any more.
        earlier.removeAll { $0.finishIfUnused() }
        waiting = offer
        isLetGo = false
        attempt(1, at: pointer)
    }

    /// Without this, another attempt would press a button that nobody holds.
    func letGo() { isLetGo = true }

    /// For when the link ends, or the PC takes its mouse back. The button is let go after this.
    func cancel() {
        waiting?.finish()
        waiting = nil
        window.orderOut(nil)
        guard let current else { return }
        current.isCancelled = true // even if macOS still drops something, no file is written
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .combinedSessionState), virtualKey: CGKeyCode(kVK_Escape), keyDown: down)
            event?.setIntegerValueField(.eventSourceUserData, value: GuestControl.signature)
            event?.post(tap: .cghidEventTap)
        }
    }

    private func attempt(_ number: Int, at pointer: @escaping () -> CGPoint?) {
        guard waiting != nil, let point = pointer() else { return }
        guard number <= RemoteFileDrag.attempts, !isLetGo else {
            waiting?.finish()
            waiting = nil
            window.orderOut(nil)
            if !isLetGo { onProblem?("macOS didn't start the drag. Try it again.") }
            return
        }
        // Cocoa counts from the bottom of the first screen, and events from its top.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        window.ignoresMouseEvents = false
        window.setFrameOrigin(NSPoint(x: point.x - RemoteFileDrag.side / 2, y: top - point.y - RemoteFileDrag.side / 2))
        window.orderFrontRegardless()
        // Never press on anything else: that would be a click in whatever app is there.
        let isOnTop = NSWindow.windowNumber(at: NSPoint(x: point.x, y: top - point.y), belowWindowWithWindowNumber: 0) == window.windowNumber
        if isOnTop { press?(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + RemoteFileDrag.patience) { [weak self] in
            guard let self, self.waiting != nil else { return }
            if isOnTop { self.press?(false) }
            self.attempt(number + 1, at: pointer)
        }
    }

    private func start(with event: NSEvent, in view: NSView) {
        guard let offer = waiting else { return }
        waiting = nil
        let delivery = Delivery(offer) { [weak self] text in self?.onProblem?(text) }
        current = delivery
        let frame = NSRect(x: view.bounds.midX - 16, y: view.bounds.midY - 16, width: 32, height: 32)
        let items = offer.top.enumerated().map { place, item in
            let type = item.isFolder ? UTType.folder : UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
            let promise = NSFilePromiseProvider(fileType: type.identifier, delegate: delivery)
            promise.userInfo = place
            let dragged = NSDraggingItem(pasteboardWriter: promise)
            dragged.setDraggingFrame(frame, contents: NSWorkspace.shared.icon(for: type))
            return dragged
        }
        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false // it would fly to an invisible window
    }
}

extension RemoteFileDrag: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        window.ignoresMouseEvents = true // it must not be in the way of a drop right here
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        window.orderOut(nil)
        guard let delivery = current else { return }
        current = nil
        if operation.isEmpty { delivery.offer.finish() } else { earlier.append(delivery) }
    }
}

/// Writes the files of one drag to where they were dropped.
private final class Delivery: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable { // changes only behind the lock
    let offer: RemoteOffer
    private let top: [RemoteOffer.Item]
    private let report: (String) -> Void
    private let lock = NSLock()
    private var cancelled = false
    private var started = 0
    private var done = 0
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init(_ offer: RemoteOffer, report: @escaping (String) -> Void) {
        self.offer = offer
        self.report = report
        top = offer.top
    }

    var isCancelled: Bool {
        get { lock.withLock { cancelled } }
        set { lock.withLock { cancelled = newValue } }
    }

    /// - Returns: true if there's nothing left to do
    func finishIfUnused() -> Bool {
        let (started, done) = lock.withLock { (self.started, self.done) }
        if started == 0 { offer.finish() }
        return started == done
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { queue }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        item(of: provider).name
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        let item = item(of: provider)
        let isAllowed = lock.withLock {
            if !cancelled { started += 1 }
            return !cancelled
        }
        guard isAllowed else { return completionHandler(CocoaError(.userCancelled)) }
        do {
            try offer.write(item, to: url)
            completionHandler(nil)
        } catch {
            let text = "\"\(item.name)\" wasn't copied: \(error.localizedDescription)"
            DispatchQueue.main.async { [report] in report(text) }
            completionHandler(error)
        }
        let isLast = lock.withLock {
            done += 1
            return done == top.count
        }
        if isLast { offer.finish() }
    }

    private func item(of provider: NSFilePromiseProvider) -> RemoteOffer.Item { top[provider.userInfo as? Int ?? 0] }
}

private final class HandleView: NSView {
    var onPress: ((NSEvent, NSView) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress?(event, self) }
}
