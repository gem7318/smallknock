import AppKit

/// The pop-up's resize handles: a thin band along the left and right edges that shows the horizontal resize
/// cursor and turns a drag into a new width. The height is never dragged; it fits the content. Everywhere
/// else this view lets clicks through.
@MainActor
final class ResizeEdges: NSView {
    var isEnabled: () -> Bool = { false }
    var onDrag: (NSRect) -> Void = { _ in }
    var onEnd: () -> Void = {}
    private(set) var isDragging = false

    private let band: CGFloat = 6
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
        var frame = startFrame
        if grabbed == .left {
            frame.origin.x += dx
            frame.size.width -= dx
        } else {
            frame.size.width += dx
        }
        onDrag(frame)
    }

    override func mouseUp(with _: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        grabbed = nil
        onEnd()
    }

    /// Which side edge a point in this view is on, if any.
    private func position(at point: NSPoint) -> NSCursor.FrameResizePosition? {
        guard bounds.contains(point) else { return nil }
        if point.x < band {
            return .left
        }
        if point.x > bounds.maxX - band {
            return .right
        }
        return nil
    }
}
