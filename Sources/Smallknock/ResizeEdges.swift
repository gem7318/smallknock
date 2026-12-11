import AppKit

/// The pop-up's resize handles: a thin band along every edge, wider at the corners, that shows the resize
/// cursor and turns a drag into a new frame. Everywhere else it lets clicks through to the content.
@MainActor
final class ResizeEdges: NSView {
    var isEnabled: () -> Bool = { false }
    var onDrag: (NSRect) -> Void = { _ in }
    var onEnd: () -> Void = {}
    private(set) var isDragging = false

    private let band: CGFloat = 6
    private let corner: CGFloat = 14
    private var grabbed: NSCursor.FrameResizePosition?
    private var startMouse = NSPoint.zero
    private var startFrame = NSRect.zero

    override var isFlipped: Bool {
        false
    }

    override var mouseDownCanMoveWindow: Bool {
        false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled(), let local = superview.map({ convert(point, from: $0) }), position(at: local) != nil else {
            return nil
        }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isDragging else { return }
        let local = convert(event.locationInWindow, from: nil)
        if isEnabled(), let position = position(at: local) {
            NSCursor.frameResize(position: position, directions: .all).set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with _: NSEvent) {
        if !isDragging {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled(), let window else { return }
        grabbed = position(at: convert(event.locationInWindow, from: nil))
        guard grabbed != nil else { return }
        isDragging = true
        startMouse = NSEvent.mouseLocation
        startFrame = window.frame
    }

    override func mouseDragged(with _: NSEvent) {
        guard isDragging, let grabbed else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - startMouse.x
        let dy = mouse.y - startMouse.y
        var frame = startFrame
        if [.left, .topLeft, .bottomLeft].contains(grabbed) {
            frame.origin.x += dx
            frame.size.width -= dx
        }
        if [.right, .topRight, .bottomRight].contains(grabbed) {
            frame.size.width += dx
        }
        if [.bottom, .bottomLeft, .bottomRight].contains(grabbed) {
            frame.origin.y += dy
            frame.size.height -= dy
        }
        if [.top, .topLeft, .topRight].contains(grabbed) {
            frame.size.height += dy
        }
        onDrag(frame)
    }

    override func mouseUp(with _: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        grabbed = nil
        onEnd()
    }

    /// Which edge or corner a point in this view is on, if any.
    private func position(at point: NSPoint) -> NSCursor.FrameResizePosition? {
        guard bounds.contains(point) else { return nil }
        let left = point.x < band, right = point.x > bounds.maxX - band
        let bottom = point.y < band, top = point.y > bounds.maxY - band
        let nearLeft = point.x < corner, nearRight = point.x > bounds.maxX - corner
        let nearBottom = point.y < corner, nearTop = point.y > bounds.maxY - corner
        switch true {
        case (top || bottom) && nearLeft, (left && nearTop) || (left && nearBottom):
            return nearTop ? .topLeft : .bottomLeft
        case (top || bottom) && nearRight, (right && nearTop) || (right && nearBottom):
            return nearTop ? .topRight : .bottomRight
        case left: return .left
        case right: return .right
        case top: return .top
        case bottom: return .bottom
        default: return nil
        }
    }
}
