//
//  StickyNoteWindows.swift
//  Nudge
//
//  Paper sticky notes, each in its own small window. They stay until closed, and
//  can be dragged.
//

import AppKit
import SwiftUI

@MainActor
final class StickyNoteWindowManager {
    /// The notes on screen, oldest first.
    private(set) var panels: [FloatingPanel] = []

    private let maximumNoteCount = 8
    private let paperWidth: CGFloat = 190
    private let smallestPaperHeight: CGFloat = 108
    /// Clear space around the paper, so its tilt and shadow are not cut off.
    private let windowMargin: CGFloat = 20
    private let fontSize: CGFloat = 20
    private var noteNumber = 0

    /// Adds notes beside the frames they are about, given in AppKit screen coordinates,
    /// keeping off the frames of other windows of Nudge's.
    func show(_ notes: [(words: String, targetFrame: CGRect?)], on screen: NSScreen, avoiding otherFrames: [CGRect] = []) {
        // The oldest make way when there are too many
        while !panels.isEmpty && panels.count + notes.count > maximumNoteCount {
            close(panels[0])
        }

        let paperSizes = notes.map { paperSize(for: $0.words) }
        let paperFrames = StickyNotePlacement.frames(
            noteSizes: paperSizes,
            targetFrames: notes.map(\.targetFrame),
            within: screen.visibleFrame.insetBy(dx: windowMargin, dy: windowMargin),
            avoiding: panels.map { $0.frame.insetBy(dx: windowMargin, dy: windowMargin) } + otherFrames
        )

        let paperColors = [DS.Colors.noteYellow, DS.Colors.notePink, DS.Colors.noteBlue, DS.Colors.noteGreen]
        let tiltAngles: [Double] = [-3, 2.5, -1.5, 3]

        for (index, note) in notes.enumerated() {
            let panel = FloatingPanel.make()
            panel.hasShadow = false
            panel.onEscape = { [weak self, weak panel] in
                if let panel { self?.close(panel) }
            }

            let noteView = StickyNoteView(
                words: note.words,
                fontSize: fontSize,
                paperSize: paperSizes[index],
                paperColor: paperColors[noteNumber % paperColors.count],
                tiltDegrees: tiltAngles[noteNumber % tiltAngles.count],
                appearDelay: Double(index) * 0.35,
                onClose: { [weak self, weak panel] in
                    if let panel { self?.close(panel) }
                }
            )
            .padding(windowMargin)

            panel.setHostedContent(FloatingPanelHostingView(rootView: AnyView(noteView)))
            panel.setFrame(paperFrames[index].insetBy(dx: -windowMargin, dy: -windowMargin), display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
            noteNumber += 1
        }
    }

    func closeAll() {
        panels.forEach(close)
    }

    private func close(_ panel: FloatingPanel) {
        panel.orderOut(nil)
        panel.contentView = nil
        panels.removeAll { $0 === panel }
    }

    private func paperSize(for words: String) -> CGSize {
        let font = NSFont(name: ChalkboardLayout.fontName, size: fontSize) ?? .systemFont(ofSize: fontSize)
        let textBounds = (words as NSString).boundingRect(
            with: CGSize(width: paperWidth - 28, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        // Room above the writing for the close button
        return CGSize(width: paperWidth, height: max(smallestPaperHeight, ceil(textBounds.height) + 48))
    }
}

private struct StickyNoteView: View {
    let words: String
    let fontSize: CGFloat
    let paperSize: CGSize
    let paperColor: Color
    let tiltDegrees: Double
    let appearDelay: Double
    let onClose: () -> Void

    @State private var hasAppeared = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            // Under the paper and not tilted, as AppKit views don't rotate
            WindowDragArea()

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(paperColor)
                    .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 3)

                Text(words)
                    .font(.custom(ChalkboardLayout.fontName, size: fontSize))
                    .foregroundColor(DS.Colors.noteInk)
                    .padding(.horizontal, 14)
                    .padding(.top, 30)
                    .frame(width: paperSize.width, alignment: .leading)
            }
            .rotationEffect(.degrees(tiltDegrees))
            .allowsHitTesting(false)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(DS.Colors.noteInk)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.black.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .accessibilityLabel("Close note")
            .padding(6)
        }
        .frame(width: paperSize.width, height: paperSize.height)
        // Dropped onto the screen one after another
        .scaleEffect(hasAppeared ? 1 : 1.25)
        .opacity(hasAppeared ? 1 : 0)
        .animation(.spring(response: 0.35, dampingFraction: 0.7).delay(appearDelay), value: hasAppeared)
        .onAppear { hasAppeared = true }
    }
}
