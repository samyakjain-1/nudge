//
//  ScreenDrawingView.swift
//  leanring-buddy
//
//  Draws a ScreenDrawing as marker strokes and handwriting over a dimmed screen,
//  the arrow pointer tracing one mark after another. It sits in the click-through
//  cursor overlay, so the user can still click whatever is underneath.
//

import SwiftUI

struct ScreenDrawingView: View {
    let screenDrawing: ScreenDrawing
    let markerColor: Color
    /// The open notch panel in this view's coordinates, which is left bright.
    let undimmedPanelFrame: CGRect?

    @State private var hasStartedDrawing = false
    @State private var drawingStartDate = Date()
    @State private var hasFinishedDrawing = false

    var body: some View {
        let penTimeline = screenDrawing.penTimeline

        ZStack(alignment: .topLeading) {
            dimLayer

            // Stops redrawing once everything is on screen
            TimelineView(.animation(paused: hasFinishedDrawing)) { timelineContext in
                let elapsedTime = hasFinishedDrawing
                    ? penTimeline.duration
                    : timelineContext.date.timeIntervalSince(drawingStartDate)

                ZStack(alignment: .topLeading) {
                    ForEach(Array(screenDrawing.marks.enumerated()), id: \.offset) { markIndex, mark in
                        markView(mark, progress: penTimeline.progress(ofStroke: markIndex, at: elapsedTime))
                    }

                    if elapsedTime < penTimeline.duration {
                        PenCursor(
                            color: markerColor,
                            tipPosition: penTimeline.penPosition(at: elapsedTime, returningTo: cursorRestingPointNow)
                        )
                    }
                }
                .frame(
                    width: screenDrawing.displayFrame.width,
                    height: screenDrawing.displayFrame.height,
                    alignment: .topLeading
                )
            }
        }
        .frame(
            width: screenDrawing.displayFrame.width,
            height: screenDrawing.displayFrame.height,
            alignment: .topLeading
        )
        .onAppear { hasStartedDrawing = true }
        .task {
            try? await Task.sleep(for: .seconds(penTimeline.duration))
            hasFinishedDrawing = true
        }
    }

    /// Where the pointer belongs when it is not drawing, which is where it flies back to.
    private var cursorRestingPointNow: CGPoint {
        screenDrawing.restingPoint(forMouseAt: NSEvent.mouseLocation)
    }

    /// Darkens the screen apart from what is being marked.
    private var dimLayer: some View {
        Color.black.opacity(0.55)
            .mask {
                ZStack(alignment: .topLeading) {
                    Rectangle()

                    ForEach(Array(screenDrawing.marks.enumerated()), id: \.offset) { _, mark in
                        spotlight(for: mark)
                    }
                    .blur(radius: 6)
                    .blendMode(.destinationOut)

                    ForEach(Array(screenDrawing.undimmedBoardFrames.enumerated()), id: \.offset) { _, boardFrame in
                        RoundedRectangle(cornerRadius: DS.CornerRadius.large)
                            .frame(width: boardFrame.width, height: boardFrame.height)
                            .offset(x: boardFrame.minX, y: boardFrame.minY)
                            .blendMode(.destinationOut)
                    }

                    if let undimmedPanelFrame {
                        RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                            .frame(width: undimmedPanelFrame.width, height: undimmedPanelFrame.height)
                            .offset(x: undimmedPanelFrame.minX, y: undimmedPanelFrame.minY)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            }
            .opacity(hasStartedDrawing ? 1 : 0)
            .animation(.easeOut(duration: 0.35), value: hasStartedDrawing)
    }

    /// The bright patch left around what a mark is about. Notes have none, as
    /// white writing reads best on the dimmed screen.
    @ViewBuilder
    private func spotlight(for mark: ScreenDrawingMark) -> some View {
        switch mark.kind {
        case .circle:
            let loopBounds = MarkerStrokes.loopBounds(around: MarkerStrokes.box(mark.start, mark.end))
            Ellipse()
                .frame(width: loopBounds.width, height: loopBounds.height)
                .offset(x: loopBounds.minX, y: loopBounds.minY)
        case .underline:
            // The thing underlined is above the line
            let box = MarkerStrokes.box(mark.start, mark.end)
            RoundedRectangle(cornerRadius: 8)
                .frame(width: box.width + 12, height: box.height + 34)
                .offset(x: box.minX - 6, y: box.minY - 30)
        case .arrow:
            // An arrow into something already circled needs no patch of its own
            if !isNearACircledArea(mark.end) {
                Ellipse()
                    .frame(width: 56, height: 44)
                    .offset(x: mark.end.x - 28, y: mark.end.y - 22)
            }
        case .note:
            EmptyView()
        }
    }

    private func isNearACircledArea(_ point: CGPoint) -> Bool {
        screenDrawing.marks.contains { mark in
            guard mark.kind == .circle else { return false }
            let loopBounds = MarkerStrokes.loopBounds(around: MarkerStrokes.box(mark.start, mark.end))
            return loopBounds.insetBy(dx: -30, dy: -30).contains(point)
        }
    }

    @ViewBuilder
    private func markView(_ mark: ScreenDrawingMark, progress: CGFloat) -> some View {
        if case .note(let words) = mark.kind {
            let noteOrigin = screenDrawing.writingOrigin(of: mark, words: words)

            Text(words)
                .font(.custom(ScreenDrawing.handwritingFontName, size: ScreenDrawing.handwritingFontSize))
                .foregroundColor(.white)
                .fixedSize()
                // Uncovered from left to right, as the pointer passes
                .mask(alignment: .leading) {
                    Rectangle()
                        .scaleEffect(x: progress, anchor: .leading)
                }
                .shadow(color: .black.opacity(0.8), radius: 3)
                .offset(x: noteOrigin.x, y: noteOrigin.y)
        } else {
            MarkerStrokes.path(for: mark)
                .trim(from: 0, to: progress)
                .stroke(markerColor, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.45), radius: 2)
                // A round line cap would otherwise show as a dot before its turn
                .opacity(progress > 0 ? 1 : 0)
        }
    }
}

extension ScreenDrawing {
    static let handwritingFontName = "BradleyHandITCTT-Bold"
    static let handwritingFontSize: CGFloat = 26

    var penTimeline: PenTimeline {
        let penPaths = marks.map { mark in
            if case .note(let words) = mark.kind {
                let origin = writingOrigin(of: mark, words: words)
                return PenTimeline.writingPath(
                    from: CGPoint(x: origin.x, y: origin.y + Self.handwritingFontSize * 0.75),
                    width: writingWidth(of: words)
                )
            }
            return MarkerStrokes.path(for: mark)
        }
        return PenTimeline(penPaths: penPaths, restingPoint: penRestingPoint, maximumDuration: 8)
    }

    /// The pointer trails a little below and to the right of the mouse.
    func restingPoint(forMouseAt mouseLocation: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(mouseLocation.x - displayFrame.minX + 35, 0), displayFrame.width),
            y: min(max(displayFrame.maxY - mouseLocation.y + 25, 0), displayFrame.height)
        )
    }

    fileprivate func writingWidth(of words: String) -> CGFloat {
        let font = NSFont(name: Self.handwritingFontName, size: Self.handwritingFontSize)
            ?? .systemFont(ofSize: Self.handwritingFontSize)
        return ceil((words as NSString).size(withAttributes: [.font: font]).width)
    }

    /// The top-left corner of a note's writing, kept on screen when Claude puts
    /// it near the right edge.
    fileprivate func writingOrigin(of mark: ScreenDrawingMark, words: String) -> CGPoint {
        CGPoint(
            x: max(8, min(mark.start.x, displayFrame.width - writingWidth(of: words) - 8)),
            y: mark.start.y - Self.handwritingFontSize * 0.7
        )
    }
}

/// Builds strokes that look drawn by hand. Any wobble comes from the coordinates,
/// so a mark looks the same every time the view redraws.
private enum MarkerStrokes {
    static func box(_ firstCorner: CGPoint, _ oppositeCorner: CGPoint) -> CGRect {
        CGRect(
            x: min(firstCorner.x, oppositeCorner.x),
            y: min(firstCorner.y, oppositeCorner.y),
            width: abs(oppositeCorner.x - firstCorner.x),
            height: abs(oppositeCorner.y - firstCorner.y)
        )
    }

    /// The area inside the loop drawn around a box.
    static func loopBounds(around box: CGRect) -> CGRect {
        let radiusX = box.width * 0.62 + 10
        let radiusY = box.height * 0.7 + 8
        return CGRect(x: box.midX - radiusX, y: box.midY - radiusY, width: radiusX * 2, height: radiusY * 2)
    }

    static func path(for mark: ScreenDrawingMark) -> Path {
        switch mark.kind {
        case .circle:
            return loop(around: box(mark.start, mark.end))
        case .underline:
            return curve(from: mark.start, to: mark.end, bowFraction: 0.03).path
        case .arrow:
            return arrow(from: mark.start, to: mark.end)
        case .note:
            return Path()
        }
    }

    /// Slightly more than one turn around, drifting outwards so the two ends
    /// cross instead of meeting exactly.
    private static func loop(around box: CGRect) -> Path {
        let bounds = loopBounds(around: box)
        let segmentCount = 56
        let startAngle = -2.4
        let sweep = 2 * Double.pi + 0.6
        var path = Path()

        for segment in 0...segmentCount {
            let progress = Double(segment) / Double(segmentCount)
            let angle = startAngle + sweep * progress
            let wobble = 1 + 0.03 * sin(angle * 3 + Double(box.minX)) + 0.07 * (progress - 0.5)
            let point = CGPoint(
                x: bounds.midX + CGFloat(cos(angle) * wobble) * bounds.width / 2,
                y: bounds.midY + CGFloat(sin(angle) * wobble) * bounds.height / 2
            )
            if segment == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }

    private static func curve(from start: CGPoint, to end: CGPoint, bowFraction: CGFloat) -> (path: Path, controlPoint: CGPoint) {
        let controlPoint = CGPoint(
            x: (start.x + end.x) / 2 + (end.y - start.y) * bowFraction,
            y: (start.y + end.y) / 2 - (end.x - start.x) * bowFraction
        )
        var path = Path()
        path.move(to: start)
        path.addQuadCurve(to: end, control: controlPoint)
        return (path, controlPoint)
    }

    /// A curved shaft, then the head, so the head is drawn last.
    private static func arrow(from tail: CGPoint, to tip: CGPoint) -> Path {
        let shaft = curve(from: tail, to: tip, bowFraction: 0.16)
        var path = shaft.path

        // The head follows the direction the curve arrives from
        let arrivalAngle = atan2(tip.y - shaft.controlPoint.y, tip.x - shaft.controlPoint.x)
        let headLength = min(22, max(10, hypot(tip.x - tail.x, tip.y - tail.y) * 0.35))

        func headEnd(turnedBy turnAngle: CGFloat) -> CGPoint {
            CGPoint(
                x: tip.x - cos(arrivalAngle + turnAngle) * headLength,
                y: tip.y - sin(arrivalAngle + turnAngle) * headLength
            )
        }

        path.move(to: headEnd(turnedBy: 0.5))
        path.addLine(to: tip)
        path.addLine(to: headEnd(turnedBy: -0.5))
        return path
    }
}
