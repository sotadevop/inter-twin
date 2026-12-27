import AppKit
import InterTwinCore

/// The small window with the address, the status and the pairing code.
final class MainWindow: NSWindow {
    var onConnect: ((String) -> Void)?
    var onDisconnect: (() -> Void)?
    var onConfirm: (() -> Void)?
    var onForget: (() -> Void)?
    var onProtectMenuBar: ((Bool) -> Void)?
    var onShareClipboard: ((Bool) -> Void)?
    var onAllowControl: (() -> Void)?

    enum Mode { case idle, connecting, asking, connected }

    let desk = DeskView()
    private let deskHint = NSTextField(wrappingLabelWithString: "")
    private let address = NSTextField()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let code = NSTextField(labelWithString: "")
    private let main = NSButton(title: "Connect", target: nil, action: nil)
    private let match = NSButton(title: "Codes match", target: nil, action: nil)
    private let forget = NSButton(title: "Forget PC", target: nil, action: nil)
    private let protect = NSButton(checkboxWithTitle: "Protect the menu bar: cross only after a short push", target: nil, action: nil)
    private let share = NSButton(checkboxWithTitle: "Share the clipboard: copy on one computer, paste on the other", target: nil, action: nil)
    private let shareHint = NSTextField(wrappingLabelWithString: "")
    private let control = NSTextField(wrappingLabelWithString: "")
    private let allow = NSButton(title: "Allow...", target: nil, action: nil)
    private var mode = Mode.idle

    init(host: String, isPaired: Bool, protectsMenuBar: Bool, sharesClipboard: Bool) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 440, height: 680),
                   styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        title = "InterTwin"
        appearance = NSAppearance(named: .darkAqua)
        isReleasedWhenClosed = false

        address.stringValue = host
        address.placeholderString = "Address shown on Windows, for example 192.168.1.20"
        code.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
        for (button, action) in [(main, #selector(mainPressed)), (match, #selector(matchPressed)), (forget, #selector(forgetPressed)),
                                 (protect, #selector(protectPressed)), (share, #selector(sharePressed)), (allow, #selector(allowPressed))] {
            button.target = self
            button.action = action
        }
        main.keyEquivalent = "\r"
        protect.state = protectsMenuBar ? .on : .off
        share.state = sharesClipboard ? .on : .off

        let buttons = NSStackView(views: [main, match, forget])
        let stack = NSStackView(views: [NSTextField(labelWithString: "Windows address"), address, status, code, buttons, desk, deskHint, protect, share, shareHint, control, allow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        contentView = stack
        deskHint.textColor = .secondaryLabelColor
        deskHint.widthAnchor.constraint(equalToConstant: 392).isActive = true
        shareHint.textColor = .secondaryLabelColor
        shareHint.widthAnchor.constraint(equalToConstant: 392).isActive = true
        control.textColor = .secondaryLabelColor
        control.widthAnchor.constraint(equalToConstant: 392).isActive = true
        address.widthAnchor.constraint(equalToConstant: 392).isActive = true
        status.widthAnchor.constraint(equalToConstant: 392).isActive = true

        show(.idle, isPaired ? "Not connected." : "Not paired yet. Click \"Pair a Mac\" on Windows, then Connect here.",
             isPaired: isPaired)
        show(nil)
        showPermissions()
        center()
    }

    /// Says what macOS lets InterTwin do.
    func showPermissions() {
        shareHint.stringValue = "What you copy here can't be pasted on Windows yet. In System Settings > Privacy & Security > "
            + "Paste from Other Apps, set InterTwin to \"Allow\"."
        shareHint.isHidden = share.state == .off || SharedClipboard.mayRead
        switch ControlPermission.status {
        case .granted: control.stringValue = "The mouse and keyboard on Windows can steer this Mac too."
        case .needsApp: control.stringValue = "To steer this Mac from Windows too, start InterTwin as an app. See the README."
        case .limited: control.stringValue = "The mouse on Windows can't steer this Mac yet: InterTwin is only allowed for chosen apps, but it needs all of them."
        case .missing: control.stringValue = "The mouse on Windows can't steer this Mac yet, because macOS needs your permission."
        }
        allow.isHidden = ![.missing, .limited].contains(ControlPermission.status)
    }

    func show(_ mode: Mode, _ text: String, code newCode: String? = nil, isPaired: Bool) {
        self.mode = mode
        status.stringValue = text
        code.stringValue = newCode.map { "\($0.prefix(3)) \($0.suffix(3))" } ?? ""
        code.isHidden = newCode == nil
        match.isHidden = mode != .asking
        main.title = mode == .idle ? "Connect" : (mode == .connected ? "Disconnect" : "Cancel")
        address.isEnabled = mode == .idle
        forget.isHidden = mode != .idle || !isPaired
    }

    func show(_ layout: DeskLayout?) {
        desk.layout = layout
        deskHint.stringValue = layout?.unreachable.isEmpty == false
            ? "The red screen isn't connected to the Mac. Move it next to another screen."
            : "Drag the purple Windows screens to where they stand on your desk."
        deskHint.isHidden = layout == nil
    }

    @objc private func mainPressed() {
        guard mode == .idle else {
            onDisconnect?()
            return
        }
        let host = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !host.isEmpty { onConnect?(host) }
    }

    @objc private func allowPressed() { onAllowControl?() }
    @objc private func matchPressed() { onConfirm?() }
    @objc private func forgetPressed() { onForget?() }
    @objc private func sharePressed() {
        onShareClipboard?(share.state == .on)
        showPermissions()
    }
    @objc private func protectPressed() { onProtectMenuBar?(protect.state == .on) }
}
