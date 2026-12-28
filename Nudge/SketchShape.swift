//
//  SketchShape.swift
//  Nudge
//
//  One line of a board's `sketch:` section: a shape or a label of a freehand
//  drawing, on a grid of its own that the app scales to fit the board.
//
//      sketch: The water cycle
//      circle yellow 60,50 24
//      blob 230,50 270,30 320,45 300,70 250,70
//      curve blue 0,220 100,205 200,220 300,205
//      arrow 100,190 130,110 210,60
//      label yellow 60,90 sun
//

import CoreGraphics
import Foundation

nonisolated struct SketchShape: Equatable {
    enum Kind: Equatable {
        /// Straight strokes from point to point.
        case line([CGPoint])
        /// A smooth stroke through the points.
        case curve([CGPoint])
        /// A smooth closed outline, such as a cloud, a lake or a cell.
        case blob([CGPoint])
        /// A closed outline with straight sides.
        case polygon([CGPoint])
        /// The middle point, if any, is one the arrow bends through.
        case arrow([CGPoint])
        case circle(center: CGPoint, radius: CGFloat)
        case oval(CGRect)
        case box(CGRect)
        case label(position: CGPoint, words: String)
    }

    /// The grid Claude draws on: x from the left edge, y from the top.
    static let gridWidth: CGFloat = 400
    static let maximumGridHeight: CGFloat = 320
    private static let maximumPointCount = 40

    let kind: Kind
    /// Nil leaves the choice to the board.
    let colorName: String?

    private static let colorNames: Set<String> = ["white", "yellow", "blue", "green", "pink"]

    /// The smallest box holding the shape's points, to crop the drawing to.
    var bounds: CGRect {
        switch kind {
        case .line(let points), .curve(let points), .blob(let points), .polygon(let points), .arrow(let points):
            return points.dropFirst().reduce(CGRect(origin: points[0], size: .zero)) { bounds, point in
                bounds.union(CGRect(origin: point, size: .zero))
            }
        case .circle(let center, let radius):
            return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        case .oval(let frame), .box(let frame):
            return frame
        case .label(let position, _):
            return CGRect(origin: position, size: .zero)
        }
    }

    /// "name color? x,y …", with a radius after a circle and words after a label.
    init?(line: String) {
        var words = line.split(separator: " ").map(String.init)
        guard words.count >= 2 else { return nil }
        let name = words.removeFirst().lowercased()

        if Self.colorNames.contains(words[0].lowercased()) {
            colorName = words.removeFirst().lowercased()
        } else {
            colorName = nil
        }

        var points: [CGPoint] = []
        while let word = words.first, let point = Self.point(from: word), points.count < Self.maximumPointCount {
            points.append(point)
            words.removeFirst()
        }
        guard let firstPoint = points.first else { return nil }

        switch name {
        case "line" where points.count >= 2:
            kind = .line(points)
        case "curve" where points.count >= 2:
            kind = .curve(points)
        case "blob" where points.count >= 3:
            kind = .blob(points)
        case "shape" where points.count >= 3:
            kind = .polygon(points)
        case "arrow" where points.count >= 2:
            // More than three points would lose the bends between them
            kind = .arrow(points.count > 3 ? [firstPoint, points[points.count / 2], points[points.count - 1]] : points)
        case "circle":
            guard let radiusWord = words.first, let radius = Double(radiusWord), radius > 0, radius.isFinite else { return nil }
            kind = .circle(center: firstPoint, radius: min(CGFloat(radius), Self.gridWidth / 2))
        case "oval" where points.count >= 2, "box" where points.count >= 2:
            let frame = CGRect(
                x: min(points[0].x, points[1].x),
                y: min(points[0].y, points[1].y),
                width: abs(points[1].x - points[0].x),
                height: abs(points[1].y - points[0].y)
            )
            kind = name == "oval" ? .oval(frame) : .box(frame)
        case "label" where !words.isEmpty:
            kind = .label(position: firstPoint, words: words.joined(separator: " "))
        default:
            return nil
        }
    }

    /// "x,y", kept on the grid.
    private static func point(from word: String) -> CGPoint? {
        let coordinates = word.split(separator: ",").compactMap { Double($0) }
        guard coordinates.count == 2, coordinates.allSatisfy(\.isFinite) else { return nil }
        return CGPoint(
            x: min(gridWidth, max(0, coordinates[0])),
            y: min(maximumGridHeight, max(0, coordinates[1]))
        )
    }
}
