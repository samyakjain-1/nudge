//
//  NotchPanelManager.swift
//  Nudge
//
//  Puts the app at the notch of the laptop display. A small black tab extends
//  from the right side of the notch. Resting the pointer on it (or on the notch
//  itself) turns the arrow cursor into a filling ring and then grows the notch
//  into a borderless NSPanel hosting CompanionPanelView; clicking opens it at once. On
//  a display without a notch the tab sits at the top center of the screen instead.
//
//  The windows are non-activating so they do not steal focus from the user's
//  current app, and the dropdown auto-dismisses when the pointer leaves it or
//  the user clicks outside. While Nudge is listening or thinking, the closed
//  notch widens to say so.
//

import AppKit
import Combine
import SwiftUI

extension Notification.Name {
    static let nudgeDismissPanel = Notification.Name("nudgeDismissPanel")
    static let nudgeShowPanel = Notification.Name("nudgeShowPanel")
    static let nudgePanelContentHeightDidChange = Notification.Name("nudgePanelContentHeightDidChange")
}

/// The notch tab, loading ring and dropdown sit inside the menu bar strip, where
/// AppKit would otherwise push a window back down below the menu bar.
private class MenuBarStripPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}

/// Custom NSPanel subclass that can become the key window even with
/// .nonactivatingPanel style, allowing text fields to receive focus.
private class KeyablePanel: MenuBarStripPanel {
    override var canBecomeKey: Bool { true }

    /// The app is never the active one while this panel is in use, so the
    /// editing shortcuts are sent to the focused text field by hand. Without
    /// this an API key could not be pasted in.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }

        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
            return false
        }

        let editingAction: Selector
        switch event.charactersIgnoringModifiers {
        case "v": editingAction = #selector(NSText.paste(_:))
        case "c": editingAction = #selector(NSText.copy(_:))
        case "x": editingAction = #selector(NSText.cut(_:))
        case "a": editingAction = #selector(NSText.selectAll(_:))
        default: return false
        }

        return firstResponder?.tryToPerform(editingAction, with: self) ?? false
    }
}

/// The app is almost never the active one when the user clicks the notch tab,
/// so the first click has to count instead of only focusing the window.
private class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The black tab at the notch. It is always as wide as the expanded notch; the
/// window shows only the closed part of it until there is activity.
private struct NotchTabView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var notchTabState: NotchTabState
    let notchWidth: CGFloat
    let iconAreaWidth: CGFloat
    let onClick: () -> Void

    @State private var isHovering = false

    private var expandedWidth: CGFloat {
        notchWidth + notchTabState.wingWidth * 2
    }

    var body: some View {
        Button(action: onClick) {
            canvas
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isMouseOverTab in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = isMouseOverTab
            }
        }
        // On top of the tab's own button, which would otherwise take their clicks
        .overlay(alignment: .trailing) {
            if notchTabState.activity == .walkthrough {
                walkthroughButtons
                    .opacity(notchTabState.isExpanded ? 1 : 0)
                    .frame(width: notchTabState.wingWidth)
            } else if notchTabState.activity == .speaking {
                NotchStopVoiceButton {
                    companionManager.stopSpeaking()
                }
                .opacity(notchTabState.isExpanded ? 1 : 0)
                .padding(.trailing, 4)
            }
        }
    }

    /// The word beside the arrow's face.
    private var statusWord: String {
        guard let activity = notchTabState.activity else { return "" }
        guard activity == .walkthrough else { return activity.rawValue }
        return companionManager.walkthrough.map { "Step \($0.stepNumber)" } ?? ""
    }

    private var walkthroughButtons: some View {
        HStack(spacing: 6) {
            WalkthroughNotchButton(systemImageName: "arrow.right", helpText: "Next step") {
                companionManager.goToNextWalkthroughStep()
            }
            // Circled by hand, as the likelier of the two
            .overlay {
                HandDrawnLoop()
                    .stroke(companionManager.selectedCursorColor.color,
                            style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                    .padding(-2)
                    .allowsHitTesting(false)
            }
            WalkthroughNotchButton(systemImageName: "xmark", helpText: "Stop the walkthrough") {
                companionManager.stopWalkthrough()
            }
        }
    }

    /// The arrow, or a paperclip while files are attached, as they are sent with
    /// every question.
    @ViewBuilder
    private func closedNotchIcon(cursorColor: Color) -> some View {
        if companionManager.attachedFiles.isEmpty {
            CursorArrowIcon(color: cursorColor)
                .frame(width: 11, height: 11)
                .rotationEffect(.degrees(-35))
        } else {
            Image(systemName: "paperclip")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(cursorColor)
        }
    }

    private var canvas: some View {
        let wingWidth = notchTabState.wingWidth
        let isExpanded = notchTabState.isExpanded
        let cursorColor = companionManager.selectedCursorColor.color

        return HStack(spacing: 0) {
            // Left wing: the arrow's face and what it is doing. A ZStack, so the
            // wing keeps its width while it is empty.
            ZStack {
                if let activity = notchTabState.activity {
                    HStack(spacing: 5) {
                        NudgeBuddyView(color: cursorColor, mood: activity.buddyMood, size: 17)
                        Text(statusWord)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(activity.color)
                            .fixedSize()
                    }
                }
            }
            .opacity(isExpanded ? 1 : 0)
            .frame(width: wingWidth)

            // The hardware notch covers this part, but it still receives clicks
            Color.clear
                .frame(width: notchWidth)

            // Right wing: the arrow while closed, the pen's scribble while expanded
            ZStack(alignment: .leading) {
                closedNotchIcon(cursorColor: cursorColor)
                    .scaleEffect(isHovering ? 1.25 : 1.0)
                    .frame(width: iconAreaWidth)
                    .opacity(isExpanded ? 0 : 1)

                if let activity = notchTabState.activity, activity != .walkthrough {
                    HStack(spacing: 4) {
                        NotchScribble(
                            activity: activity,
                            isHoldingToDictate: companionManager.isHoldingToDictate,
                            audioPowerLevel: companionManager.currentAudioPowerLevel
                        )
                        // A new one for each state, so a tick draws itself again
                        .id(activity)
                        // What was copied still needs pasting
                        if activity == .copied {
                            Text("⌘V")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                    }
                    // Leaves room for the stop button while speaking
                    .frame(width: activity == .speaking ? wingWidth - 24 : wingWidth)
                    .opacity(isExpanded ? 1 : 0)
                }
            }
            .frame(width: wingWidth, alignment: .leading)
        }
        .frame(width: expandedWidth)
        .frame(maxHeight: .infinity)
        .background(alignment: .leading) {
            UnevenRoundedRectangle(
                bottomLeadingRadius: DS.CornerRadius.large,
                bottomTrailingRadius: DS.CornerRadius.large,
                style: .continuous
            )
            .fill(Color.black)
            .frame(width: isExpanded ? expandedWidth : notchWidth + iconAreaWidth)
            .offset(x: isExpanded ? 0 : wingWidth)
        }
    }
}

/// Next and Stop beside the notch during a walkthrough.
private struct WalkthroughNotchButton: View {
    let systemImageName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImageName)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(width: 28, height: 20)
                .background(Capsule().fill(isHovering ? DS.Colors.panelSelectedTab : DS.Colors.panelCard))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovering = $0 }
        .help(helpText)
        .accessibilityLabel(helpText)
    }
}

/// Ring that fills from empty to full while the pointer rests on the notch.
struct HoverLoadingRingView: View {
    let fillDuration: TimeInterval
    let ringColor: Color

    @State private var filledFraction: CGFloat = 0

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.black.opacity(0.6), lineWidth: 3)

            Circle()
                .trim(from: 0, to: filledFraction)
                .stroke(ringColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                // Start filling from twelve o'clock instead of three o'clock
                .rotationEffect(.degrees(-90))
        }
        .padding(2)
        .onAppear {
            withAnimation(.linear(duration: fillDuration)) {
                filledFraction = 1
            }
        }
    }
}

@MainActor
final class NotchPanelManager: NSObject {
    private var notchTabPanel: NSPanel?
    /// Stays the expanded width. The window over it is what widens and narrows.
    private var notchTabHostingView: NSView?
    private var panelHostingView: NSView?
    private var panel: NSPanel?
    private var clickOutsideMonitor: Any?
    private var dismissPanelObserver: NSObjectProtocol?
    private var screenParametersObserver: NSObjectProtocol?
    private var showPanelObserver: NSObjectProtocol?
    private var contentHeightObserver: NSObjectProtocol?
    private let loadingRingWindow = LoadingRingWindow()
    private var hoverTimer: Timer?
    private var pointerLeaveTimer: Timer?
    private var pointerHasVisitedPanel = false
    private var pointerLeftDate: Date?
    /// The area hidden by the camera housing, or nil on a display without a notch.
    private var hardwareNotchFrame: NSRect?

    private let companionManager: CompanionManager
    private let notchPanelLayout = NotchPanelLayout()
    private let notchTabState = NotchTabState()
    private var notchActivityCancellable: AnyCancellable?
    private var currentNotchActivity: NotchActivity?
    private var shrinkNotchTabWorkItem: DispatchWorkItem?
    private var notchErrorPanel: NSPanel?
    private var notchErrorCancellable: AnyCancellable?
    private var welcomeTourPanel: NSPanel?
    private var welcomeTourCancellable: AnyCancellable?
    private var welcomeTourCardInTheWayCancellable: AnyCancellable?
    private let fileDragWatcher = FileDragWatcher()
    private let fileDropZone = NotchFileDropZone()
    private var fileDropZonePanel: NSPanel?
    /// The tab's frame when it is not showing activity.
    private var closedNotchTabWindowFrame = NSRect.zero
    /// False as soon as the panel starts closing, while its window is still visible.
    private var isPanelOpen = false
    private var panelClosedDate = Date.distantPast
    private var orderOutClosedPanelWorkItem: DispatchWorkItem?
    private let panelHeight: CGFloat = 380
    private let panelCloseDuration: TimeInterval = 0.18
    private let notchTabIconAreaWidth: CGFloat = 36
    private let hoverDurationToOpen: TimeInterval = 0.5
    private let delayBeforeClosingOnPointerLeave: TimeInterval = 0.3
    private let pointerLeaveTolerance: CGFloat = 6

    /// The display with a notch, or the primary display if none has one
    /// (for example when the laptop lid is closed).
    private var notchScreen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
        super.init()
        showNotchTab()
        observeNotchActivity()
        observeNotchErrors()
        observeWelcomeTour()
        watchForFileDrags()

        dismissPanelObserver = NotificationCenter.default.addObserver(
            forName: .nudgeDismissPanel,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.hidePanel()
        }

        showPanelObserver = NotificationCenter.default.addObserver(
            forName: .nudgeShowPanel,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.showPanel()
        }

        contentHeightObserver = NotificationCenter.default.addObserver(
            forName: .nudgePanelContentHeightDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // A panel that just shrank may no longer be under the pointer, which
            // must not count as the pointer having left it
            self?.pointerHasVisitedPanel = false
            self?.positionPanelOverNotch()
        }

        // Displays can be plugged in, removed or rescaled while the app runs
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.showNotchTab()
            self?.positionPanelOverNotch()
        }
    }

    deinit {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let observer = dismissPanelObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = showPanelObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = contentHeightObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Notch Tab

    private func showNotchTab() {
        guard let screen = notchScreen else { return }
        NudgeLog.record("notch: placing tab, screens \(NSScreen.screens.map(\.frame.debugDescription))")

        cancelHoverLoading()

        let notchWidth: CGFloat
        let tabHeight: CGFloat
        let tabOriginX: CGFloat

        if let areaLeftOfNotch = screen.auxiliaryTopLeftArea,
           let areaRightOfNotch = screen.auxiliaryTopRightArea {
            notchWidth = screen.frame.width - areaLeftOfNotch.width - areaRightOfNotch.width
            tabHeight = screen.safeAreaInsets.top
            tabOriginX = screen.frame.minX + areaLeftOfNotch.width
        } else {
            notchWidth = 0
            tabHeight = max(screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
            tabOriginX = screen.frame.midX - (notchTabIconAreaWidth / 2)
        }

        hardwareNotchFrame = notchWidth > 0
            ? NSRect(x: tabOriginX, y: screen.frame.maxY - tabHeight, width: notchWidth, height: tabHeight)
            : nil

        if notchTabPanel == nil {
            // Above the menu bar, which would otherwise draw over the tab
            notchTabPanel = makeMenuBarStripPanel(level: .statusBar)
        }

        notchPanelLayout.notchWidth = notchWidth
        notchPanelLayout.notchStripHeight = tabHeight

        let notchTabView = NotchTabView(
            companionManager: companionManager,
            notchTabState: notchTabState,
            notchWidth: notchWidth,
            iconAreaWidth: notchTabIconAreaWidth,
            onClick: { [weak self] in self?.notchTabClicked() }
        )
        let hostingView = FirstClickHostingView(rootView: notchTabView)
        // The window's size is set here. Letting SwiftUI also work out size limits
        // for it during layout loops until AppKit throws and the app crashes
        hostingView.sizingOptions = []
        hostingView.safeAreaRegions = []
        notchTabHostingView = hostingView

        // The hosting view is not the content view, for the reason given on
        // setHostedContent. It keeps one size, so widening never lays it out again
        let clippingView = NSView()
        clippingView.clipsToBounds = true
        clippingView.addSubview(hostingView)
        // .activeAlways because the app is almost never the active one when
        // the pointer reaches the notch
        clippingView.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
        notchTabPanel?.contentView = clippingView
        closedNotchTabWindowFrame = NSRect(
            x: tabOriginX,
            y: screen.frame.maxY - tabHeight,
            width: notchWidth + notchTabIconAreaWidth,
            height: tabHeight
        )
        setNotchTabWindow(isWide: currentNotchActivity != nil)
        notchTabPanel?.orderFrontRegardless()
    }

    private func setNotchTabWindow(isWide: Bool) {
        var windowFrame = closedNotchTabWindowFrame
        if isWide {
            windowFrame.origin.x -= notchTabState.wingWidth
            windowFrame.size.width = notchPanelLayout.notchWidth + notchTabState.wingWidth * 2
        }
        // While the window is narrow it starts at the notch, so the left wing
        // sits outside it. The view stays put on screen as the window widens
        notchTabHostingView?.frame = NSRect(
            x: isWide ? 0 : -notchTabState.wingWidth,
            y: 0,
            width: notchPanelLayout.notchWidth + notchTabState.wingWidth * 2,
            height: windowFrame.height
        )
        notchTabPanel?.setFrame(windowFrame, display: true)
        NudgeLog.record("notch: tab window now \(notchTabPanel?.frame.debugDescription ?? "missing")")
    }

    // MARK: - Notch Activity

    private func observeNotchActivity() {
        notchActivityCancellable = companionManager.$isPushToTalkShortcutHeld
            .combineLatest(companionManager.$voiceState, companionManager.$walkthrough, companionManager.$isDictatingToApp)
            .combineLatest(companionManager.$isSpeakingReply, companionManager.$notchConfirmation)
            .map { inputs, isSpeakingReply, notchConfirmation -> NotchActivity? in
                let (isShortcutHeld, voiceState, walkthrough, isDictatingToApp) = inputs
                if isDictatingToApp { return .dictating }
                // The held keys count as listening before the microphone is ready
                if isShortcutHeld || voiceState == .listening { return .listening }
                // Briefly over anything Nudge is doing by itself, as it answers a click
                if let notchConfirmation { return notchConfirmation }
                // A walkthrough keeps its Next and Stop buttons while it is read out
                if isSpeakingReply && walkthrough == nil { return .speaking }
                if voiceState == .processing && !isSpeakingReply { return .thinking }
                if walkthrough != nil { return .walkthrough }
                return nil
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notchActivity in
                self?.showNotchActivity(notchActivity)
            }
    }

    // MARK: - Notch Errors

    private func observeNotchErrors() {
        notchErrorCancellable = companionManager.$notchError
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notchError in
                self?.showNotchError(notchError)
            }
    }

    /// The error has a window of its own, hanging from the top edge over the
    /// notch, so the tab's window is never resized for it.
    private func showNotchError(_ notchError: NotchError?) {
        notchErrorPanel?.orderOut(nil)
        notchErrorPanel?.contentView = nil
        notchErrorPanel = nil

        // The open panel already says what is wrong, and would be covered
        guard let notchError, !isPanelOpen, let screen = notchScreen else { return }

        let errorPanelSize = CGSize(
            width: notchPanelLayout.notchWidth + notchTabState.wingWidth * 2,
            height: notchPanelLayout.notchStripHeight + 140
        )
        let errorPanel = makeMenuBarStripPanel(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        errorPanel.setFrame(
            NSRect(
                x: screen.frame.midX - errorPanelSize.width / 2,
                y: screen.frame.maxY - errorPanelSize.height,
                width: errorPanelSize.width,
                height: errorPanelSize.height
            ),
            display: false
        )

        let hostingView = FirstClickHostingView(rootView: NotchErrorView(
            notchError: notchError,
            notchStripHeight: notchPanelLayout.notchStripHeight,
            onTryAgain: { [weak self] in self?.companionManager.retryFailedRequest() },
            onDismiss: { [weak self] in self?.companionManager.dismissNotchError() }
        ))
        hostingView.sizingOptions = []
        hostingView.safeAreaRegions = []
        errorPanel.setHostedContent(hostingView)
        errorPanel.orderFrontRegardless()
        notchErrorPanel = errorPanel
    }

    // MARK: - Welcome Tour

    private func observeWelcomeTour() {
        welcomeTourCardInTheWayCancellable = companionManager.$isTourCardInTheWay
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isInTheWay in
                self?.welcomeTourPanel?.alphaValue = isInTheWay ? 0 : 1
                self?.welcomeTourPanel?.ignoresMouseEvents = isInTheWay
            }

        welcomeTourCancellable = companionManager.welcomeTour.$step
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isTourUnderWay in
                if isTourUnderWay {
                    self?.showWelcomeTourCards()
                } else {
                    self?.removeWelcomeTourCards()
                }
            }
    }

    /// One window for the whole tour, hanging from the top edge over the notch.
    /// The cards in it change by themselves, and it takes each one's height.
    private func showWelcomeTourCards() {
        guard welcomeTourPanel == nil, let screen = notchScreen else { return }

        let cardWidth = notchPanelLayout.contentWidth
        let tourPanel = makeMenuBarStripPanel(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
        tourPanel.setFrame(
            NSRect(x: screen.frame.midX - cardWidth / 2, y: screen.frame.maxY - 260, width: cardWidth, height: 260),
            display: false
        )

        let hostingView = FirstClickHostingView(rootView: WelcomeTourContainerView(
            welcomeTour: companionManager.welcomeTour,
            companionManager: companionManager,
            cardWidth: cardWidth,
            notchStripHeight: notchPanelLayout.notchStripHeight,
            onHeightChange: { [weak self, weak tourPanel] cardHeight in
                // After the layout pass that measured it, not during it
                DispatchQueue.main.async {
                    guard let tourPanel, cardHeight > 0 else { return }
                    tourPanel.setFrame(
                        NSRect(x: tourPanel.frame.minX, y: screen.frame.maxY - cardHeight, width: cardWidth, height: cardHeight),
                        display: true
                    )
                    self?.companionManager.welcomeTourCardFrame = tourPanel.frame
                }
            }
        ))
        hostingView.sizingOptions = []
        hostingView.safeAreaRegions = []
        tourPanel.setHostedContent(hostingView)
        tourPanel.orderFrontRegardless()
        welcomeTourPanel = tourPanel
    }

    private func removeWelcomeTourCards() {
        companionManager.welcomeTourCardFrame = nil
        welcomeTourPanel?.orderOut(nil)
        welcomeTourPanel?.contentView = nil
        welcomeTourPanel = nil
    }

    private func showNotchActivity(_ notchActivity: NotchActivity?) {
        currentNotchActivity = notchActivity
        shrinkNotchTabWorkItem?.cancel()
        // A wait begun before the voice started must not cover its stop button
        if notchActivity == .speaking {
            cancelHoverLoading()
        }
        NudgeLog.record("notch: \(notchActivity?.rawValue ?? "idle")")

        if let notchActivity {
            notchTabState.activity = notchActivity
            setNotchTabWindow(isWide: true)

            // One run loop turn later, so the wide window is drawn before it grows
            DispatchQueue.main.async { [weak self] in
                guard let self, self.currentNotchActivity != nil else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    self.notchTabState.isExpanded = true
                }
            }
        } else {
            let shrinkDuration = panelCloseDuration
            withAnimation(.easeIn(duration: shrinkDuration)) {
                notchTabState.isExpanded = false
            }

            // Narrow the window once the notch has shrunk, so it stops
            // covering the menu bar
            let shrinkWorkItem = DispatchWorkItem { [weak self] in
                self?.notchTabState.activity = nil
                self?.setNotchTabWindow(isWide: false)
            }
            shrinkNotchTabWorkItem = shrinkWorkItem
            DispatchQueue.main.asyncAfter(deadline: .now() + shrinkDuration, execute: shrinkWorkItem)
        }
    }

    private func makeMenuBarStripPanel(level: NSWindow.Level) -> NSPanel {
        let stripPanel = MenuBarStripPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        stripPanel.isFloatingPanel = true
        stripPanel.level = level
        stripPanel.isOpaque = false
        stripPanel.backgroundColor = .clear
        stripPanel.hasShadow = false
        stripPanel.hidesOnDeactivate = false
        stripPanel.isExcludedFromWindowsMenu = true
        stripPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        stripPanel.isMovable = false

        return stripPanel
    }

    private func notchTabClicked() {
        cancelHoverLoading()

        if isPanelOpen {
            hidePanel()
        } else {
            showPanel()
        }
    }

    // MARK: - File Drops

    private func watchForFileDrags() {
        fileDropZone.onFilesDropped = { [weak self] fileURLs in
            guard let self else { return }
            self.companionManager.attachFiles(at: fileURLs)
            // Opens on the Chat tab, to show what was attached
            self.notchPanelLayout.isOpeningForFiles = true
            self.showPanel()
        }
        fileDragWatcher.onFileDragStarted = { [weak self] in self?.showFileDropZone() }
        fileDragWatcher.onFileDragEnded = { [weak self] in self?.fileDropZone.close() }
        fileDragWatcher.start()
    }

    private func showFileDropZone() {
        // Not before setup is done, and not over the tour's card
        guard companionManager.allPermissionsGranted,
              companionManager.hasAllAPIKeys,
              !companionManager.welcomeTour.isActive,
              let notchTabPanel,
              let screen = notchScreen else { return }
        cancelHoverLoading()
        // The click that began the drag is closing the panel anyway
        hidePanel()

        if fileDropZonePanel == nil {
            // Above the notch tab, which it covers
            fileDropZonePanel = makeMenuBarStripPanel(
                level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            )
        }
        guard let fileDropZonePanel else { return }
        fileDropZone.show(
            in: fileDropZonePanel,
            closedNotchTabFrame: notchTabPanel.frame,
            notchCenterX: hardwareNotchFrame?.midX ?? screen.frame.midX,
            screenTop: screen.frame.maxY,
            notchWidth: notchPanelLayout.notchWidth,
            notchStripHeight: notchPanelLayout.notchStripHeight,
            color: companionManager.selectedCursorColor.color
        )
    }

    // MARK: - Hover to Open

    /// Sent by the notch tab's tracking area.
    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
        // Closing the panel uncovers the tab under the pointer, which must not
        // start opening it again
        if isPanelOpen || Date().timeIntervalSince(panelClosedDate) < 0.5 { return }
        // The tour's card is over the notch
        if companionManager.welcomeTour.isActive { return }
        // The pointer is on its way to Next or a stop button. Clicking the rest
        // of the notch still opens the panel
        if currentNotchActivity == .walkthrough || currentNotchActivity == .speaking { return }
        startHoverLoading()
    }

    /// Sent by the notch tab's tracking area.
    @objc(mouseExited:) func mouseExited(with event: NSEvent) {
        cancelHoverLoading()
    }

    private func startHoverLoading() {
        cancelHoverLoading()

        if companionManager.isOverlayVisible {
            // The arrow cursor itself turns into the ring
            companionManager.cursorHoverLoading = CursorHoverLoading(
                fillDuration: hoverDurationToOpen,
                hardwareNotchFrame: hardwareNotchFrame
            )
        } else {
            // The arrow is not on screen until setup is finished
            loadingRingWindow.show(
                ringColor: companionManager.selectedCursorColor.color,
                fillDuration: hoverDurationToOpen,
                hardwareNotchFrame: hardwareNotchFrame
            )
        }

        let hoverStartDate = Date()
        let hoverCountdownTimer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }

                if Date().timeIntervalSince(hoverStartDate) >= self.hoverDurationToOpen {
                    self.cancelHoverLoading()
                    TrackpadTap.ringFilled()
                    self.showPanel()
                } else {
                    self.loadingRingWindow.followPointer()
                }
            }
        }
        // .common keeps the ring loading while a menu or drag is being tracked
        RunLoop.main.add(hoverCountdownTimer, forMode: .common)
        hoverTimer = hoverCountdownTimer
    }

    private func cancelHoverLoading() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        loadingRingWindow.hide()
        companionManager.cursorHoverLoading = nil
    }

    /// Opens the panel automatically on app launch so the user sees
    /// permissions and the start button right away.
    func showPanelOnLaunch() {
        // Small delay so the app has finished launching before the panel appears
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            self.showPanel()
        }
    }

    // MARK: - Panel Lifecycle

    private func showPanel() {
        if panel == nil {
            createPanel()
        }

        orderOutClosedPanelWorkItem?.cancel()
        isPanelOpen = true
        companionManager.dismissNotchError()
        // The panel would open over the tour's card
        companionManager.welcomeTour.end()
        NudgeLog.record("notch: opening panel")
        positionPanelOverNotch()

        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
        installClickOutsideMonitor()
        startWatchingForPointerLeaving()

        // One run loop turn later, so the closed shape is drawn before it grows
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isPanelOpen else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                self.notchPanelLayout.isExpanded = true
            }
        }
    }

    private func hidePanel() {
        removeClickOutsideMonitor()
        stopWatchingForPointerLeaving()
        guard isPanelOpen else { return }

        isPanelOpen = false
        notchPanelLayout.isOpeningForFiles = false
        NudgeLog.record("notch: closing panel")
        panelClosedDate = Date()
        companionManager.openNotchPanelFrame = nil
        withAnimation(.easeIn(duration: panelCloseDuration)) {
            notchPanelLayout.isExpanded = false
        }

        // Take the window away once it has shrunk back into the notch
        let orderOutWorkItem = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
            self?.panelClosedDate = Date()
        }
        orderOutClosedPanelWorkItem = orderOutWorkItem
        DispatchQueue.main.asyncAfter(deadline: .now() + panelCloseDuration, execute: orderOutWorkItem)
    }

    private func createPanel() {
        let companionPanelView = CompanionPanelView(
            companionManager: companionManager,
            notchPanelLayout: notchPanelLayout
        )

        let hostingView = NSHostingView(rootView: companionPanelView)
        // No size limits from SwiftUI, for the reason given on the notch tab. The
        // intrinsic size stays, as positioning asks for the fitting height
        hostingView.sizingOptions = [.intrinsicContentSize]
        hostingView.frame = NSRect(x: 0, y: 0, width: notchPanelLayout.windowWidth, height: panelHeight)
        // The panel covers the notch on purpose, so it must not be inset to avoid it
        hostingView.safeAreaRegions = []
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear

        let dropdownPanel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: notchPanelLayout.windowWidth, height: panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        dropdownPanel.isFloatingPanel = true
        // Above the menu bar and the notch tab, which the open panel covers
        dropdownPanel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        dropdownPanel.isOpaque = false
        dropdownPanel.backgroundColor = .clear
        dropdownPanel.hasShadow = false
        dropdownPanel.hidesOnDeactivate = false
        dropdownPanel.isExcludedFromWindowsMenu = true
        dropdownPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        dropdownPanel.isMovableByWindowBackground = false
        dropdownPanel.titleVisibility = .hidden
        dropdownPanel.titlebarAppearsTransparent = true

        dropdownPanel.setHostedContent(hostingView)
        panelHostingView = hostingView
        panel = dropdownPanel
    }

    private func positionPanelOverNotch() {
        guard let panel, let notchTabPanel, let screen = notchScreen else { return }

        let windowWidth = notchPanelLayout.windowWidth
        // The content's own height, so the panel wraps it snugly. Before the
        // first layout there is no measurement yet, so ask the hosting view.
        let windowHeight = notchPanelLayout.measuredContentHeight > 0
            ? notchPanelLayout.measuredContentHeight
            : (panelHostingView?.fittingSize.height ?? panelHeight)
        let notchCenterX = hardwareNotchFrame?.midX ?? screen.frame.midX
        let windowOriginX = (notchCenterX - (windowWidth / 2)).rounded()

        notchPanelLayout.closedNotchTabFrame = CGRect(
            x: notchTabPanel.frame.minX - windowOriginX,
            y: 0,
            width: notchTabPanel.frame.width,
            height: notchTabPanel.frame.height
        )

        panel.setFrame(
            NSRect(x: windowOriginX, y: screen.frame.maxY - windowHeight, width: windowWidth, height: windowHeight),
            display: true
        )
        companionManager.openNotchPanelFrame = isPanelOpen ? panel.frame : nil
    }

    // MARK: - Pointer Leave Dismissal

    /// Polls the pointer while the panel is open. Polling treats the tab and the
    /// panel as one area, which separate tracking areas on the two windows
    /// would not.
    private func startWatchingForPointerLeaving() {
        stopWatchingForPointerLeaving()

        let watchPointerTimer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.closePanelIfPointerHasLeft()
            }
        }
        RunLoop.main.add(watchPointerTimer, forMode: .common)
        pointerLeaveTimer = watchPointerTimer
    }

    private func stopWatchingForPointerLeaving() {
        pointerLeaveTimer?.invalidate()
        pointerLeaveTimer = nil
        pointerHasVisitedPanel = false
        pointerLeftDate = nil
    }

    private func closePanelIfPointerHasLeft() {
        guard let panel, let notchTabPanel else { return }

        let pointerLocation = NSEvent.mouseLocation
        let isPointerNearby = [panel.frame, notchTabPanel.frame].contains { windowFrame in
            windowFrame
                .insetBy(dx: -pointerLeaveTolerance, dy: -pointerLeaveTolerance)
                .contains(pointerLocation)
        }

        if isPointerNearby {
            pointerHasVisitedPanel = true
            pointerLeftDate = nil
            return
        }

        // Stay open if the pointer never arrived (the panel opens by itself on
        // launch), while permissions or the API key is still missing (that means
        // trips to System Settings or a browser), while a text field is being
        // typed in, and while a mouse button is held down.
        guard pointerHasVisitedPanel,
              companionManager.allPermissionsGranted,
              companionManager.hasAllAPIKeys,
              !(panel.firstResponder is NSText),
              NSEvent.pressedMouseButtons == 0 else {
            pointerLeftDate = nil
            return
        }

        guard let pointerLeftDate else {
            self.pointerLeftDate = Date()
            return
        }

        if Date().timeIntervalSince(pointerLeftDate) >= delayBeforeClosingOnPointerLeave {
            hidePanel()
        }
    }

    // MARK: - Click Outside Dismissal

    /// Installs a global event monitor that hides the panel when the user clicks
    /// anywhere outside it — the same transient dismissal behavior as NSPopover.
    /// Uses a short delay so that system permission dialogs (triggered by Grant
    /// buttons in the panel) don't immediately dismiss the panel when they appear.
    private func installClickOutsideMonitor() {
        removeClickOutsideMonitor()

        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, let panel = self.panel else { return }

            let clickLocation = NSEvent.mouseLocation
            if panel.frame.contains(clickLocation) {
                return
            }

            // Delay dismissal slightly to avoid closing the panel when
            // a system permission dialog appears (e.g. microphone access).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard panel.isVisible else { return }

                // If permissions aren't all granted yet, a system dialog
                // may have focus — don't dismiss during onboarding.
                if !self.companionManager.allPermissionsGranted && !NSApp.isActive {
                    return
                }

                self.hidePanel()
            }
        }
    }

    private func removeClickOutsideMonitor() {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }
}
