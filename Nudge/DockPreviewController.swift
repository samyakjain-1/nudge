//
//  DockPreviewController.swift
//  Nudge
//
//  Resting the pointer on a running app's Dock icon turns the arrow cursor into
//  a filling ring, then shows pictures of that app's windows next to the icon.
//  Clicking one brings it forward. The previews close when the pointer leaves.
//

import AppKit
import SwiftUI

@MainActor
final class DockPreviewController {
    private enum State {
        case idle
        /// The ring is filling while the pointer rests on the icon.
        case waiting(HoveredDockApp, since: Date)
        case showing(HoveredDockApp)
    }

    private let companionManager: CompanionManager
    private let system: DockPreviewSystem
    private let pointerLocation: () -> CGPoint

    private let hoverDurationToOpen: TimeInterval = 0.7
    /// With previews already up, moving to another icon switches without the ring.
    private let hoverDurationToSwitch: TimeInterval = 0.25
    private let delayBeforeClosing: TimeInterval = 0.35
    /// The Dock is only asked about the pointer this close to a screen edge.
    private let dockEdgeDistance: CGFloat = 140
    private let minimumSecondsBetweenDockChecks: TimeInterval = 0.05

    private var state = State.idle
    private(set) var panel: FloatingPanel?
    private let loadingRingWindow = LoadingRingWindow()
    private var isShowingCursorRing = false
    private var mouseMonitor: Any?
    private var followTimer: Timer?
    /// Window pictures being taken while the ring fills.
    private var previewsTask: Task<[DockWindowPreview], Never>?
    private var pointerLeftDate: Date?
    private var switchCandidate: (app: HoveredDockApp, since: Date)?
    /// Clicked in the Dock, so left alone until the pointer moves off its icon.
    private var dismissedIconFrame: CGRect?
    private var lastDockCheckDate = Date.distantPast

    init(
        companionManager: CompanionManager,
        system: DockPreviewSystem? = nil,
        pointerLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation }
    ) {
        self.companionManager = companionManager
        self.system = system ?? MacDockPreviewSystem()
        self.pointerLocation = pointerLocation
    }

    func start() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            let isClick = event.type != .mouseMoved
            MainActor.assumeIsolated {
                if isClick {
                    self?.mouseClickedElsewhere()
                } else {
                    self?.pointerMoved()
                }
            }
        }
    }

    func stop() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
        }
        mouseMonitor = nil
        close()
    }

    /// Starts the ring when the pointer arrives on a running app's Dock icon.
    /// Everything after that is followed by a timer.
    func pointerMoved() {
        guard case .idle = state else { return }
        // Window pictures need Screen Recording; reading the Dock needs Accessibility
        guard companionManager.hasAccessibilityPermission,
              companionManager.hasScreenRecordingPermission,
              NSEvent.pressedMouseButtons == 0 else { return }

        let pointer = pointerLocation()
        if let dismissedIconFrame {
            if dismissedIconFrame.contains(pointer) { return }
            self.dismissedIconFrame = nil
        }

        guard isNearADockEdge(pointer),
              Date().timeIntervalSince(lastDockCheckDate) >= minimumSecondsBetweenDockChecks else { return }
        lastDockCheckDate = Date()

        if let hoveredApp = system.runningDockApp(at: pointer) {
            startWaiting(on: hoveredApp)
        }
    }

    func mouseClickedElsewhere() {
        switch state {
        case .idle:
            break
        case .waiting(let app, _), .showing(let app):
            // The click is for the Dock, which opens the app or its menu
            dismissedIconFrame = app.iconFrame
            close()
        }
    }

    private func isNearADockEdge(_ point: CGPoint) -> Bool {
        guard let screenFrame = screen(containing: point)?.frame else { return false }
        return point.y - screenFrame.minY < dockEdgeDistance
            || point.x - screenFrame.minX < dockEdgeDistance
            || screenFrame.maxX - point.x < dockEdgeDistance
    }

    private func screen(containing point: CGPoint) -> NSScreen? {
        // A pointer pushed against the top or right edge sits just outside the frame
        NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
    }

    // MARK: - Waiting

    private func startWaiting(on app: HoveredDockApp) {
        state = .waiting(app, since: Date())
        startTakingPictures(of: app)
        showRing()
        startFollowTimer()
    }

    private func startTakingPictures(of app: HoveredDockApp) {
        previewsTask?.cancel()
        previewsTask = Task { [system] in
            await system.windowPreviews(ofApp: app.processIdentifier, thumbnailSize: DockPreviewLayout.largestThumbnailSize)
        }
    }

    private func showRing() {
        if companionManager.isOverlayVisible {
            // The arrow cursor itself turns into the ring
            companionManager.cursorHoverLoading = CursorHoverLoading(fillDuration: hoverDurationToOpen, hardwareNotchFrame: nil)
            isShowingCursorRing = true
        } else {
            loadingRingWindow.show(
                ringColor: companionManager.selectedCursorColor.color,
                fillDuration: hoverDurationToOpen,
                hardwareNotchFrame: nil
            )
        }
    }

    private func hideRing() {
        loadingRingWindow.hide()
        // The notch uses the same ring, so only take down one that is ours
        if isShowingCursorRing {
            isShowingCursorRing = false
            companionManager.cursorHoverLoading = nil
        }
    }

    // MARK: - Following the Pointer

    private func startFollowTimer() {
        followTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.followPointer()
            }
        }
        // .common keeps it running while a menu or drag is being tracked
        RunLoop.main.add(timer, forMode: .common)
        followTimer = timer
    }

    private func followPointer() {
        let pointer = pointerLocation()

        switch state {
        case .idle:
            followTimer?.invalidate()

        case .waiting(let app, let startDate):
            loadingRingWindow.followPointer()

            // Asked again each time, as Dock magnification moves the icon
            guard let hoveredApp = system.runningDockApp(at: pointer),
                  hoveredApp.processIdentifier == app.processIdentifier else {
                close()
                return
            }
            if Date().timeIntervalSince(startDate) >= hoverDurationToOpen {
                hideRing()
                TrackpadTap.ringFilled()
                state = .showing(hoveredApp)
                present(hoveredApp)
            }

        case .showing(let app):
            followWhileShowing(app, pointer: pointer)
        }
    }

    private func followWhileShowing(_ app: HoveredDockApp, pointer: CGPoint) {
        let hoveredApp = isNearADockEdge(pointer) ? system.runningDockApp(at: pointer) : nil

        // Still on its icon, which magnification may have made bigger than before
        if hoveredApp?.processIdentifier == app.processIdentifier {
            pointerLeftDate = nil
            switchCandidate = nil
            return
        }

        // Another running app's icon switches the previews over
        if let hoveredApp {
            pointerLeftDate = nil
            if let switchCandidate, switchCandidate.app.processIdentifier == hoveredApp.processIdentifier {
                if Date().timeIntervalSince(switchCandidate.since) >= hoverDurationToSwitch {
                    self.switchCandidate = nil
                    state = .showing(hoveredApp)
                    startTakingPictures(of: hoveredApp)
                    present(hoveredApp)
                }
            } else {
                switchCandidate = (hoveredApp, Date())
            }
            return
        }
        switchCandidate = nil

        if isOverPreviews(pointer, of: app) {
            pointerLeftDate = nil
        } else if let pointerLeftDate {
            if Date().timeIntervalSince(pointerLeftDate) >= delayBeforeClosing {
                close()
            }
        } else {
            pointerLeftDate = Date()
        }
    }

    /// The icon, the previews, or the gap the pointer crosses between them.
    private func isOverPreviews(_ point: CGPoint, of app: HoveredDockApp) -> Bool {
        if app.iconFrame.insetBy(dx: -4, dy: -4).contains(point) { return true }
        // Still taking pictures: nothing to be over but the icon
        guard let panelFrame = panel?.frame else { return false }
        if panelFrame.insetBy(dx: -8, dy: -8).contains(point) { return true }

        let iconFrame = app.iconFrame
        let gap: CGRect
        if panelFrame.minY >= iconFrame.maxY {
            let left = min(panelFrame.minX, iconFrame.minX)
            gap = CGRect(x: left, y: iconFrame.maxY, width: max(panelFrame.maxX, iconFrame.maxX) - left, height: panelFrame.minY - iconFrame.maxY)
        } else {
            let bottom = min(panelFrame.minY, iconFrame.minY)
            let left = min(panelFrame.maxX, iconFrame.maxX)
            gap = CGRect(x: left, y: bottom, width: abs(max(panelFrame.minX, iconFrame.minX) - left), height: max(panelFrame.maxY, iconFrame.maxY) - bottom)
        }
        return gap.contains(point)
    }

    // MARK: - Previews

    private func present(_ app: HoveredDockApp) {
        let iconCenter = CGPoint(x: app.iconFrame.midX, y: app.iconFrame.midY)
        guard let previewsTask, let screen = screen(containing: iconCenter) else {
            close()
            return
        }

        Task {
            let windowPreviews = await previewsTask.value
            // The pointer may have left, or moved on to another app, meanwhile
            guard case .showing(let shownApp) = state, shownApp.processIdentifier == app.processIdentifier else { return }
            showPanel(for: app, windowPreviews: windowPreviews, screenFrame: screen.frame, visibleScreenFrame: screen.visibleFrame)
        }
    }

    private func showPanel(
        for app: HoveredDockApp,
        windowPreviews: [DockWindowPreview],
        screenFrame: CGRect,
        visibleScreenFrame: CGRect
    ) {
        let layout = DockPreviewLayout(
            windowCount: windowPreviews.count,
            edge: DockPreviewLayout.edge(ofIcon: app.iconFrame, on: screenFrame),
            screenFrame: screenFrame
        )
        NudgeLog.record("dock preview: showing \(windowPreviews.count) window(s), \(windowPreviews.filter { $0.image != nil }.count) with a picture")

        let previewPanel = panel ?? makePanel()
        panel = previewPanel

        let previewView = DockPreviewView(
            appName: app.name,
            appIcon: NSRunningApplication(processIdentifier: app.processIdentifier)?.icon,
            windowPreviews: windowPreviews,
            layout: layout,
            onSelect: { [weak self] windowPreview in
                // Once the click is over, as closing removes the button being clicked
                Task { @MainActor in
                    NudgeLog.record("dock preview: bringing a window forward")
                    self?.close()
                    self?.system.bringForward(windowPreview, ofApp: app.processIdentifier)
                }
            }
        )
        previewPanel.setHostedContent(FloatingPanelHostingView(rootView: AnyView(previewView)))
        previewPanel.setFrame(
            layout.panelFrame(nextToIcon: app.iconFrame, on: screenFrame, visibleScreenFrame: visibleScreenFrame),
            display: true
        )
        previewPanel.orderFrontRegardless()
    }

    private func makePanel() -> FloatingPanel {
        let previewPanel = FloatingPanel.make()
        // Above the Dock
        previewPanel.level = .statusBar
        previewPanel.hasShadow = true
        previewPanel.onEscape = { [weak self] in self?.close() }
        return previewPanel
    }

    private func close() {
        state = .idle
        hideRing()
        followTimer?.invalidate()
        followTimer = nil
        previewsTask?.cancel()
        previewsTask = nil
        pointerLeftDate = nil
        switchCandidate = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}
