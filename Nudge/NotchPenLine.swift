//
//  NotchPenLine.swift
//  Nudge
//
//  A new board is drawn out of the notch: a pen line runs from under it to the
//  board, with the arrow's face at the end of the pen, and is gone a moment
//  later. It is in a window that takes no clicks, and is left out of screenshots.
//

import AppKit
import SwiftUI

@MainActor
final class NotchPenLineController {
    private static let drawingSeconds: TimeInterval = 0.6
    /// Room around the line's ends for its curve and the face.
    private static let margin: CGFloat = 70
    /// A board closer to the notch than this has no room for a line.
    private static let minimumDistance: CGFloat = 70

    private var panel: NSPanel?
    private var removalTask: Task<Void, Never>?

    /// Draws the line to the middle of a board's top edge.
    /// - Returns: How long it takes to get there, or zero if none is drawn.
    func draw(to boardFrame: CGRect, color: Color) -> TimeInterval {
        remove()
        let boardTop = CGPoint(x: boardFrame.midX, y: boardFrame.maxY)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: boardFrame.midX, y: boardFrame.midY)) })
        else { return 0 }

        // Just under the notch or the menu bar
        let notchBottom = CGPoint(x: screen.frame.midX, y: screen.visibleFrame.maxY)
        guard hypot(boardTop.x - notchBottom.x, boardTop.y - notchBottom.y) >= Self.minimumDistance else { return 0 }

        let lineBounds = CGRect(origin: notchBottom, size: .zero)
            .union(CGRect(origin: boardTop, size: .zero))
            .insetBy(dx: -Self.margin, dy: -Self.margin)
        // SwiftUI counts down from the top of the window
        func inWindow(_ screenPoint: CGPoint) -> CGPoint {
            CGPoint(x: screenPoint.x - lineBounds.minX, y: lineBounds.maxY - screenPoint.y)
        }

        let penLinePanel = NSPanel(
            contentRect: lineBounds,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        penLinePanel.level = .statusBar
        penLinePanel.isOpaque = false
        penLinePanel.backgroundColor = .clear
        penLinePanel.hasShadow = false
        penLinePanel.ignoresMouseEvents = true
        penLinePanel.hidesOnDeactivate = false
        penLinePanel.isReleasedWhenClosed = false
        penLinePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        penLinePanel.setHostedContent(NSHostingView(rootView: NotchPenLineView(
            start: inWindow(notchBottom),
            end: inWindow(boardTop),
            color: color,
            drawingSeconds: Self.drawingSeconds
        )))
        penLinePanel.orderFrontRegardless()
        panel = penLinePanel

        removalTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.drawingSeconds + 0.5))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.35
                penLinePanel.animator().alphaValue = 0
            }
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            self?.remove()
        }
        return Self.drawingSeconds
    }

    private func remove() {
        removalTask?.cancel()
        removalTask = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

private struct NotchPenLineView: View {
    let start: CGPoint
    let end: CGPoint
    let color: Color
    let drawingSeconds: TimeInterval

    @State private var progress: CGFloat = 0

    var body: some View {
        PenLineFrame(start: start, end: end, color: color, progress: progress)
            .onAppear {
                withAnimation(.easeInOut(duration: drawingSeconds)) { progress = 1 }
            }
    }
}

/// The line as far as it has got. Animatable, so the face follows the curve
/// rather than cutting straight across.
private struct PenLineFrame: View, Animatable {
    let start: CGPoint
    let end: CGPoint
    let color: Color
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private var firstControl: CGPoint {
        CGPoint(x: start.x - 40, y: start.y + (end.y - start.y) * 0.6)
    }

    private var secondControl: CGPoint {
        CGPoint(x: end.x + 50, y: end.y - (end.y - start.y) * 0.5)
    }

    var body: some View {
        let curve = Path { path in
            path.move(to: start)
            path.addCurve(to: end, control1: firstControl, control2: secondControl)
        }
        let drawnCurve = curve.trimmedPath(from: 0, to: progress)
        // Where the pen has got to, which is by length along the curve
        let penPosition = drawnCurve.currentPoint ?? start
        return ZStack(alignment: .topLeading) {
            drawnCurve
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            NudgeBuddyView(color: color, size: 26)
                // Its tip, not its middle, is where the pen is
                .offset(x: penPosition.x - 1, y: penPosition.y - 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
