//
//  PenAnimation.swift
//  leanring-buddy
//
//  Makes the arrow pointer look like it is doing the drawing: it flies to each
//  stroke, traces it while the ink appears under its tip, and moves to the next.
//  One clock drives both, so the tip and the end of the ink stay together.
//

import SwiftUI

struct PenTimeline {
    private struct Step {
        let penPath: Path
        /// The pointer sets off for this stroke, then starts drawing it.
        let travelStartTime: TimeInterval
        let drawStartTime: TimeInterval
        let drawEndTime: TimeInterval
        let departurePoint: CGPoint
        let firstPoint: CGPoint
    }

    private let steps: [Step]
    private let restingPoint: CGPoint
    private let lastPoint: CGPoint
    private let returnStartTime: TimeInterval
    private let returnDuration: TimeInterval
    /// From the pointer leaving its resting point to it arriving back.
    let duration: TimeInterval

    private static let drawingPointsPerSecond: CGFloat = 650
    private static let travelPointsPerSecond: CGFloat = 1400

    /// - Parameters:
    ///   - penPaths: What the pointer traces, in drawing order.
    ///   - restingPoint: Where the pointer sets off from.
    ///   - maximumDuration: A long drawing is sped up to fit within this.
    init(penPaths: [Path], restingPoint: CGPoint, maximumDuration: TimeInterval) {
        var travelDurations: [TimeInterval] = []
        var drawDurations: [TimeInterval] = []
        var penPosition = restingPoint

        for penPath in penPaths {
            let firstPoint = Self.firstPoint(of: penPath) ?? penPosition
            let travelDistance = hypot(firstPoint.x - penPosition.x, firstPoint.y - penPosition.y)
            travelDurations.append(Double(min(0.45, max(0.12, travelDistance / Self.travelPointsPerSecond))))
            drawDurations.append(Double(min(1.1, max(0.3, Self.length(of: penPath) / Self.drawingPointsPerSecond))))
            penPosition = penPath.currentPoint ?? firstPoint
        }

        let unhurriedDuration = travelDurations.reduce(0, +) + drawDurations.reduce(0, +)
        let speedUp = min(1, maximumDuration / max(unhurriedDuration, 0.001))

        var builtSteps: [Step] = []
        var time: TimeInterval = 0
        penPosition = restingPoint
        for (index, penPath) in penPaths.enumerated() {
            let firstPoint = Self.firstPoint(of: penPath) ?? penPosition
            let drawStartTime = time + travelDurations[index] * speedUp
            let drawEndTime = drawStartTime + drawDurations[index] * speedUp
            builtSteps.append(Step(
                penPath: penPath,
                travelStartTime: time,
                drawStartTime: drawStartTime,
                drawEndTime: drawEndTime,
                departurePoint: penPosition,
                firstPoint: firstPoint
            ))
            time = drawEndTime
            penPosition = penPath.currentPoint ?? firstPoint
        }

        steps = builtSteps
        self.restingPoint = restingPoint
        lastPoint = penPosition
        returnStartTime = time
        returnDuration = 0.45
        duration = time + returnDuration
    }

    /// How much of a stroke has been drawn, from 0 to 1.
    func progress(ofStroke strokeIndex: Int, at elapsedTime: TimeInterval) -> CGFloat {
        guard steps.indices.contains(strokeIndex) else { return 1 }
        let step = steps[strokeIndex]
        return Self.eased((elapsedTime - step.drawStartTime) / (step.drawEndTime - step.drawStartTime))
    }

    /// Where the tip of the pointer is.
    /// - Parameter returnPoint: Where to head once done, if not back to where it started.
    func penPosition(at elapsedTime: TimeInterval, returningTo returnPoint: CGPoint? = nil) -> CGPoint {
        for (strokeIndex, step) in steps.enumerated() where elapsedTime < step.drawEndTime {
            if elapsedTime < step.drawStartTime {
                let travelProgress = Self.eased((elapsedTime - step.travelStartTime) / (step.drawStartTime - step.travelStartTime))
                return Self.flight(from: step.departurePoint, to: step.firstPoint, progress: travelProgress)
            }
            let drawnPart = step.penPath.trimmedPath(from: 0, to: progress(ofStroke: strokeIndex, at: elapsedTime))
            return drawnPart.currentPoint ?? step.firstPoint
        }

        let returnProgress = Self.eased((elapsedTime - returnStartTime) / returnDuration)
        return Self.flight(from: lastPoint, to: returnPoint ?? restingPoint, progress: returnProgress)
    }

    private static func eased(_ linearProgress: Double) -> CGFloat {
        let clamped = min(1, max(0, linearProgress))
        return CGFloat(clamped * clamped * (3 - 2 * clamped))
    }

    /// A slightly arched hop between two strokes.
    private static func flight(from start: CGPoint, to end: CGPoint, progress: CGFloat) -> CGPoint {
        let arcHeight = min(40, hypot(end.x - start.x, end.y - start.y) * 0.15)
        return CGPoint(
            x: start.x + (end.x - start.x) * progress,
            y: start.y + (end.y - start.y) * progress - sin(progress * .pi) * arcHeight
        )
    }

    private static func firstPoint(of path: Path) -> CGPoint? {
        var firstPoint: CGPoint?
        path.forEach { element in
            if firstPoint == nil, case .move(let point) = element {
                firstPoint = point
            }
        }
        return firstPoint
    }

    /// Close enough for timing: curves are measured as a few straight pieces.
    private static func length(of path: Path) -> CGFloat {
        var totalLength: CGFloat = 0
        var currentPoint = CGPoint.zero

        func advance(to point: CGPoint) {
            totalLength += hypot(point.x - currentPoint.x, point.y - currentPoint.y)
            currentPoint = point
        }

        path.forEach { element in
            switch element {
            case .move(let point):
                currentPoint = point
            case .line(let point):
                advance(to: point)
            case .quadCurve(let end, let control):
                let start = currentPoint
                for segment in 1...8 {
                    let t = CGFloat(segment) / 8
                    advance(to: CGPoint(
                        x: (1 - t) * (1 - t) * start.x + 2 * (1 - t) * t * control.x + t * t * end.x,
                        y: (1 - t) * (1 - t) * start.y + 2 * (1 - t) * t * control.y + t * t * end.y
                    ))
                }
            case .curve(let end, _, _):
                advance(to: end)
            case .closeSubpath:
                break
            }
        }
        return totalLength
    }

    /// The path the pointer follows while writing: left to right with a small
    /// up and down movement, like handwriting.
    static func writingPath(from leftPoint: CGPoint, width: CGFloat) -> Path {
        var path = Path()
        path.move(to: leftPoint)
        let segmentCount = max(2, Int(width / 9))
        for segment in 1...segmentCount {
            path.addLine(to: CGPoint(
                x: leftPoint.x + width * CGFloat(segment) / CGFloat(segmentCount),
                y: leftPoint.y + (segment.isMultiple(of: 2) ? 4 : -4)
            ))
        }
        return path
    }
}

/// The arrow pointer with its tip on a given point.
struct PenCursor: View {
    let color: Color
    let tipPosition: CGPoint

    private let size: CGFloat = 17
    private let rotationDegrees: Double = -35

    var body: some View {
        // The tip is at the top of the unrotated arrow; this is where it ends up
        let angle = CGFloat(rotationDegrees * .pi / 180)
        let tipOffsetFromCenter = CGPoint(x: sin(angle) * size / 2, y: -cos(angle) * size / 2)

        CursorArrowIcon(color: color)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(rotationDegrees))
            .shadow(color: color, radius: 8)
            .position(x: tipPosition.x - tipOffsetFromCenter.x, y: tipPosition.y - tipOffsetFromCenter.y)
            .allowsHitTesting(false)
    }
}
