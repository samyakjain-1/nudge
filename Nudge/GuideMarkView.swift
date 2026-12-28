//
//  GuideMarkView.swift
//  Nudge
//
//  Draws the current mark of an explanation over Nudge's windows, with the arrow
//  pointer tracing it. It sits in the click-through cursor overlay.
//

import SwiftUI

struct GuideMarkView: View {
    @ObservedObject var player: GuidePlayer
    /// The screen this overlay covers, in AppKit coordinates.
    let screenFrame: CGRect
    let markerColor: Color
    @AppStorage(BoardStyle.storageKey) private var boardStyle: BoardStyle = .chalk

    var body: some View {
        if let mark = player.mark {
            TimelineView(.animation) { timelineContext in
                markView(mark, elapsedTime: timelineContext.date.timeIntervalSince(mark.startDate))
            }
            .frame(width: screenFrame.width, height: screenFrame.height, alignment: .topLeading)
            .allowsHitTesting(false)
            .id(mark.number)
        }
    }

    /// The overlay counts down from the screen's top-left corner.
    private func overlayFrame(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX - screenFrame.minX, y: screenFrame.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    private func markView(_ mark: GuideMark, elapsedTime: TimeInterval) -> some View {
        let targetFrame = overlayFrame(mark.target.frame)
        let lineFrames = mark.target.lineFrames.map(overlayFrame)
        let departurePoint = CGPoint(
            x: mark.departurePoint.x - screenFrame.minX,
            y: screenFrame.maxY - mark.departurePoint.y
        )
        // Parts of a model are pointed at, and lit up in the model itself
        let kind = mark.target.shape == .part ? GuideCue.Kind.point : mark.kind
        let strokePath = Self.strokePath(kind: kind, shape: mark.target.shape, around: targetFrame, lineFrames: lineFrames)
        // The highlighter is as wide as one line of what it goes over
        let highlightedLineHeight = lineFrames.first?.height ?? targetFrame.height
        let isWriting = mark.target.shape == .writing || mark.target.shape == .screenText
        let penTimeline = PenTimeline(penPaths: [strokePath], restingPoint: departurePoint, maximumDuration: 1.1)
        let progress = penTimeline.progress(ofStroke: 0, at: elapsedTime)

        // Words on a board are marked like its own pen would, or white is lost on paper
        let inkColor = mark.target.shape == .writing ? boardStyle.penColor(arrowColor: markerColor) : markerColor

        return ZStack(alignment: .topLeading) {
            switch kind {
            case .highlight where isWriting:
                strokePath
                    .trim(from: 0, to: progress)
                    .stroke(DS.Colors.highlighterYellow.opacity(0.4), style: StrokeStyle(lineWidth: highlightedLineHeight + 4, lineCap: .butt))
            case .point:
                pulsingRing(at: CGPoint(x: targetFrame.midX, y: targetFrame.midY), elapsedTime: elapsedTime, color: inkColor)
            default:
                strokePath
                    .trim(from: 0, to: progress)
                    .stroke(kind == .highlight ? DS.Colors.highlighterYellow : inkColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    .shadow(color: .black.opacity(0.45), radius: 2)
                    // A round line cap would otherwise show as a dot before its turn
                    .opacity(progress > 0 ? 1 : 0)
            }

            // Stays where the stroke ended
            PenCursor(
                color: inkColor,
                tipPosition: penTimeline.penPosition(at: elapsedTime, returningTo: strokePath.currentPoint)
            )
        }
    }

    private func pulsingRing(at center: CGPoint, elapsedTime: TimeInterval, color: Color) -> some View {
        let pulse = CGFloat((elapsedTime * 0.9).truncatingRemainder(dividingBy: 1))
        return Circle()
            .stroke(color, lineWidth: 2.5)
            .frame(width: 16 + pulse * 30, height: 16 + pulse * 30)
            .opacity(Double(1 - pulse))
            .position(center)
    }

    static func strokePath(
        kind: GuideCue.Kind,
        shape: GuideTarget.Shape,
        around targetFrame: CGRect,
        lineFrames: [CGRect] = []
    ) -> Path {
        var path = Path()
        if kind == .point {
            path.move(to: CGPoint(x: targetFrame.midX, y: targetFrame.midY))
            return path
        }
        // A loop or a line would cut across a window, so it is framed instead
        if shape == .window {
            let outline = targetFrame.insetBy(dx: -5, dy: -5)
            path.addRoundedRect(in: outline, cornerSize: CGSize(width: 12, height: 12))
            return path
        }
        if kind == .circle {
            return MarkerStrokes.loop(around: targetFrame.insetBy(dx: 2, dy: 1))
        }
        // One stroke for each line, in reading order
        for lineFrame in lineFrames.isEmpty ? [targetFrame] : lineFrames {
            if kind == .underline {
                path.move(to: CGPoint(x: lineFrame.minX - 2, y: lineFrame.maxY + 2))
                path.addQuadCurve(
                    to: CGPoint(x: lineFrame.maxX + 4, y: lineFrame.maxY + 1),
                    control: CGPoint(x: lineFrame.midX, y: lineFrame.maxY + 6)
                )
            } else {
                path.move(to: CGPoint(x: lineFrame.minX - 4, y: lineFrame.midY))
                path.addLine(to: CGPoint(x: lineFrame.maxX + 4, y: lineFrame.midY))
            }
        }
        return path
    }
}
