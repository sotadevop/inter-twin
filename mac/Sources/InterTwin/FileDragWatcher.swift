import AppKit

/// Notices whether the person is dragging files right now, in Finder or any other app.
///
/// macOS keeps the dragged things on a shared "drag pasteboard". They stay there after the
/// drag, so only a pasteboard that changed since the mouse button went down counts.
final class FileDragWatcher {
    private let pasteboard = NSPasteboard(name: .drag)
    private lazy var countBefore = pasteboard.changeCount

    /// Call it whenever the left button goes down or up.
    func buttonChanged() { countBefore = pasteboard.changeCount }

    /// The files of the current drag. Empty if it's something else, such as text or a window.
    func files() -> [URL] {
        guard pasteboard.changeCount != countBefore else { return [] }
        let found = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return found ?? []
    }
}
