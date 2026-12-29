//
//  NotchFileDrop.swift
//  Nudge
//
//  While a file is being dragged anywhere, the notch grows downward to make a
//  space to drop it on. Reaching the notch itself would mean dragging to the
//  top edge of the screen, where macOS opens Mission Control.
//

import AppKit
import Combine
import SwiftUI

/// Notices when a file starts being dragged in any app, and when it is let go.
final class FileDragWatcher {
    var onFileDragStarted: (() -> Void)?
    var onFileDragEnded: (() -> Void)?

    /// Every drag puts what it carries here, whichever app it began in.
    private let dragPasteboard = NSPasteboard(name: .drag)
    private var lastSeenChangeCount = 0
    private var mouseMonitor: Any?
    private var releaseTimer: Timer?

    func start() {
        lastSeenChangeCount = dragPasteboard.changeCount
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged]
        ) { [weak self] event in
            self?.handle(event)
        }
    }

    private func handle(_ event: NSEvent) {
        // What an earlier drag carried stays on the pasteboard, so only a change
        // since the button went down means something is being dragged now
        if event.type == .leftMouseDown {
            lastSeenChangeCount = dragPasteboard.changeCount
            return
        }
        guard releaseTimer == nil, dragPasteboard.changeCount != lastSeenChangeCount else { return }
        // Only what kind of thing it is gets looked at, not what it holds
        guard dragPasteboard.types?.contains(.fileURL) == true else { return }
        lastSeenChangeCount = dragPasteboard.changeCount

        onFileDragStarted?()
        watchForRelease()
    }

    /// The app a drag began in can keep the mouse-up to itself, so the button is
    /// checked instead of waiting for one.
    private func watchForRelease() {
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, NSEvent.pressedMouseButtons & 1 == 0 else { return }
                self.releaseTimer?.invalidate()
                self.releaseTimer = nil
                // A moment for the drop to arrive before anything is taken away
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self.onFileDragEnded?()
                }
            }
        }
        // .common keeps it running while a drag is being tracked
        RunLoop.main.add(timer, forMode: .common)
        releaseTimer = timer
    }
}

@MainActor
final class NotchFileDropState: ObservableObject {
    @Published var isExpanded = false
    @Published var isDraggedOver = false
}

/// The space under the notch that takes a dragged file.
struct NotchFileDropView: View {
    @ObservedObject var state: NotchFileDropState
    let color: Color
    /// Where the closed notch tab sits, in this window's coordinates.
    let closedNotchTabFrame: CGRect
    let notchStripHeight: CGFloat
    let topFlareRadius: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: notchStripHeight)

            Label("Drop to ask about it", systemImage: "paperclip")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                        .fill(color.opacity(state.isDraggedOver ? 0.3 : 0))
                        .strokeBorder(
                            color.opacity(state.isDraggedOver ? 1 : 0.55),
                            style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                        )
                )
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 12)
                .opacity(state.isExpanded ? 1 : 0)
        }
        .padding(.horizontal, topFlareRadius)
        // Pure black, so there is no seam against the camera housing
        .background(Color.black)
        .clipShape(NotchExpansionShape(
            expansion: state.isExpanded ? 1 : 0,
            closedNotchTabFrame: closedNotchTabFrame,
            topFlareRadius: topFlareRadius
        ))
        .animation(.easeOut(duration: 0.12), value: state.isDraggedOver)
    }
}

/// The window content that receives the drop.
private final class FileDropTargetView: NSView {
    var onDraggedOverChanged: ((Bool) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDraggedOverChanged?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDraggedOverChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let fileURLs = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        guard !fileURLs.isEmpty else { return false }
        onFilesDropped?(fileURLs)
        return true
    }
}

/// Grows the drop space out of the notch and takes it back.
final class NotchFileDropZone {
    var onFilesDropped: (([URL]) -> Void)?

    private let state = NotchFileDropState()
    private var panel: NSPanel?
    private var orderOutWorkItem: DispatchWorkItem?
    private let topFlareRadius: CGFloat = 12
    /// How far below the notch it reaches, so the top edge of the screen never
    /// has to be touched.
    private let heightBelowNotch: CGFloat = 84
    private let closeDuration: TimeInterval = 0.18

    func show(
        in dropPanel: NSPanel,
        closedNotchTabFrame: NSRect,
        notchCenterX: CGFloat,
        screenTop: CGFloat,
        notchWidth: CGFloat,
        notchStripHeight: CGFloat,
        color: Color
    ) {
        remove()

        let windowSize = NSSize(
            width: max(340, notchWidth + 160) + topFlareRadius * 2,
            height: notchStripHeight + heightBelowNotch
        )
        let windowFrame = NSRect(
            x: (notchCenterX - windowSize.width / 2).rounded(),
            y: screenTop - windowSize.height,
            width: windowSize.width,
            height: windowSize.height
        )

        let hostingView = NSHostingView(rootView: NotchFileDropView(
            state: state,
            color: color,
            closedNotchTabFrame: CGRect(
                x: closedNotchTabFrame.minX - windowFrame.minX,
                y: 0,
                width: closedNotchTabFrame.width,
                height: closedNotchTabFrame.height
            ),
            notchStripHeight: notchStripHeight,
            topFlareRadius: topFlareRadius
        ))
        // The hosting view is not the content view, for the reason given on
        // setHostedContent
        hostingView.sizingOptions = []
        hostingView.safeAreaRegions = []
        hostingView.frame = NSRect(origin: .zero, size: windowSize)

        let targetView = FileDropTargetView(frame: NSRect(origin: .zero, size: windowSize))
        targetView.addSubview(hostingView)
        targetView.onDraggedOverChanged = { [weak self] isDraggedOver in
            self?.state.isDraggedOver = isDraggedOver
        }
        targetView.onFilesDropped = { [weak self] fileURLs in
            self?.close()
            self?.onFilesDropped?(fileURLs)
        }

        dropPanel.contentView = targetView
        dropPanel.setFrame(windowFrame, display: true)
        dropPanel.orderFrontRegardless()
        panel = dropPanel

        // One run loop turn later, so the closed shape is drawn before it grows
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel === dropPanel else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                self.state.isExpanded = true
            }
        }
    }

    /// Shrinks back into the notch.
    func close() {
        guard let panel, state.isExpanded else {
            remove()
            return
        }
        withAnimation(.easeIn(duration: closeDuration)) {
            state.isExpanded = false
        }
        let workItem = DispatchWorkItem { [weak self] in
            panel.orderOut(nil)
            self?.panel = nil
        }
        orderOutWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + closeDuration, execute: workItem)
    }

    private func remove() {
        orderOutWorkItem?.cancel()
        panel?.orderOut(nil)
        panel = nil
        state.isExpanded = false
        state.isDraggedOver = false
    }
}
