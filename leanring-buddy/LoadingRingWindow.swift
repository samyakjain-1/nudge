//
//  LoadingRingWindow.swift
//  leanring-buddy
//
//  The loading ring shown while the pointer rests on something that will open.
//  Normally the arrow cursor itself turns into the ring. While the arrow is not
//  on screen, this small window draws the ring beside the pointer instead.
//

import AppKit
import SwiftUI

@MainActor
final class LoadingRingWindow {
    private var panel: NSPanel?
    private var hardwareNotchFrame: CGRect?
    private let diameter: CGFloat = 20

    /// Starts an empty ring filling beside the pointer.
    func show(ringColor: Color, fillDuration: TimeInterval, hardwareNotchFrame: CGRect?) {
        self.hardwareNotchFrame = hardwareNotchFrame

        let ringPanel = panel ?? makePanel()
        panel = ringPanel

        // A new hosting view each time restarts the fill from empty
        let ringHostingView = NSHostingView(
            rootView: HoverLoadingRingView(fillDuration: fillDuration, ringColor: ringColor)
        )
        ringHostingView.sizingOptions = []
        ringPanel.setHostedContent(ringHostingView)
        ringPanel.setContentSize(NSSize(width: diameter, height: diameter))
        followPointer()
        ringPanel.orderFrontRegardless()
    }

    func followPointer() {
        let mouseLocation = NSEvent.mouseLocation
        var ringFrame = NSRect(x: mouseLocation.x + 12, y: mouseLocation.y - 14, width: diameter, height: diameter)

        // The pointer can travel behind the camera housing, so keep the ring below it
        if let hardwareNotchFrame, ringFrame.intersects(hardwareNotchFrame) {
            ringFrame.origin.y = hardwareNotchFrame.minY - diameter - 2
        }
        // Down at the Dock it would otherwise hang off the bottom of the screen
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) {
            ringFrame.origin.x = min(ringFrame.origin.x, screen.frame.maxX - diameter - 2)
            ringFrame.origin.y = max(ringFrame.origin.y, screen.frame.minY + 2)
        }

        panel?.setFrameOrigin(ringFrame.origin)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let ringPanel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        ringPanel.level = .screenSaver
        ringPanel.isOpaque = false
        ringPanel.backgroundColor = .clear
        ringPanel.hasShadow = false
        ringPanel.hidesOnDeactivate = false
        ringPanel.isReleasedWhenClosed = false
        ringPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // The ring must never take the pointer away from what is underneath
        ringPanel.ignoresMouseEvents = true
        return ringPanel
    }
}
