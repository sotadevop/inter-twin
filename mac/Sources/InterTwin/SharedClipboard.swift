import AppKit
import InterTwinCore

/// Gives Windows what was copied here, and the other way round. Nothing is read until the pointer
/// goes to Windows, and what a password manager marks as private is never read at all.
final class SharedClipboard {
    /// Agreed names that password managers use (nspasteboard.org), and what comes from an iPhone.
    private static let privateTypes: Set<NSPasteboard.PasteboardType> = [
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType"),
        .init("com.agilebits.onepassword"), .init("com.apple.is-remote-clipboard"),
    ]

    /// macOS asks before an app may read the clipboard by itself, and a question would freeze the
    /// pointer in the middle of a crossing. So InterTwin only reads once it's always allowed to.
    static var mayRead: Bool {
        guard #available(macOS 15.4, *) else { return true }
        return NSPasteboard.general.accessBehavior == .alwaysAllow
    }

    var offer: ((Clip) -> Void)?
    var isOn = false {
        didSet { if isOn, !oldValue { seen = pasteboard.changeCount } } // only what is copied from now on
    }

    private let pasteboard = NSPasteboard.general
    /// The app that copied something may answer slowly, so the main thread doesn't wait for it.
    private let queue = DispatchQueue(label: "clipboard")
    private lazy var seen = pasteboard.changeCount

    /// The pointer goes to Windows.
    func share() {
        guard isOn, pasteboard.changeCount != seen, SharedClipboard.mayRead else { return }
        seen = pasteboard.changeCount
        queue.async { [weak self, pasteboard] in
            guard let clip = SharedClipboard.read(pasteboard) else { return }
            DispatchQueue.main.async { if self?.isOn == true { self?.offer?(clip) } }
        }
    }

    func put(_ clip: Clip) {
        guard isOn else { return }
        // It's meant for the next paste here, so it doesn't travel on to an iPhone.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        switch clip.kind {
        case .text: pasteboard.setString(String(decoding: clip.contents, as: UTF8.self), forType: .string)
        case .png: pasteboard.setData(clip.contents, forType: .png)
        }
        seen = pasteboard.changeCount // don't send it back
    }

    private static func read(_ pasteboard: NSPasteboard) -> Clip? {
        let types = pasteboard.types ?? []
        guard privateTypes.isDisjoint(with: types), !types.contains(.fileURL) else { return nil }
        if let text = pasteboard.string(forType: .string), !text.isEmpty { return Clip(.text, Data(text.utf8)) }
        if let png = pasteboard.data(forType: .png) { return Clip(.png, png) }
        guard let tiff = pasteboard.data(forType: .tiff),
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        return Clip(.png, png)
    }

    /// Explains what to do, and opens the right page of System Settings.
    static func requestPermission() {
        let alert = NSAlert()
        alert.messageText = "Let InterTwin read what you copy on this Mac?"
        alert.informativeText = """
            Only then can you paste it on Windows. InterTwin reads the clipboard when the pointer goes to Windows, and leaves \
            out what password managers mark as private. A password copied from somewhere else does go along.

            macOS now asks whether InterTwin may paste. Then set InterTwin to "Allow" on the page \"Paste from Other Apps\".
            """
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        _ = NSPasteboard.general.string(forType: .string) // macOS lists the app only after its first try
        if let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard") { NSWorkspace.shared.open(page) }
    }
}
