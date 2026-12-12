import Foundation

/// Uses the whole saved panel to find its display, including a top-left point on a screen edge.
/// Clamps the full frame when a display changes size or disappears, keeping it just inside the edges.
enum PanelPlacement {
    /// The pop-up never sits flush against a screen edge or the menu bar: it stays this far inside, the
    /// same gap the menu bar list keeps.
    static let edgeMargin: CGFloat = 4

    static func frame(size: CGSize, topLeft: CGPoint?, screens: [CGRect], fallback: CGRect) -> CGRect {
        let saved = topLeft.map { CGRect(x: $0.x, y: $0.y - size.height, width: size.width, height: size.height) }
        let area: CGRect = if let saved, let home = screens.max(by: { overlap(saved, $0) < overlap(saved, $1) }), overlap(saved, home) > 0 {
            home
        } else {
            fallback
        }
        let hasSavedScreen = saved.map { overlap($0, area) > 0 } ?? false
        let inside = insideEdges(area)
        let width = min(size.width, inside.width)
        let height = min(size.height, inside.height)
        // With nowhere saved it opens in the top right corner, the edge margin in from each side.
        let preferred = hasSavedScreen ? topLeft! : CGPoint(x: inside.maxX - width, y: inside.maxY)
        return CGRect(
            x: min(max(preferred.x, inside.minX), inside.maxX - width),
            y: min(max(preferred.y - height, inside.minY), inside.maxY - height),
            width: width, height: height
        )
    }

    static let minSize = CGSize(width: 320, height: 120)
    static let maxWidth: CGFloat = 960

    /// A width dragged from the side edges, held between the pop-up's smallest and widest and on its screen.
    /// The edge not being dragged stays where it was. The top and the height never change: the height fits
    /// the content, so any vertical part of the proposal is ignored.
    static func resized(_ proposed: CGRect, from current: CGRect, within visible: CGRect) -> CGRect {
        let screen = insideEdges(visible)
        let width = min(max(proposed.width, minSize.width), min(maxWidth, screen.width))
        let height = min(current.height, screen.height)
        let movesLeft = abs(proposed.minX - current.minX) > abs(proposed.maxX - current.maxX)
        let x = min(max(movesLeft ? current.maxX - width : current.minX, screen.minX), screen.maxX - width)
        let y = min(max(current.maxY - height, screen.minY), screen.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Hangs the menu bar list under its icon. macOS parks an icon it has no room for off screen, so the list
    /// then opens at the top right, where the menu bar extras sit, not in the corner nearest the parked icon.
    static func listFrame(size: CGSize, icon: CGRect?, screens: [CGRect], area: CGRect, gap: CGFloat) -> CGRect {
        let width = min(size.width, area.width - gap * 2)
        let height = min(size.height, area.height - gap * 2)
        let shown = icon.flatMap { icon in screens.contains { $0.intersects(icon) } ? icon : nil }
        let anchor = shown ?? CGRect(x: area.maxX, y: area.maxY, width: 0, height: 0)
        let x = min(anchor.minX, area.maxX - width - gap)
        return CGRect(
            x: max(x, area.minX + gap),
            y: max(area.minY + gap, anchor.minY - height - gap),
            width: width, height: height
        )
    }

    private static func insideEdges(_ area: CGRect) -> CGRect {
        area.insetBy(dx: edgeMargin, dy: edgeMargin)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }
}
