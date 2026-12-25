//
//  ChalkboardPlacement.swift
//  leanring-buddy
//
//  Where the chalkboards open, so they do not cover what the user is looking at
//  or each other. All rectangles are in AppKit screen coordinates.
//

import CoreGraphics
import Foundation

nonisolated enum ChalkboardPlacer {
    struct Placement: Equatable {
        /// Which of the offered board sizes to use.
        let sizeIndex: Int
        let frame: CGRect
        /// Below 1 the whole board is drawn smaller.
        let scale: CGFloat
        /// False when there was no room and the board has to cover something.
        let isClearOfKeptAreas: Bool
    }

    /// Smaller than this the chalk writing gets hard to read.
    static let smallestScale: CGFloat = 0.6
    /// From this size up there is no reason to try a narrower board.
    static let comfortableScale: CGFloat = 0.85
    private static let largestShareOfScreen: CGFloat = 0.9
    private static let gap: CGFloat = 10

    /// - Parameters:
    ///   - boardSizes: The same board laid out at different widths, the preferred one first.
    ///   - screenArea: The usable area of the screen the user is on.
    ///   - otherScreenAreas: Where to try when that screen has no room.
    ///   - keptAreas: What the board should not cover.
    static func place(
        boardSizes: [CGSize],
        screenArea: CGRect,
        otherScreenAreas: [CGRect],
        keptAreas: [CGRect]
    ) -> Placement {
        // With nothing to avoid, the board opens in the middle of the screen
        guard !keptAreas.isEmpty else {
            let scale = scaleToFit(boardSizes[0], in: screenArea, screenArea: screenArea)
            return Placement(sizeIndex: 0, frame: centered(boardSizes[0], scale: scale, in: screenArea),
                             scale: scale, isClearOfKeptAreas: true)
        }

        for area in [screenArea] + otherScreenAreas {
            if let placement = bestClearPlacement(boardSizes: boardSizes, screenArea: area, keptAreas: keptAreas) {
                return placement
            }
        }

        return cornerPlacement(boardSizes: boardSizes, screenArea: screenArea, keptAreas: keptAreas)
    }

    /// Several boards at once, clear of the kept areas and of each other.
    /// - Parameter boards: For each board, its sizes at different widths, the preferred one first.
    static func placeTogether(
        boards: [[CGSize]],
        screenArea: CGRect,
        otherScreenAreas: [CGRect],
        keptAreas: [CGRect]
    ) -> [Placement] {
        guard boards.count > 1 else {
            return boards.map {
                place(boardSizes: $0, screenArea: screenArea, otherScreenAreas: otherScreenAreas, keptAreas: keptAreas)
            }
        }

        for area in [screenArea] + otherScreenAreas {
            if let placements = clearArrangement(of: boards, screenArea: area, keptAreas: keptAreas) {
                return placements
            }
        }

        // No room for them all together: one by one, each covering as little as it can
        var placements: [Placement] = []
        for boardSizes in boards {
            placements.append(place(
                boardSizes: boardSizes,
                screenArea: screenArea,
                otherScreenAreas: otherScreenAreas,
                keptAreas: keptAreas + placements.map(\.frame)
            ))
        }
        return placements
    }

    /// All the boards at one scale, the largest that fits. Like a single board,
    /// they get narrower before they get much smaller.
    private static func clearArrangement(of boards: [[CGSize]], screenArea: CGRect, keptAreas: [CGRect]) -> [Placement]? {
        let area = screenArea.insetBy(dx: gap, dy: gap)
        let scales = stride(from: 100, through: Int(smallestScale * 100), by: -2).map { CGFloat($0) / 100 }
        let widthChoices = 0..<(boards.map(\.count).max() ?? 0)

        func arrangement(widthChoice: Int, scale: CGFloat) -> [Placement]? {
            let sizeIndices = boards.map { min(widthChoice, $0.count - 1) }
            let sizes = zip(boards, sizeIndices).map { boardSizes, sizeIndex in
                CGSize(width: boardSizes[sizeIndex].width * scale, height: boardSizes[sizeIndex].height * scale)
            }
            return packedFrames(sizes, in: area, avoiding: keptAreas).map { frames in
                zip(sizeIndices, frames).map { sizeIndex, frame in
                    Placement(sizeIndex: sizeIndex, frame: frame, scale: scale, isClearOfKeptAreas: true)
                }
            }
        }

        for widthChoice in widthChoices {
            for scale in scales where scale >= comfortableScale {
                if let placements = arrangement(widthChoice: widthChoice, scale: scale) { return placements }
            }
        }
        for scale in scales where scale < comfortableScale {
            for widthChoice in widthChoices {
                if let placements = arrangement(widthChoice: widthChoice, scale: scale) { return placements }
            }
        }
        return nil
    }

    /// Each board in turn as high up, then as far left, as it fits, so they read
    /// in the order they were given. Nil when one of them does not fit.
    private static func packedFrames(_ sizes: [CGSize], in area: CGRect, avoiding keptAreas: [CGRect]) -> [CGRect]? {
        let keptAreasWithGap = keptAreas.map { $0.insetBy(dx: -gap, dy: -gap) }

        func overlaps(_ first: CGRect, _ second: CGRect) -> Bool {
            let overlap = first.intersection(second)
            return !overlap.isNull && overlap.width > 0.5 && overlap.height > 0.5
        }

        var frames: [CGRect] = []
        for size in sizes {
            let obstacles = keptAreasWithGap + frames.map { $0.insetBy(dx: -gap, dy: -gap) }
            // A board always ends up against an edge of the screen or of an obstacle
            let tops = [area.maxY] + obstacles.flatMap { [$0.minY, $0.maxY + size.height] }
            let lefts = [area.minX] + obstacles.flatMap { [$0.maxX, $0.minX - size.width] }
            let frame = tops.sorted(by: >).lazy
                .flatMap { top in lefts.sorted().lazy.map { CGRect(x: $0, y: top - size.height, width: size.width, height: size.height) } }
                .first { candidate in
                    area.insetBy(dx: -0.5, dy: -0.5).contains(candidate) && !obstacles.contains { overlaps($0, candidate) }
                }
            guard let frame else { return nil }
            frames.append(frame)
        }

        // Moved to the middle of the screen as a group, as far as nothing is in the way
        let groupFrame = frames.reduce(CGRect.null) { $0.union($1) }
        let shiftAcross = area.midX - groupFrame.midX
        let shiftDown = area.midY - groupFrame.midY
        for (across, down) in [(shiftAcross, shiftDown), (shiftAcross, 0), (0, shiftDown)] {
            let shiftedFrames = frames.map { $0.offsetBy(dx: across, dy: down) }
            if !shiftedFrames.contains(where: { frame in keptAreasWithGap.contains { overlaps($0, frame) } }) {
                return shiftedFrames
            }
        }
        return frames
    }

    /// A box in screenshot pixels, which count down from the top, as a rectangle
    /// on the display, which counts up from the bottom.
    static func screenRect(
        forScreenshotBox box: CGRect,
        displayFrame: CGRect,
        screenshotWidthInPixels: Int,
        screenshotHeightInPixels: Int
    ) -> CGRect {
        let pointsPerPixelAcross = displayFrame.width / CGFloat(screenshotWidthInPixels)
        let pointsPerPixelDown = displayFrame.height / CGFloat(screenshotHeightInPixels)
        return CGRect(
            x: displayFrame.minX + box.minX * pointsPerPixelAcross,
            y: displayFrame.maxY - box.maxY * pointsPerPixelDown,
            width: box.width * pointsPerPixelAcross,
            height: box.height * pointsPerPixelDown
        )
    }

    private static func bestClearPlacement(boardSizes: [CGSize], screenArea: CGRect, keptAreas: [CGRect]) -> Placement? {
        let freeAreas = freeRectangles(in: screenArea.insetBy(dx: gap, dy: gap), avoiding: keptAreas)

        // The free space where each width comes out largest
        let placements: [Placement] = boardSizes.indices.compactMap { sizeIndex in
            let boardSize = boardSizes[sizeIndex]
            let best = freeAreas
                .map { freeArea in (area: freeArea, scale: scaleToFit(boardSize, in: freeArea, screenArea: screenArea)) }
                .max { first, second in
                    if abs(first.scale - second.scale) > 0.001 { return first.scale < second.scale }
                    return first.area.width * first.area.height < second.area.width * second.area.height
                }
            guard let best, best.scale >= smallestScale else { return nil }
            return Placement(sizeIndex: sizeIndex, frame: centered(boardSize, scale: best.scale, in: best.area),
                             scale: best.scale, isClearOfKeptAreas: true)
        }

        return placements.first { $0.scale >= comfortableScale }
            ?? placements.max { $0.scale < $1.scale }
    }

    /// Every rectangle of the screen, between the edges of the kept areas, that
    /// touches none of them.
    private static func freeRectangles(in screenArea: CGRect, avoiding keptAreas: [CGRect]) -> [CGRect] {
        let blocked = keptAreas
            .map { $0.insetBy(dx: -gap, dy: -gap).intersection(screenArea) }
            .filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
        guard !blocked.isEmpty else { return [screenArea] }

        let verticalEdges = Set([screenArea.minX, screenArea.maxX] + blocked.flatMap { [$0.minX, $0.maxX] }).sorted()
        let horizontalEdges = Set([screenArea.minY, screenArea.maxY] + blocked.flatMap { [$0.minY, $0.maxY] }).sorted()

        var freeAreas: [CGRect] = []
        for (leftIndex, left) in verticalEdges.enumerated() {
            for right in verticalEdges.dropFirst(leftIndex + 1) {
                for (bottomIndex, bottom) in horizontalEdges.enumerated() {
                    for top in horizontalEdges.dropFirst(bottomIndex + 1) {
                        let candidate = CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
                        let touchesBlockedArea = blocked.contains { area in
                            let overlap = area.intersection(candidate)
                            return !overlap.isNull && overlap.width > 0.5 && overlap.height > 0.5
                        }
                        if !touchesBlockedArea { freeAreas.append(candidate) }
                    }
                }
            }
        }
        return freeAreas
    }

    /// With no room anywhere: small, at the width and in the corner that cover least.
    private static func cornerPlacement(boardSizes: [CGSize], screenArea: CGRect, keptAreas: [CGRect]) -> Placement {
        func coveredSize(_ frame: CGRect) -> CGFloat {
            keptAreas.reduce(0) { total, keptArea in
                let overlap = frame.intersection(keptArea)
                return overlap.isNull ? total : total + overlap.width * overlap.height
            }
        }

        let placements: [Placement] = boardSizes.indices.flatMap { sizeIndex in
            let boardSize = boardSizes[sizeIndex]
            let scale = min(smallestScale, scaleToFit(boardSize, in: screenArea, screenArea: screenArea))
            let size = CGSize(width: boardSize.width * scale, height: boardSize.height * scale)
            let left = screenArea.minX + gap
            let right = screenArea.maxX - gap - size.width
            let bottom = screenArea.minY + gap
            let top = screenArea.maxY - gap - size.height
            return [CGPoint(x: right, y: top), CGPoint(x: left, y: top),
                    CGPoint(x: right, y: bottom), CGPoint(x: left, y: bottom)].map { corner in
                let frame = CGRect(origin: corner, size: size)
                return Placement(sizeIndex: sizeIndex, frame: frame, scale: scale, isClearOfKeptAreas: coveredSize(frame) == 0)
            }
        }
        // A board too tall to stay readable is the last resort
        let readablePlacements = placements.filter { $0.scale >= smallestScale }
        let candidates = readablePlacements.isEmpty ? placements : readablePlacements
        return candidates.min { coveredSize($0.frame) < coveredSize($1.frame) } ?? placements[0]
    }

    private static func scaleToFit(_ boardSize: CGSize, in area: CGRect, screenArea: CGRect) -> CGFloat {
        min(1,
            area.width / boardSize.width,
            area.height / boardSize.height,
            screenArea.width * largestShareOfScreen / boardSize.width,
            screenArea.height * largestShareOfScreen / boardSize.height)
    }

    private static func centered(_ boardSize: CGSize, scale: CGFloat, in area: CGRect) -> CGRect {
        let size = CGSize(width: boardSize.width * scale, height: boardSize.height * scale)
        return CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }
}
