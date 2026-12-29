//
//  ChalkboardWindow.swift
//  Nudge
//
//  The drawing boards, chalk or paper: floating windows that stay up until they are closed.
//  They can be dragged, and take no focus from the app the user is working in.
//

import AppKit
import SwiftUI

/// Opens, replaces and closes the chalkboards.
@MainActor
final class ChalkboardWindowManager {
    /// A board that is up.
    private final class OpenBoard {
        let panel: FloatingPanel
        var content: ChalkboardContent
        var penColor: Color
        /// Where the board was last put, to tell whether the user has dragged it.
        /// Nil once they have, so that it stays where they want it.
        var placedOrigin: CGPoint?
        /// How large it was last put up, so a new version does not outgrow its space.
        var scale: CGFloat = 1
        /// Set when the board had to be narrower than its content would like.
        var narrowedWidth: CGFloat?
        /// What is on the board, and its size before scaling.
        var layout: ChalkboardLayout?
        var boardSize: CGSize = .zero
        let explanationProgress = ExplanationProgress()

        var hasBeenDragged: Bool { panel.frame.origin != placedOrigin }

        init(panel: FloatingPanel, content: ChalkboardContent, penColor: Color) {
            self.panel = panel
            self.content = content
            self.penColor = penColor
        }
    }

    /// The same board laid out at different widths, the preferred one first, for
    /// spaces the preferred one won't fit.
    private struct BoardVariants {
        let widths: [CGFloat]
        let layouts: [ChalkboardLayout]
        let sizes: [CGSize]

        init(content: ChalkboardContent, availableWidth: CGFloat, contentPadding: CGFloat) {
            let preferredWidth = ChalkboardLayout.preferredBoardWidth(for: content)
            var widths: [CGFloat] = []
            for width in [preferredWidth, 760, 560] where width <= preferredWidth {
                let widthOnThisScreen = min(width, availableWidth * 0.9)
                if !widths.contains(widthOnThisScreen) { widths.append(widthOnThisScreen) }
            }
            let layouts = widths.map { ChalkboardLayout(content: content, width: $0 - contentPadding * 2) }
            self.widths = widths
            self.layouts = layouts
            sizes = zip(widths, layouts).map { CGSize(width: $0, height: $1.height + contentPadding * 2) }
        }
    }

    /// The boards on screen, oldest first.
    private var openBoards: [OpenBoard] = []
    private let penLine = NotchPenLineController()
    var panels: [NSPanel] { openBoards.map(\.panel) }
    var openContents: [ChalkboardContent] { openBoards.map(\.content) }
    /// Called after the user closes a board themselves.
    var onBoardClosedByUser: (() -> Void)?

    /// More than this leaves no room to read any of them.
    private let maximumBoardCount = 6
    private let contentPadding: CGFloat = 34

    /// What is up right now and where, for Claude. The boards are in the
    /// screenshots too, but these positions are exact.
    func descriptionForClaude(in screenCaptures: [CompanionScreenCapture]) -> String {
        guard !openBoards.isEmpty else { return "no boards are up right now." }
        let descriptions = openBoards.map { openBoard in
            var lines = ["[BOARD]"] + openBoard.content.writtenLines + ["[/BOARD]"]
            if openBoard.hasBeenDragged { lines.append("(they dragged this one to where they want it)") }
            lines += positionLines(for: openBoard, in: screenCaptures)
            return lines.joined(separator: "\n")
        }
        return "boards that are up right now, oldest first, with where things on them are in screenshot pixels:\n\n"
            + descriptions.joined(separator: "\n\n")
    }

    /// Where the board, its writing and the parts of its graphs are in a screenshot.
    private func positionLines(for board: OpenBoard, in screenCaptures: [CompanionScreenCapture]) -> [String] {
        let boardFrame = board.panel.frame
        let boardCenter = CGPoint(x: boardFrame.midX, y: boardFrame.midY)
        guard let layout = board.layout,
              let captureIndex = screenCaptures.firstIndex(where: { $0.displayFrame.contains(boardCenter) }) else { return [] }
        let capture = screenCaptures[captureIndex]
        let pixelsPerPointAcross = CGFloat(capture.screenshotWidthInPixels) / capture.displayFrame.width
        let pixelsPerPointDown = CGFloat(capture.screenshotHeightInPixels) / capture.displayFrame.height

        // From the board's own points, which count down from its top-left corner
        func pixelX(_ layoutX: CGFloat) -> Int {
            let screenX = boardFrame.minX + (layoutX + contentPadding) * board.scale
            return Int(((screenX - capture.displayFrame.minX) * pixelsPerPointAcross).rounded())
        }
        func pixelY(_ layoutY: CGFloat) -> Int {
            let screenY = boardFrame.maxY - (layoutY + contentPadding) * board.scale
            return Int(((capture.displayFrame.maxY - screenY) * pixelsPerPointDown).rounded())
        }
        func pixels(_ point: CGPoint) -> String { "\(pixelX(point.x)),\(pixelY(point.y))" }

        let topLeft = CGPoint(x: -contentPadding, y: -contentPadding)
        let bottomRight = CGPoint(x: board.boardSize.width - contentPadding, y: board.boardSize.height - contentPadding)
        var lines = ["this board covers \(pixels(topLeft)) to \(pixels(bottomRight))"
            + (screenCaptures.count > 1 ? " on screen\(captureIndex + 1)" : "")]

        for graph in layout.graphs {
            // Past this many it is a pattern, and the list only gets in the way
            let maximumPointCount = 12
            var parts = [
                "marks along x: " + graph.positionTicks.map { "\($0.label) at x \(pixelX($0.x))" }.joined(separator: ", "),
                "marks along y: " + graph.valueTicks.map { "\($0.label) at y \(pixelY($0.y))" }.joined(separator: ", ")
            ]
            if !graph.zeroCrossings.isEmpty {
                parts.append("the curve meets zero at " + graph.zeroCrossings.prefix(maximumPointCount).map(pixels).joined(separator: " and "))
            }
            if !graph.turningPoints.isEmpty {
                parts.append("its peaks and dips are at " + graph.turningPoints.prefix(maximumPointCount).map(pixels).joined(separator: " and "))
            }
            lines.append("graph \(graph.heading): " + parts.joined(separator: "; "))
        }

        let writings: [String] = layout.elements.compactMap { element in
            guard case .writing(let text, let frame, _, _, let alignment) = element,
                  !layout.graphs.contains(where: { $0.cell.contains(CGPoint(x: frame.midX, y: frame.midY)) }) else { return nil }
            // Writing that starts at the left does not fill its frame
            let writtenWidth = alignment == .leading ? min(frame.width, layout.writtenWidth(of: element)) : frame.width
            return "\"\(text)\" \(pixels(CGPoint(x: frame.minX + writtenWidth / 2, y: frame.midY)))"
        }
        if !writings.isEmpty {
            lines.append("centers of its writing: " + writings.joined(separator: ", "))
        }
        return lines
    }

    /// Where some words are on a board, in AppKit screen coordinates. The newest
    /// board is looked at first.
    func screenFrame(ofWords words: String, isWholeWritingOnly: Bool) -> CGRect? {
        for board in openBoards.reversed() {
            guard let layoutFrame = board.layout?.frame(ofWords: words, isWholeWritingOnly: isWholeWritingOnly) else { continue }
            let boardFrame = board.panel.frame
            return CGRect(
                x: boardFrame.minX + (layoutFrame.minX + contentPadding) * board.scale,
                y: boardFrame.maxY - (layoutFrame.maxY + contentPadding) * board.scale,
                width: layoutFrame.width * board.scale,
                height: layoutFrame.height * board.scale
            )
        }
        return nil
    }

    /// The frames of the boards that have one of these points on them.
    func boardFrames(containingAnyOf screenPoints: [CGPoint]) -> [CGRect] {
        openBoards.map(\.panel.frame).filter { boardFrame in screenPoints.contains { boardFrame.contains($0) } }
    }

    /// Takes down the boards that are to be closed, then puts up one for each
    /// content. One with the title of a board that is up is a new version of it.
    /// - Parameters:
    ///   - titlesToClose: Titles of boards to take down, or "all".
    ///   - keptAreas: What on screen the boards should not cover.
    ///   - isAlreadyDrawn: Shows the boards finished instead of drawing them.
    ///   - maximumDrawingSeconds: The longest the pointer spends drawing them.
    /// - Returns: How long the drawing takes.
    @discardableResult
    func show(
        _ requestedContents: [ChalkboardContent],
        closing titlesToClose: [String] = [],
        on screen: NSScreen,
        penColor: Color,
        keptAreas: [CGRect] = [],
        isAlreadyDrawn: Bool = false,
        maximumDrawingSeconds: TimeInterval = 10
    ) -> TimeInterval {
        progressesOfBoardsLastShown = []
        let contents = Array(requestedContents.prefix(maximumBoardCount))
        let boards = boardsToShow(contents, closing: titlesToClose, penColor: penColor)
        guard !boards.isEmpty else {
            NudgeLog.record("chalkboards up: \(openBoards.count)")
            return 0
        }
        let otherBoards = openBoards.filter { openBoard in !boards.contains { $0 === openBoard } }
        // Boards that were not up yet, for the pen line from the notch
        let appearingBoards = boards.filter { !$0.panel.isVisible }

        let availableArea = screen.visibleFrame
        let otherScreenAreas = NSScreen.screens.filter { $0 != screen }.map(\.visibleFrame)
        func variants(of board: OpenBoard) -> BoardVariants {
            BoardVariants(content: board.content, availableWidth: availableArea.width, contentPadding: contentPadding)
        }

        // New versions stay put, unless asked to move or they would cover something
        // and the user has not put them there themselves
        var occupiedFrames = otherBoards.map(\.panel.frame)
        var boardsToPlace: [OpenBoard] = []
        var framesToLeave: [CGRect] = []
        for board in boards {
            guard board.panel.isVisible else {
                boardsToPlace.append(board)
                continue
            }
            let boardVariants = variants(of: board)
            let staying = stayingPlacement(of: board, variants: boardVariants, on: screen)
            if board.content.isMoveRequested {
                framesToLeave.append(board.panel.frame)
                boardsToPlace.append(board)
            } else if board.hasBeenDragged || !(keptAreas + occupiedFrames).contains(where: { $0.intersects(staying.frame) }) {
                let wasDragged = board.hasBeenDragged
                apply(staying, to: board, variants: boardVariants)
                if wasDragged { board.placedOrigin = nil }
                occupiedFrames.append(staying.frame)
            } else {
                boardsToPlace.append(board)
            }
        }

        if !boardsToPlace.isEmpty {
            func arrange(_ boards: [OpenBoard], avoiding areas: [CGRect]) -> [ChalkboardPlacer.Placement] {
                ChalkboardPlacer.placeTogether(
                    boards: boards.map { variants(of: $0).sizes },
                    screenArea: availableArea,
                    otherScreenAreas: otherScreenAreas,
                    keptAreas: areas
                )
            }
            func isRoomy(_ placements: [ChalkboardPlacer.Placement]) -> Bool {
                placements.allSatisfy { $0.isClearOfKeptAreas && $0.scale >= ChalkboardPlacer.comfortableScale }
            }
            func isClear(_ placements: [ChalkboardPlacer.Placement]) -> Bool {
                placements.allSatisfy(\.isClearOfKeptAreas)
            }

            var arrangedBoards = boardsToPlace
            var placements = arrange(boardsToPlace, avoiding: keptAreas + occupiedFrames + framesToLeave)

            // Little room beside the boards that are up: move those over too, except
            // any the user has placed
            let movableBoards = openBoards.filter { openBoard in
                openBoard.panel.isVisible && !openBoard.hasBeenDragged && !boardsToPlace.contains { $0 === openBoard }
            }
            if !isRoomy(placements), !movableBoards.isEmpty {
                let immovableFrames = openBoards
                    .filter { $0.panel.isVisible && $0.hasBeenDragged && !$0.content.isMoveRequested }
                    .map(\.panel.frame)
                let allBoards = openBoards.filter { openBoard in
                    (movableBoards + boardsToPlace).contains { $0 === openBoard }
                }
                let rearranged = arrange(allBoards, avoiding: keptAreas + immovableFrames + framesToLeave)
                let smallestScale = placements.map(\.scale).min() ?? 0
                if isClear(rearranged), !isClear(placements) || (rearranged.map(\.scale).min() ?? 0) > smallestScale {
                    arrangedBoards = allBoards
                    placements = rearranged
                }
            }

            // A board too large to clear its old spot can still clear what matters
            if !isClear(placements), !framesToLeave.isEmpty, !keptAreas.isEmpty {
                let overlappingOldSpot = arrange(arrangedBoards, avoiding: keptAreas + occupiedFrames)
                if isClear(overlappingOldSpot) { placements = overlappingOldSpot }
            }

            for (board, placement) in zip(arrangedBoards, placements) {
                apply(placement, to: board, variants: variants(of: board))
            }
            NudgeLog.record("chalkboards placed: \(placements.count) at \(placements.map { "\(Int($0.scale * 100))%" }.joined(separator: ", ")) size, "
                + (isClear(placements) ? "clear of what was kept" : "no room to stay clear"))
        }

        var penLineDuration: TimeInterval = 0
        if !isAlreadyDrawn, let firstBoard = appearingBoards.first {
            penLineDuration = penLine.draw(to: firstBoard.panel.frame, color: firstBoard.penColor)
            if penLineDuration > 0 {
                appearingBoards.forEach { fadeIn($0.panel, after: penLineDuration * 0.7) }
            }
        }
        let drawingDuration = isAlreadyDrawn
            ? drawInTurn([], others: otherBoards + boards, maximumDrawingSeconds: maximumDrawingSeconds)
            : drawInTurn(boards, others: otherBoards, startingAfter: penLineDuration, maximumDrawingSeconds: maximumDrawingSeconds)
        NudgeLog.record("chalkboards up: \(openBoards.count)")
        progressesOfBoardsLastShown = boards.map(\.explanationProgress)
        return drawingDuration
    }

    /// Called when the user asks to hear more about a flowchart box.
    var onBoxAskedAbout: ((_ boxLabel: String, _ boardTitle: String?) -> Void)?

    /// The lines of the boards the last reply put up or changed.
    private(set) var progressesOfBoardsLastShown: [ExplanationProgress] = []

    func progresses(ofBoardsContaining points: [CGPoint]) -> [ExplanationProgress] {
        openBoards
            .filter { board in points.contains { board.panel.frame.contains($0) } }
            .map(\.explanationProgress)
    }

    func closeAll() {
        openBoards.forEach(close)
    }

    /// Takes these boards down by fading them out. They stop counting as up at
    /// once, so nothing is placed around them or saved with them meanwhile.
    func fadeOut(_ panelsToFade: [NSPanel], seconds: TimeInterval) {
        let fadingBoards = openBoards.filter { openBoard in panelsToFade.contains(openBoard.panel) }
        openBoards.removeAll { openBoard in fadingBoards.contains { $0 === openBoard } }

        for board in fadingBoards {
            let fadingPanel = board.panel
            fadingPanel.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = seconds
                fadingPanel.animator().alphaValue = 0
            }, completionHandler: {
                fadingPanel.orderOut(nil)
                fadingPanel.contentView = nil
            })
        }
    }

    /// Finds the open board each content belongs on, opens new ones for the rest
    /// and closes the ones that are no longer wanted.
    private func boardsToShow(
        _ contents: [ChalkboardContent],
        closing titlesToClose: [String],
        penColor: Color
    ) -> [OpenBoard] {
        var boardsByContentIndex: [Int: OpenBoard] = [:]
        func isInUse(_ openBoard: OpenBoard) -> Bool {
            boardsByContentIndex.values.contains { $0 === openBoard }
        }
        for (contentIndex, content) in contents.enumerated() {
            boardsByContentIndex[contentIndex] = openBoards.first { content.isNewVersion(of: $0.content) && !isInUse($0) }
        }

        let lowercasedTitlesToClose = titlesToClose.map { $0.lowercased() }
        let boardsToClose = openBoards.filter { openBoard in
            !isInUse(openBoard)
                && (lowercasedTitlesToClose.contains("all")
                    || lowercasedTitlesToClose.contains(openBoard.content.title?.lowercased() ?? ""))
        }
        // One board swapped for another: the new one goes where the old one was
        let newContentIndices = contents.indices.filter { boardsByContentIndex[$0] == nil }
        if boardsToClose.count == 1, newContentIndices.count == 1 {
            boardsByContentIndex[newContentIndices[0]] = boardsToClose[0]
            if !boardsToClose[0].hasBeenDragged {
                // Its size suited what was on it before
                boardsToClose[0].scale = 1
                boardsToClose[0].narrowedWidth = nil
            }
        } else {
            boardsToClose.forEach(close)
        }

        // The oldest make way when there are too many, ones the user has placed last
        let newBoardCount = contents.count - boardsByContentIndex.count
        while openBoards.count + newBoardCount > maximumBoardCount {
            let unusedBoards = openBoards.filter { !isInUse($0) }
            guard let boardToClose = unusedBoards.first(where: { !$0.hasBeenDragged }) ?? unusedBoards.first else { break }
            close(boardToClose)
        }

        return contents.enumerated().map { contentIndex, content in
            if let openBoard = boardsByContentIndex[contentIndex] {
                openBoard.content = content
                openBoard.penColor = penColor
                return openBoard
            }
            let newBoard = OpenBoard(panel: FloatingPanel.make(), content: content, penColor: penColor)
            newBoard.panel.hasShadow = true
            newBoard.panel.onEscape = { [weak self, weak newBoard] in
                if let newBoard { self?.closeForUser(newBoard) }
            }
            openBoards.append(newBoard)
            return newBoard
        }
    }

    /// Where a new version goes if it stays put: the same size as before, hanging
    /// from the same top edge.
    private func stayingPlacement(of board: OpenBoard, variants: BoardVariants, on screen: NSScreen) -> ChalkboardPlacer.Placement {
        let availableArea = screen.visibleFrame
        let sizeIndex = board.narrowedWidth.flatMap { variants.widths.firstIndex(of: $0) } ?? 0
        let boardSize = variants.sizes[sizeIndex]
        let scale = min(board.scale, availableArea.height * 0.9 / boardSize.height)
        let size = CGSize(width: boardSize.width * scale, height: boardSize.height * scale)
        let currentFrame = board.panel.frame
        var origin = CGPoint(x: currentFrame.midX - size.width / 2, y: currentFrame.maxY - size.height)
        if board.panel.screen == screen {
            origin.x = max(availableArea.minX, min(origin.x, availableArea.maxX - size.width))
            origin.y = max(availableArea.minY, min(origin.y, availableArea.maxY - size.height))
        }
        return ChalkboardPlacer.Placement(
            sizeIndex: sizeIndex, frame: CGRect(origin: origin, size: size), scale: scale, isClearOfKeptAreas: true
        )
    }

    private func apply(_ placement: ChalkboardPlacer.Placement, to board: OpenBoard, variants: BoardVariants) {
        board.scale = placement.scale
        board.narrowedWidth = placement.sizeIndex > 0 ? variants.widths[placement.sizeIndex] : nil
        board.layout = variants.layouts[placement.sizeIndex]
        board.boardSize = variants.sizes[placement.sizeIndex]
        board.panel.setFrame(placement.frame, display: false)
        board.panel.orderFrontRegardless()
        // Read back, as the window may round where it was put
        board.placedOrigin = board.panel.frame.origin
    }

    /// Shows what is on the boards. The pointer draws one board after another, and
    /// boards that were already up are not drawn again.
    private func drawInTurn(
        _ boards: [OpenBoard],
        others otherBoards: [OpenBoard],
        startingAfter startDelay: TimeInterval = 0,
        maximumDrawingSeconds: TimeInterval
    ) -> TimeInterval {
        var drawingDelay = startDelay
        for board in otherBoards + boards {
            guard let layout = board.layout else { continue }
            let isAlreadyDrawn = otherBoards.contains { $0 === board }
            let chalkboardView = ChalkboardView(
                layout: layout,
                boardSize: board.boardSize,
                contentPadding: contentPadding,
                penColor: board.penColor,
                onClose: { [weak self, weak board] in
                    if let board { self?.closeForUser(board) }
                },
                drawingDelay: drawingDelay,
                // However much there is, it is all drawn within the time given
                maximumDrawingDuration: maximumDrawingSeconds / Double(max(1, boards.count)),
                isAlreadyDrawn: isAlreadyDrawn,
                explanationProgress: board.explanationProgress,
                onAskAbout: { [weak self, weak board] boxLabel in
                    self?.onBoxAskedAbout?(boxLabel, board?.content.title)
                }
            )
            if !isAlreadyDrawn { drawingDelay += chalkboardView.penTimeline.duration }

            let boardFrame = board.panel.frame
            board.panel.setHostedContent(FloatingPanelHostingView(rootView: AnyView(
                chalkboardView
                    .scaleEffect(board.scale, anchor: .topLeading)
                    .frame(width: boardFrame.width, height: boardFrame.height, alignment: .topLeading)
            )))
        }
        return drawingDelay
    }

    /// Keeps a new board out of sight until the pen line has nearly reached it.
    private func fadeIn(_ panel: NSWindow, after delay: TimeInterval) {
        panel.alphaValue = 0
        Task {
            try? await Task.sleep(for: .seconds(delay))
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                panel.animator().alphaValue = 1
            }
        }
    }

    private func closeForUser(_ board: OpenBoard) {
        close(board)
        onBoardClosedByUser?()
    }

    private func close(_ board: OpenBoard) {
        board.panel.orderOut(nil)
        board.panel.contentView = nil
        openBoards.removeAll { $0 === board }
    }
}

struct ChalkboardView: View {
    let layout: ChalkboardLayout
    let boardSize: CGSize
    let contentPadding: CGFloat
    let penColor: Color
    let onClose: () -> Void
    /// How long the pointer is busy with other boards first.
    var drawingDelay: TimeInterval = 0
    var maximumDrawingDuration: TimeInterval = 10
    /// Shows everything at once, for a board that was already up.
    var isAlreadyDrawn = false
    var explanationProgress: ExplanationProgress?
    var onAskAbout: ((String) -> Void)?

    @State private var selectedBoxElementIndex: Int?
    @State private var drawingStartDate = Date()
    @State private var hasFinishedDrawing = false
    @AppStorage(BoardStyle.storageKey) private var boardStyle: BoardStyle = .chalk

    var body: some View {
        let penTimeline = self.penTimeline
        let isDrawingFinished = hasFinishedDrawing || isAlreadyDrawn

        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: DS.CornerRadius.large)
                .fill(boardStyle.surfaceColor)
                .overlay {
                    if boardStyle == .paper {
                        PaperGrid()
                            .stroke(DS.Colors.paperGridLine, lineWidth: 1)
                            .clipShape(RoundedRectangle(cornerRadius: DS.CornerRadius.large))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.large)
                        .strokeBorder(boardStyle.frameColor, lineWidth: boardStyle.frameWidth)
                )

            // Dragging anywhere on the board moves it
            WindowDragArea()

            // Stops redrawing once everything is on the board
            TimelineView(.animation(paused: isDrawingFinished)) { timelineContext in
                let elapsedTime = isDrawingFinished
                    ? penTimeline.duration
                    : timelineContext.date.timeIntervalSince(drawingStartDate) - drawingDelay

                ZStack(alignment: .topLeading) {
                    ForEach(Array(layout.elements.enumerated()), id: \.offset) { elementIndex, element in
                        let progress = penTimeline.progress(ofStroke: elementIndex, at: elapsedTime)
                        if boardStyle == .paper, let boxFrame = layout.boxFramesByElementIndex[elementIndex] {
                            boxTint(boxFrame, elementIndex: elementIndex, progress: progress)
                        }
                        if let tint = layout.tintsByElementIndex[elementIndex] {
                            headingTint(tint, progress: progress)
                        }
                        elementView(element, progress: progress)
                    }

                    if elapsedTime >= 0 && elapsedTime < penTimeline.duration {
                        PenCursor(color: boardStyle.penColor(arrowColor: penColor), tipPosition: penTimeline.penPosition(at: elapsedTime))
                    }
                }
                .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
            }
            .offset(x: contentPadding, y: contentPadding)
            .allowsHitTesting(false)

            // Not before a box is on the board
            if isDrawingFinished, onAskAbout != nil {
                boxButtons
            }

            closeButton
                .frame(width: boardSize.width - 18, alignment: .trailing)
                .offset(y: 16)

            // In the empty margin along the bottom, clear of the title's underline
            if let explanationProgress {
                ExplanationProgressLine(
                    progress: explanationProgress,
                    trackColor: boardStyle.closeButtonBackground,
                    readableColor: { boardStyle.penColor(arrowColor: $0) }
                )
                .frame(width: boardSize.width - contentPadding * 2)
                .offset(x: contentPadding, y: boardSize.height - 20)
            }
        }
        .frame(width: boardSize.width, height: boardSize.height, alignment: .topLeading)
        .task {
            try? await Task.sleep(for: .seconds(drawingDelay + penTimeline.duration))
            hasFinishedDrawing = true
        }
    }

    /// The pointer starts from the bottom right of the board and returns there.
    var penTimeline: PenTimeline {
        let penPaths = layout.elements.map { element in
            switch element {
            case .stroke(let path, _, _):
                return path
            case .writing(_, let frame, let fontSize, _, _):
                return PenTimeline.writingPath(
                    from: CGPoint(x: frame.minX, y: frame.minY + min(frame.height, fontSize * 1.3) * 0.65),
                    width: frame.width
                )
            }
        }
        return PenTimeline(
            penPaths: penPaths,
            restingPoint: CGPoint(x: boardSize.width - contentPadding * 3, y: boardSize.height - contentPadding * 3),
            maximumDuration: maximumDrawingDuration
        )
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(boardStyle.closeButtonColor)
                .frame(width: 24, height: 24)
                .background(Circle().fill(boardStyle.closeButtonBackground))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .accessibilityLabel("Close board")
    }

    /// A click on a flowchart box picks it out and offers to say more about it,
    /// so that a stray click asks nothing.
    @ViewBuilder
    private var boxButtons: some View {
        ForEach(layout.boxFramesByElementIndex.keys.sorted(), id: \.self) { elementIndex in
            if let boxFrame = layout.boxFramesByElementIndex[elementIndex],
               let boxLabel = layout.boxLabelsByElementIndex[elementIndex] {
                let isSelected = selectedBoxElementIndex == elementIndex
                Button {
                    selectedBoxElementIndex = isSelected ? nil : elementIndex
                } label: {
                    RoundedRectangle(cornerRadius: DS.CornerRadius.small)
                        .strokeBorder(isSelected ? boardStyle.penColor(arrowColor: penColor) : .clear, lineWidth: 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .accessibilityLabel("Box: \(boxLabel)")
                .frame(width: boxFrame.width + 10, height: boxFrame.height + 10)
                .offset(x: contentPadding + boxFrame.minX - 5, y: contentPadding + boxFrame.minY - 5)
            }
        }

        if let selectedBoxElementIndex,
           let boxFrame = layout.boxFramesByElementIndex[selectedBoxElementIndex],
           let boxLabel = layout.boxLabelsByElementIndex[selectedBoxElementIndex] {
            // Under the box, or over it where there is no room under
            let isRoomUnder = contentPadding + boxFrame.maxY + 40 < boardSize.height
            Button {
                self.selectedBoxElementIndex = nil
                onAskAbout?(boxLabel)
            } label: {
                Text("tell me more")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(DS.Colors.accent))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .position(
                x: contentPadding + boxFrame.midX,
                y: contentPadding + (isRoomUnder ? boxFrame.maxY + 22 : boxFrame.minY - 22)
            )
        }
    }

    /// The color behind a flowchart box, which fills in as its outline is drawn.
    private func boxTint(_ boxFrame: CGRect, elementIndex: Int, progress: CGFloat) -> some View {
        let boxNumber = layout.boxFramesByElementIndex.keys.filter { $0 < elementIndex }.count
        return RoundedRectangle(cornerRadius: DS.CornerRadius.small)
            .fill(BoardStyle.boxTints[boxNumber % BoardStyle.boxTints.count].opacity(0.55))
            .frame(width: boxFrame.width, height: boxFrame.height)
            .offset(x: boxFrame.minX, y: boxFrame.minY)
            .opacity(Double(progress))
    }

    /// The color behind a table heading, which comes in as it is written.
    private func headingTint(_ tint: ChalkboardLayout.Tint, progress: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: DS.CornerRadius.small)
            .fill(boardStyle.color(for: tint.chalkColor).opacity(0.18))
            .frame(width: tint.frame.width, height: tint.frame.height)
            .offset(x: tint.frame.minX, y: tint.frame.minY)
            .opacity(Double(progress))
    }

    @ViewBuilder
    private func elementView(_ element: ChalkboardElement, progress: CGFloat) -> some View {
        switch element {
        case .stroke(let path, let chalkColor, let lineWidth):
            path
                .trim(from: 0, to: progress)
                .stroke(boardStyle.color(for: chalkColor), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                // A round line cap would otherwise show as a dot before its turn
                .opacity(progress > 0 ? 1 : 0)

        case .writing(let text, let frame, let fontSize, let chalkColor, let alignment):
            Text(text)
                .font(.custom(ChalkboardLayout.fontName, size: fontSize))
                .foregroundColor(boardStyle.color(for: chalkColor))
                .multilineTextAlignment(alignment)
                .frame(width: frame.width, height: frame.height, alignment: alignment == .leading ? .topLeading : .top)
                // Uncovered from left to right, as the pointer passes
                .mask(alignment: .leading) {
                    Rectangle()
                        .scaleEffect(x: progress, anchor: .leading)
                }
                .offset(x: frame.minX, y: frame.minY)
        }
    }
}
