import AppKit
import InterTwinCore

/// A small map of the desk. The Windows screens can be dragged to where they really stand.
final class DeskView: NSView {
    /// Called with the new layout after a screen was dropped.
    var onChange: ((DeskLayout) -> Void)?

    var layout: DeskLayout? {
        didSet {
            dragged = nil
            needsDisplay = true
        }
    }

    private var dragged: (id: String, frame: CGRect, grip: CGPoint)?
    /// Stays the same during a drag, so the map doesn't move under the pointer.
    private var map = (scale: CGFloat(1), origin: CGPoint.zero)

    // y grows downwards, like on the desk.
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 392, height: 220) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.09, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        guard let layout, layout.screens.contains(where: { !$0.isMac }) else {
            draw("Connect to arrange your screens.", in: bounds, color: .secondaryLabelColor)
            return
        }
        if dragged == nil { fit(layout) }

        let unreachable = layout.unreachable
        for screen in layout.screens where screen.id != dragged?.id {
            draw(screen, at: screen.frame, isLost: unreachable.contains(screen.id))
        }
        if let dragged, let screen = layout.screens.first(where: { $0.id == dragged.id }) {
            draw(screen, at: dragged.frame, isLost: false)
        }
    }

    private func draw(_ screen: DeskScreen, at frame: CGRect, isLost: Bool) {
        let rect = toView(frame).insetBy(dx: 1.5, dy: 1.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        let color: NSColor = isLost ? .systemRed : (screen.isMac ? .systemGray : .systemPurple)
        color.withAlphaComponent(0.45).setFill()
        path.fill()
        color.setStroke()
        path.stroke()
        draw(screen.label, in: rect, color: .labelColor)
    }

    private func draw(_ text: String, in rect: CGRect, color: NSColor) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: color, .paragraphStyle: style,
        ]
        let height = (text as NSString).size(withAttributes: attributes).height
        (text as NSString).draw(in: CGRect(x: rect.minX + 2, y: rect.midY - height / 2, width: rect.width - 4, height: height),
                                withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) {
        let point = toDesk(convert(event.locationInWindow, from: nil))
        guard let screen = layout?.screens.last(where: { !$0.isMac && $0.frame.contains(point) }) else { return }
        dragged = (screen.id, screen.frame, CGPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip = dragged?.grip else { return }
        let point = toDesk(convert(event.locationInWindow, from: nil))
        dragged?.frame.origin = CGPoint(x: point.x - grip.x, y: point.y - grip.y)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let dropped = dragged, var changed = layout else { return }
        changed.place(dropped.id, at: dropped.frame.origin)
        layout = changed
        onChange?(changed)
    }

    /// Chooses the scale so that all screens fit, with some room to drag them around.
    private func fit(_ layout: DeskLayout) {
        let all = layout.screens.dropFirst().reduce(layout.screens[0].frame) { $0.union($1.frame) }
        let scale = min(bounds.width / (all.width * 1.5), bounds.height / (all.height * 1.3))
        map = (scale, CGPoint(x: all.midX - bounds.width / 2 / scale, y: all.midY - bounds.height / 2 / scale))
    }

    private func toView(_ rect: CGRect) -> CGRect {
        CGRect(x: (rect.minX - map.origin.x) * map.scale, y: (rect.minY - map.origin.y) * map.scale,
               width: rect.width * map.scale, height: rect.height * map.scale)
    }

    private func toDesk(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / map.scale + map.origin.x, y: point.y / map.scale + map.origin.y)
    }
}
