import Foundation
import ServiceManagement
@testable import Smallknock
import Testing

struct PanelPlacementTests {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func keepsEveryPlacementJustInsideTheScreenEdges() {
        let size = CGSize(width: 400, height: 300)
        let margin = PanelPlacement.edgeMargin
        let inside = screen.insetBy(dx: margin, dy: margin)
        // Saved flush against each corner: held the margin inside.
        for point in [CGPoint(x: 0, y: 900), CGPoint(x: 1040, y: 900), CGPoint(x: 0, y: 300), CGPoint(x: 1040, y: 300)] {
            let frame = PanelPlacement.frame(size: size, topLeft: point, screens: [screen], fallback: screen)
            #expect(inside.contains(frame))
            #expect(frame.minX == min(max(point.x, inside.minX), inside.maxX - size.width))
            #expect(frame.maxY == min(max(point.y, inside.minY + size.height), inside.maxY))
        }
        // Anywhere already inside the margin stays exactly where it was put.
        let away = PanelPlacement.frame(size: size, topLeft: CGPoint(x: 200, y: 700), screens: [screen], fallback: screen)
        #expect(away.minX == 200)
        #expect(away.maxY == 700)
    }

    @Test func opensTheEdgeMarginInFromTheTopRightWhenNothingIsSaved() {
        let frame = PanelPlacement.frame(size: CGSize(width: 400, height: 300), topLeft: nil, screens: [screen], fallback: screen)
        #expect(frame.maxX == screen.maxX - PanelPlacement.edgeMargin)
        #expect(frame.maxY == screen.maxY - PanelPlacement.edgeMargin)
    }

    @Test func keepsSavedSecondaryDisplayAndClampsResize() {
        let second = CGRect(x: -1280, y: 200, width: 1280, height: 800)
        let frame = PanelPlacement.frame(
            size: CGSize(width: 500, height: 700), topLeft: CGPoint(x: -400, y: 980),
            screens: [screen, second], fallback: screen
        )
        #expect(second.contains(frame))
        #expect(frame.minX == -500 - PanelPlacement.edgeMargin)
        #expect(frame.maxY == 980)
    }

    @Test func edgeDragHoldsWidthLimitsAndKeepsTheOppositeEdge() {
        let current = CGRect(x: 600, y: 300, width: 500, height: 400)
        // Left edge dragged far left: capped at 960 wide, the right edge stays put.
        let wide = PanelPlacement.resized(CGRect(x: 0, y: 300, width: 1100, height: 400), from: current, within: screen)
        #expect(wide.width == PanelPlacement.maxWidth)
        #expect(wide.maxX == current.maxX)
        // Right edge dragged far left: held at the narrowest, the left edge stays put.
        let narrow = PanelPlacement.resized(CGRect(x: 600, y: 300, width: 100, height: 400), from: current, within: screen)
        #expect(narrow.width == PanelPlacement.minSize.width)
        #expect(narrow.minX == current.minX)
    }

    @Test func verticalOnlyDragLeavesHeightAndTopUnchanged() {
        let current = CGRect(x: 600, y: 300, width: 500, height: 400)
        let shorter = PanelPlacement.resized(CGRect(x: 600, y: 650, width: 500, height: 50), from: current, within: screen)
        #expect(shorter == current)
        let taller = PanelPlacement.resized(CGRect(x: 600, y: -500, width: 500, height: 1200), from: current, within: screen)
        #expect(taller == current)
    }

    @Test func widthDragKeepsTheTopAndStaysOnScreen() {
        let current = CGRect(x: 600, y: 300, width: 500, height: 400)
        let wider = PanelPlacement.resized(CGRect(x: 600, y: 300, width: 700, height: 400), from: current, within: screen)
        #expect(wider.maxY == current.maxY)
        #expect(wider.height == current.height)
        #expect(screen.insetBy(dx: PanelPlacement.edgeMargin, dy: PanelPlacement.edgeMargin).contains(wider))
    }

    @Test func disconnectedDisplayFallsBackAndOversizedFrameFits() {
        let frame = PanelPlacement.frame(
            size: CGSize(width: 2000, height: 1200), topLeft: CGPoint(x: -4000, y: 2000),
            screens: [screen], fallback: screen
        )
        #expect(frame == screen.insetBy(dx: PanelPlacement.edgeMargin, dy: PanelPlacement.edgeMargin))
    }

    @Test func listHangsUnderShownIconAndOpensTopRightWhenHidden() {
        let full = CGRect(x: 0, y: 0, width: 1440, height: 930)
        let size = CGSize(width: 400, height: 300)
        let under = PanelPlacement.listFrame(
            size: size, icon: CGRect(x: 900, y: 906, width: 36, height: 24), screens: [full], area: screen, gap: 4
        )
        #expect(under == CGRect(x: 900, y: 602, width: 400, height: 300))
        // Where macOS parked a SmallKnock icon it had no room for, just past the bottom-left corner.
        for icon in [CGRect(x: -1, y: -28, width: 36, height: 24), nil] {
            let hidden = PanelPlacement.listFrame(size: size, icon: icon, screens: [full], area: screen, gap: 4)
            #expect(hidden == CGRect(x: 1036, y: 596, width: 400, height: 300))
        }
    }
}

struct ShortcutDisplayTests {
    @Test func showsEffectiveFallbackAndSharedRegistration() {
        #expect(ShortcutDisplay.resolve(
            choices: ["⌃N", "⌃⌥N"], active: true, taken: ["⌃N"], shared: []
        ) == ShortcutDisplay(label: "⌃⌥N", status: .registered))
        #expect(ShortcutDisplay.resolve(
            choices: ["⌃N", "⌃⌥N"], active: true, taken: ["⌃N"], shared: ["⌃⌥N"]
        ) == ShortcutDisplay(label: "⌃⌥N", status: .shared))
    }

    @Test func unavailableHasNoKeyAndInactiveDoesNotClaimRegistration() {
        #expect(ShortcutDisplay.resolve(
            choices: ["⌃N", "⌃⌥N"], active: true, taken: ["⌃N", "⌃⌥N"], shared: []
        ) == ShortcutDisplay(label: nil, status: .unavailable))
        #expect(ShortcutDisplay.resolve(
            choices: ["⌃N", "⌃⌥N"], active: false, taken: ["⌃N"], shared: []
        ) == ShortcutDisplay(label: "⌃N", status: .inactive))
    }
}

@MainActor struct LoginItemTests {
    @Test func pendingApprovalStaysRequestedAndRefreshesOnReturn() {
        var systemStatus = LoginItemStatus.disabled
        var openedSettings = false
        let controller = LoginItemController(
            readStatus: { systemStatus }, register: { systemStatus = .requiresApproval },
            unregister: { systemStatus = .disabled }, openSettings: { openedSettings = true }
        )
        controller.setEnabled(true)
        #expect(controller.status == .requiresApproval)
        #expect(controller.isRequested)
        #expect(controller.errorMessage == nil)
        controller.openSystemSettings()
        #expect(openedSettings)
        systemStatus = .enabled
        controller.refresh()
        #expect(controller.status == .enabled)
        controller.setEnabled(false)
        #expect(!controller.isRequested)
    }

    @Test func registrationFailureExplainsAndKeepsActualState() {
        let controller = LoginItemController(
            readStatus: { .disabled }, register: { throw CocoaError(.fileWriteNoPermission) }, unregister: {}, openSettings: {}
        )
        controller.setEnabled(true)
        #expect(controller.status == .disabled)
        #expect(!controller.isRequested)
        #expect(controller.errorMessage?.contains("Could not enable Open at Login") == true)
    }

    @Test func unregisterFailureDoesNotClaimDisabled() {
        let controller = LoginItemController(
            readStatus: { .enabled }, register: {}, unregister: { throw CocoaError(.fileWriteNoPermission) }, openSettings: {}
        )
        controller.setEnabled(false)
        #expect(controller.isRequested)
        #expect(controller.errorMessage?.contains("Could not disable Open at Login") == true)
    }

    @Test func neverRegisteredReadsAsOff() {
        #expect(LoginItemController.status(for: .notFound) == .disabled)
        #expect(LoginItemController.status(for: .notRegistered) == .disabled)
    }

    @Test func externalRecoveryClearsOldError() {
        var systemStatus = LoginItemStatus.disabled
        let controller = LoginItemController(
            readStatus: { systemStatus }, register: { throw CocoaError(.fileWriteNoPermission) }, unregister: {}, openSettings: {}
        )
        controller.setEnabled(true)
        #expect(controller.errorMessage != nil)
        controller.refresh()
        #expect(controller.errorMessage != nil)
        systemStatus = .enabled
        controller.refresh()
        #expect(controller.isRequested)
        #expect(controller.errorMessage == nil)
    }
}
