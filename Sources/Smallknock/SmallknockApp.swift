import AppKit
import Carbon.HIToolbox
import SwiftUI

@main
struct SmallknockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings {
            SettingsView(store: delegate.store)
        }
        .defaultSize(width: 680, height: 600)
    }
}

/// The menu bar mark: a door knocker, outlined when nothing is open, with its ring solid and the count cut
/// out of it when something is. Silenced, it is the outline struck through with no count, so nothing draws
/// the eye on a shared screen.
private enum MenuBarIcon {
    static func image(count: Int, silenced: Bool) -> NSImage {
        let shown = silenced ? 0 : count
        let label = "\(min(shown, 99))"
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSColor.black.set()
            // The backplate behind the ring, as on the app icon. The ring is cut clear of it, so it reads as
            // hanging in front.
            NSBezierPath(ovalIn: NSRect(x: 5.4, y: 10.6, width: 7.2, height: 7.2)).fill()
            let ring = NSBezierPath(ovalIn: NSRect(x: 2.8, y: 0.8, width: 12.4, height: 12.4))
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            ring.lineWidth = shown > 0 ? 1.6 : 3.4
            ring.stroke()
            ring.fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            if shown > 0 {
                ring.fill()
                cutOut(label, center: NSPoint(x: rect.midX, y: 7))
            } else {
                ring.lineWidth = 1.6
                ring.stroke()
            }
            if silenced {
                strike(rect)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func cutOut(_ label: String, center: NSPoint) {
        let text = NSAttributedString(string: label, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: label.count > 1 ? 8.5 : 10.5, weight: .bold),
            .foregroundColor: NSColor.black,
        ])
        let bounds = text.size()
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        text.draw(at: NSPoint(x: center.x - bounds.width / 2, y: center.y - bounds.height / 2))
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }

    private static func strike(_ rect: NSRect) {
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 2, y: 17))
        line.line(to: NSPoint(x: rect.width - 2, y: 1))
        line.lineCapStyle = .round
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        line.lineWidth = 3.6
        line.stroke()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        line.lineWidth = 1.5
        line.stroke()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = AskStore()
    private var panel: QuestionPanelController?
    private var menuBar: MenuBarController?
    private var hotKeys: HotKeys?
    private var modifierHints: ModifierHintMonitor?
    private var server: SocketServer?

    func applicationDidFinishLaunching(_: Notification) {
        if SocketServer.isAlreadyRunning() {
            NSApplication.shared.terminate(nil)
            return
        }
        let panel = QuestionPanelController(store: store)
        let hotKeys = HotKeys(store: store)
        let modifierHints = ModifierHintMonitor(store: store)
        let menuBar = MenuBarController(store: store)
        self.panel = panel
        self.menuBar = menuBar
        self.hotKeys = hotKeys
        self.modifierHints = modifierHints
        store.onChange = {
            panel.refresh()
            menuBar.refreshIcon()
            menuBar.refreshWidth()
            hotKeys.sync()
            modifierHints.sync()
        }
        store.requestKeyFocus = { panel.takeKeyboard() }
        store.releaseKeyFocus = { panel.returnKeyboard() }
        store.requestListKeyFocus = { menuBar.takeKeyboard() }
        store.releaseListKeyFocus = { menuBar.returnKeyboard() }
        let store = store
        if let front = NSWorkspace.shared.frontmostApplication, front.activationPolicy == .regular {
            store.frontmostApp = front.bundleIdentifier
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            // Our own Settings window and background agents say nothing about where you are working.
            guard app?.activationPolicy == .regular, bundleID != Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated { store.frontmostApp = bundleID }
        }
        let server = SocketServer(
            onMessage: { json, connection in
                let event = HookEvent(json: json)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let event {
                            store.handle(event, connection: connection)
                        }
                    }
                }
                if json["ctl"] != nil {
                    let request = ControlRequest(json: json)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { store.control(request.json, connection: connection) }
                    }
                }
            },
            onClose: { connection in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { store.connectionClosed(connection) }
                }
            }
        )
        guard server.start() else {
            NSApplication.shared.terminate(nil)
            return
        }
        self.server = server
    }
}

/// A shell control request crossing to the main thread; it only holds JSON values.
private struct ControlRequest: @unchecked Sendable {
    let json: [String: Any]
}

private final class FloatingPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool {
        true
    }

    override func cancelOperation(_: Any?) {
        onCancel?()
    }
}

extension NSView {
    /// Rounds a borderless window's content to the glass's corners. Without it, once the window is key,
    /// macOS draws its active shadow and rim from the square frame, which shows past the rounded corners.
    func roundsWindowCorners() {
        wantsLayer = true
        layer?.cornerRadius = Look.panelRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }
}

/// The status item and the list that hangs from it. This is ours rather than SwiftUI's MenuBarExtra, whose
/// window kept its old height after questions cleared and which cannot be opened or closed from code.
@MainActor
final class MenuBarController: NSObject {
    private let store: AskStore
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel: FloatingPanel
    private var monitors: [Any] = []
    private var contentHeight: CGFloat = 240
    private var shownIcon: (count: Int, silenced: Bool, until: Date?)?
    private let gap: CGFloat = 4

    init(store: AskStore) {
        self.store = store
        panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: Look.width, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        super.init()
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.onCancel = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: MenuContent(store: store) { [weak self] height in
            self?.setHeight(height)
        })
        host.roundsWindowCorners()
        panel.contentView = host
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        store.toggleList = { [weak self] in self?.toggle() }
        store.closeList = { [weak self] in self?.close(returningKeyboard: false) }
        refreshIcon()
    }

    func refreshIcon() {
        let count = store.openAsks.count
        guard shownIcon?.count != count || shownIcon?.silenced != store.silenced
            || shownIcon?.until != store.silencedUntil else { return }
        shownIcon = (count, store.silenced, store.silencedUntil)
        statusItem.button?.image = MenuBarIcon.image(count: count, silenced: store.silenced)
        let silencedLabel = store.silencedUntil.map {
            "SmallKnock silenced until \($0.formatted(date: .omitted, time: .shortened))"
        } ?? "SmallKnock silenced"
        let label = store.silenced ? silencedLabel : count == 1 ? "1 open question" : "\(count) open questions"
        statusItem.button?.setAccessibilityLabel(label)
        statusItem.button?.toolTip = store.silenced ? silencedLabel : nil
    }

    func refreshWidth() {
        if panel.isVisible, panel.frame.width != store.panelWidth {
            place()
        }
    }

    func takeKeyboard() {
        panel.makeKey()
    }

    func returnKeyboard() {
        guard panel.isKeyWindow else { return }
        panel.resignKey()
        NSWorkspace.shared.frontmostApplication?.activate()
    }

    @objc private func toggle() {
        if panel.isVisible {
            close()
        } else {
            open()
        }
    }

    /// Shown clear for a moment, so the list lays out and measures itself before anyone sees it.
    private func open() {
        store.refreshHookHealth()
        store.setListOpen(true)
        panel.alphaValue = 0
        place()
        panel.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)
        DispatchQueue.main.async { [panel] in
            // Opening is for reading the list, so no reply field starts out focused.
            panel.makeFirstResponder(nil)
            panel.alphaValue = 1
        }
        let close: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: close) {
            monitors.append(outside)
        }
        if let inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            let window = event.window
            MainActor.assumeIsolated {
                guard let self, window !== self.panel, window !== self.statusItem.button?.window else { return }
                self.close(returningKeyboard: false)
            }
            return event
        }) {
            monitors.append(inside)
        }
    }

    private func close(returningKeyboard: Bool = true) {
        guard panel.isVisible else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        store.setListOpen(false)
        if returningKeyboard {
            NSWorkspace.shared.frontmostApplication?.activate()
        }
    }

    private func setHeight(_ height: CGFloat) {
        guard height > 0 else { return }
        contentHeight = height
        place()
    }

    /// Hangs under the icon and stays on screen, whatever height the list has just become.
    private func place() {
        guard let area = (statusItem.button?.window?.screen ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrame(PanelPlacement.listFrame(
            size: CGSize(width: store.panelWidth, height: contentHeight), icon: statusItem.button?.window?.frame,
            screens: NSScreen.screens.map(\.frame), area: area, gap: gap
        ), display: true)
        panel.invalidateShadow()
    }
}

/// A panel that floats over everything, including full screen spaces, and never takes focus from
/// what you are doing until you click into it. Drag it anywhere, or its edges to a size once it is open
/// into a card, and it keeps that.
@MainActor
final class QuestionPanelController {
    private let store: AskStore
    private let panel: FloatingPanel
    private let edges = ResizeEdges()
    private var contentHeight: CGFloat = 1
    /// Set while the frame is ours to change, so only the user's drags are remembered.
    private var isPlacing = false

    init(store: AskStore) {
        self.store = store
        panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: Look.width, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.onCancel = { [weak self] in self?.returnKeyboard() }
        let host = NSHostingView(rootView: PanelContent(store: store) { [weak self] height in
            self?.setHeight(height)
        })
        // The frame is always set here, never by the content's size, so a drag has something to change.
        host.sizingOptions = []
        // The window is never .resizable: macOS draws a square frame around a resizable window, even a
        // borderless one, which showed past the rounded corners. ResizeEdges runs the drag instead.
        let container = NSView()
        container.roundsWindowCorners()
        host.autoresizingMask = [.width, .height]
        edges.autoresizingMask = [.width, .height]
        container.addSubview(host)
        container.addSubview(edges)
        panel.contentView = container
        edges.isEnabled = { [weak store] in store?.panelExpanded == true }
        edges.onDrag = { [weak self] frame in self?.userResized(to: frame) }
        edges.onEnd = { [weak self] in self?.userFinishedResizing() }
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.userMoved() }
        }
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.setHeight(self.contentHeight)
            }
        }
    }

    private func userMoved() {
        guard !isPlacing, panel.isVisible, !edges.isDragging else { return }
        store.rememberPanelTopLeft(CGPoint(x: panel.frame.minX, y: panel.frame.maxY))
    }

    /// Only an open card resizes. The content follows the drag, and the width you let go of is kept.
    private func userResized(to proposed: NSRect) {
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? proposed
        let frame = PanelPlacement.resized(proposed, from: panel.frame, within: screen)
        isPlacing = true
        panel.setFrame(frame, display: true)
        isPlacing = false
        panel.invalidateShadow()
        store.setPanelWidth(frame.width)
    }

    private func userFinishedResizing() {
        store.rememberPanelTopLeft(CGPoint(x: panel.frame.minX, y: panel.frame.maxY))
        setHeight(contentHeight)
    }

    /// Shows and hides the panel. It fades in rather than appearing, unless motion is reduced.
    func refresh() {
        if panel.isVisible, panel.frame.width != store.panelWidth || !store.hasPanelPlacement {
            setHeight(contentHeight)
        }
        if store.panelAsks.isEmpty {
            // The last question went while the card had the keyboard: give it back to the app in front.
            returnKeyboard()
            panel.orderOut(nil)
        } else if !panel.isVisible {
            store.refreshHookHealth()
            let fades = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            panel.alphaValue = fades ? 0 : 1
            panel.orderFrontRegardless()
            if fades {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.22
                    panel.animator().alphaValue = 1
                }
            }
        }
    }

    /// Typing needs the keyboard. The panel takes it without activating the app, so the app you were in
    /// stays in front and gets the keyboard back afterwards.
    func takeKeyboard() {
        panel.makeKey()
    }

    func returnKeyboard() {
        guard panel.isKeyWindow else { return }
        panel.resignKey()
        NSWorkspace.shared.frontmostApplication?.activate()
    }

    /// Sizes the panel to its content, where you last left it if that is still on a screen, otherwise at
    /// the top right.
    private func setHeight(_ height: CGFloat) {
        guard height > 0, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        contentHeight = height
        // While an edge is being dragged the frame is the user's; it settles when they let go.
        guard !edges.isDragging else { return }
        let frame = PanelPlacement.frame(
            size: CGSize(width: store.panelWidth, height: height), topLeft: store.panelTopLeft,
            screens: NSScreen.screens.map(\.visibleFrame), fallback: screen.visibleFrame
        )
        isPlacing = true
        panel.setFrame(frame, display: true)
        isPlacing = false
        // The shadow follows the rounded shape, not the last frame's rectangle.
        panel.invalidateShadow()
    }
}
