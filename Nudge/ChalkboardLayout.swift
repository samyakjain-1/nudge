//
//  ChalkboardLayout.swift
//  Nudge
//
//  Turns chalkboard content into positioned chalk strokes and writing. The order
//  of the elements is the order they appear in.
//

import AppKit
import SwiftUI

enum ChalkColor {
    case white
    case yellow
    case blue
    case green
    case pink

    var color: Color {
        switch self {
        case .white: return DS.Colors.chalkWhite
        case .yellow: return DS.Colors.chalkYellow
        case .blue: return DS.Colors.chalkBlue
        case .green: return DS.Colors.chalkGreen
        case .pink: return DS.Colors.chalkPink
        }
    }
}

/// One thing on the board, in points from the top-left corner of its content area.
enum ChalkboardElement {
    case stroke(path: Path, chalkColor: ChalkColor, lineWidth: CGFloat)
    case writing(text: String, frame: CGRect, fontSize: CGFloat, chalkColor: ChalkColor, alignment: TextAlignment)
}

struct ChalkboardLayout {
    static let fontName = "BradleyHandITCTT-Bold"

    /// Where things are on a graph, so that Claude can mark the right spot.
    struct Graph {
        let heading: String
        let cell: CGRect
        let positionTicks: [(label: String, x: CGFloat)]
        let valueTicks: [(label: String, y: CGFloat)]
        let zeroCrossings: [CGPoint]
        let turningPoints: [CGPoint]
    }

    let elements: [ChalkboardElement]
    let graphs: [Graph]
    /// Which of the elements are the outlines of flowchart boxes, with each box.
    let boxFramesByElementIndex: [Int: CGRect]
    /// What each of those boxes says.
    let boxLabelsByElementIndex: [Int: String]
    /// The color behind a table's heading, by the element that writes it.
    let tintsByElementIndex: [Int: Tint]
    let height: CGFloat

    struct Tint {
        let frame: CGRect
        let chalkColor: ChalkColor
    }

    private static let sectionSpacing: CGFloat = 26

    /// Where some words are written, to mark them. A whole piece of writing that
    /// is named comes before the words found inside a longer one.
    func frame(ofWords words: String, isWholeWritingOnly: Bool) -> CGRect? {
        let writings: [(text: String, frame: CGRect, fontSize: CGFloat, alignment: TextAlignment)] = elements.compactMap { element in
            guard case .writing(let text, let frame, let fontSize, _, let alignment) = element else { return nil }
            return (text, frame, fontSize, alignment)
        }
        if let writing = writings.first(where: { GuideText.isSameName($0.text, words) }) {
            return Self.frame(of: NSRange(location: 0, length: (writing.text as NSString).length), in: writing)
        }
        guard !isWholeWritingOnly else { return nil }
        for writing in writings {
            if let range = Self.range(ofWholeWords: words, in: writing.text) {
                return Self.frame(of: range, in: writing)
            }
        }
        if let writing = writings.first(where: { GuideText.isLooselySameName($0.text, words) }) {
            return Self.frame(of: NSRange(location: 0, length: (writing.text as NSString).length), in: writing)
        }
        return nil
    }

    /// Where words are inside some writing, never as part of a longer word: "ai"
    /// is not in "brain". A plural is still found.
    private static func range(ofWholeWords words: String, in text: String) -> NSRange? {
        let startsAfterAWord = words.first?.isLetter == true ? #"(?<![\p{L}\p{N}])"# : ""
        let endsBeforeAWord = words.last?.isLetter == true ? #"(?=s?(?![\p{L}\p{N}]))"# : ""
        let pattern = startsAfterAWord + NSRegularExpression.escapedPattern(for: words) + endsBeforeAWord
        let range = (text as NSString).range(
            of: pattern,
            options: [.regularExpression, .caseInsensitive]
        )
        return range.location == NSNotFound ? nil : range
    }

    /// The part of a piece of writing that some of its characters take up.
    private static func frame(
        of characterRange: NSRange,
        in writing: (text: String, frame: CGRect, fontSize: CGFloat, alignment: TextAlignment)
    ) -> CGRect {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = writing.alignment == .leading ? .left : .center
        let textStorage = NSTextStorage(string: writing.text, attributes: [
            .font: NSFont(name: fontName, size: writing.fontSize) ?? .systemFont(ofSize: writing.fontSize),
            .paragraphStyle: paragraphStyle
        ])
        let layoutManager = NSLayoutManager()
        let textContainer = NSTextContainer(size: CGSize(width: writing.frame.width, height: .greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)

        let glyphRange = layoutManager.glyphRange(forCharacterRange: characterRange, actualCharacterRange: nil)
        // Words that wrap onto a second line are marked where they begin
        var firstLineRange = NSRange()
        layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: &firstLineRange)
        let bounds = layoutManager.boundingRect(
            forGlyphRange: NSIntersectionRange(glyphRange, firstLineRange),
            in: textContainer
        )
        return bounds.offsetBy(dx: writing.frame.minX, dy: writing.frame.minY)
    }

    /// How wide a piece of writing is, which can be less than the room it has.
    func writtenWidth(of element: ChalkboardElement) -> CGFloat {
        guard case .writing(let text, let frame, let fontSize, _, _) = element else { return 0 }
        return Builder(width: frame.width).measure(text, fontSize: fontSize, maximumWidth: frame.width).width
    }

    /// How wide the board should be for what is on it: one graph needs little
    /// room, and several graphs need columns.
    static func preferredBoardWidth(for content: ChalkboardContent) -> CGFloat {
        let plotCount = content.sections.filter { if case .plot = $0 { true } else { false } }.count
        let hasOtherSections = plotCount < content.sections.count
        if plotCount >= 5 || (plotCount == 3 && !hasOtherSections) { return 1040 }
        if plotCount == 1 && !hasOtherSections { return 560 }
        return 760
    }
    private static let barColors: [ChalkColor] = [.blue, .yellow, .green, .pink]

    init(content: ChalkboardContent, width: CGFloat) {
        var builder = Builder(width: width)

        if let title = content.title, !title.isEmpty {
            builder.addTitle(title)
        }
        // Graphs that follow one another share rows
        var waitingPlots: [FunctionPlot] = []
        for section in content.sections {
            if case .plot(let plot) = section {
                waitingPlots.append(plot)
                continue
            }
            builder.addPlotGrid(waitingPlots)
            waitingPlots = []

            switch section {
            case .text(let text):
                builder.addParagraph(text)
            case .flowchart(let nodes, let links):
                builder.addFlowchart(nodes: nodes, links: links)
            case .barChart(let title, let points):
                builder.addChart(title: title, points: points, isLineChart: false)
            case .lineChart(let title, let points):
                builder.addChart(title: title, points: points, isLineChart: true)
            case .table(let title, let rows):
                builder.addTable(title: title, rows: rows)
            case .sketch(let title, let shapes):
                builder.addSketch(title: title, shapes: shapes)
            case .plot:
                break
            }
        }
        builder.addPlotGrid(waitingPlots)

        elements = builder.elements
        graphs = builder.graphs
        boxFramesByElementIndex = builder.boxFramesByElementIndex
        boxLabelsByElementIndex = builder.boxLabelsByElementIndex
        tintsByElementIndex = builder.tintsByElementIndex
        height = max(0, builder.cursorY - Self.sectionSpacing)
    }

    private struct Builder {
        let width: CGFloat
        var elements: [ChalkboardElement] = []
        var graphs: [Graph] = []
        var boxFramesByElementIndex: [Int: CGRect] = [:]
        var boxLabelsByElementIndex: [Int: String] = [:]
        var tintsByElementIndex: [Int: Tint] = [:]
        /// The top of the next section.
        var cursorY: CGFloat = 0
        /// The words already written on arrows, which later ones stay clear of.
        var arrowLabelFrames: [CGRect] = []
        /// The middles of the curves those words are beside.
        var labelledArrowMiddles: [CGPoint] = []

        // MARK: Writing

        /// The room a piece of writing needs when wrapped to a width.
        func measure(_ text: String, fontSize: CGFloat, maximumWidth: CGFloat) -> CGSize {
            let font = NSFont(name: ChalkboardLayout.fontName, size: fontSize) ?? .systemFont(ofSize: fontSize)
            let bounds = (text as NSString).boundingRect(
                with: CGSize(width: maximumWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            )
            // A little spare, as SwiftUI and AppKit don't wrap at quite the same point
            return CGSize(width: ceil(bounds.width) + 6, height: ceil(bounds.height) + 4)
        }

        mutating func write(
            _ text: String,
            in frame: CGRect,
            fontSize: CGFloat,
            chalkColor: ChalkColor = .white,
            alignment: TextAlignment = .center
        ) {
            elements.append(.writing(text: text, frame: frame, fontSize: fontSize, chalkColor: chalkColor, alignment: alignment))
        }

        mutating func stroke(_ path: Path, chalkColor: ChalkColor = .white, lineWidth: CGFloat = 2.5) {
            elements.append(.stroke(path: path, chalkColor: chalkColor, lineWidth: lineWidth))
        }

        mutating func addTitle(_ title: String) {
            let size = measure(title, fontSize: 32, maximumWidth: width)
            write(title, in: CGRect(x: 0, y: cursorY, width: min(size.width, width), height: size.height), fontSize: 32, alignment: .leading)
            cursorY += size.height + 2
            stroke(
                ChalkStrokes.line(from: CGPoint(x: 0, y: cursorY), to: CGPoint(x: min(size.width, width), y: cursorY)),
                chalkColor: .yellow
            )
            cursorY += ChalkboardLayout.sectionSpacing - 6
        }

        mutating func addParagraph(_ text: String) {
            let size = measure(text, fontSize: 21, maximumWidth: width - 8)
            write(text, in: CGRect(x: 0, y: cursorY, width: width, height: size.height), fontSize: 21, alignment: .leading)
            cursorY += size.height + ChalkboardLayout.sectionSpacing - 12
        }

        // MARK: Table

        /// Ruled rows and columns, with the first row as their headings.
        mutating func addTable(title: String, rows: [[String]]) {
            if !title.isEmpty {
                let size = measure(title, fontSize: 22, maximumWidth: width)
                write(title, in: CGRect(x: 0, y: cursorY, width: width, height: size.height), fontSize: 22, chalkColor: .yellow, alignment: .leading)
                cursorY += size.height + 8
            }

            let fontSize: CGFloat = 19
            let cellPadding: CGFloat = 9
            let columns = rows[0].indices

            // How wide each column would be with nothing wrapped
            let unwrappedWidths = columns.map { column in
                let widestCell = rows.map { measure($0[column], fontSize: fontSize, maximumWidth: .greatestFiniteMagnitude).width }.max() ?? 0
                return max(70, widestCell + cellPadding * 2)
            }
            let columnWidths = Self.columnWidths(fitting: unwrappedWidths, into: width)
            let rowHeights = rows.map { row in
                let tallestCell = columns.map { column in
                    measure(row[column], fontSize: fontSize, maximumWidth: columnWidths[column] - cellPadding * 2 - 6).height
                }.max() ?? 0
                return tallestCell + cellPadding * 2
            }

            let columnLefts = columnWidths.reduce(into: [CGFloat(0)]) { lefts, columnWidth in lefts.append(lefts[lefts.count - 1] + columnWidth) }
            let rowTops = rowHeights.reduce(into: [cursorY]) { tops, rowHeight in tops.append(tops[tops.count - 1] + rowHeight) }
            let tableRight = columnLefts[columnLefts.count - 1]
            let tableBottom = rowTops[rowTops.count - 1]

            for (lineIndex, y) in rowTops.enumerated() {
                stroke(
                    ChalkStrokes.line(from: CGPoint(x: 0, y: y), to: CGPoint(x: tableRight, y: y)),
                    lineWidth: lineIndex == 1 ? 2.8 : 1.8
                )
            }
            for x in columnLefts {
                stroke(ChalkStrokes.line(from: CGPoint(x: x, y: cursorY), to: CGPoint(x: x, y: tableBottom)), lineWidth: 1.8)
            }

            let headingColors: [ChalkColor] = [.green, .pink, .yellow, .blue]
            for (rowIndex, row) in rows.enumerated() {
                for column in columns where !row[column].isEmpty {
                    let textWidth = columnWidths[column] - cellPadding * 2
                    let textHeight = measure(row[column], fontSize: fontSize, maximumWidth: textWidth - 6).height
                    // The first column names the rows
                    var chalkColor: ChalkColor = column == 0 ? .blue : .white
                    if rowIndex == 0 {
                        chalkColor = column == 0 ? .blue : headingColors[(column - 1) % headingColors.count]
                        tintsByElementIndex[elements.count] = Tint(
                            frame: CGRect(x: columnLefts[column], y: rowTops[0], width: columnWidths[column], height: rowHeights[0]).insetBy(dx: 3, dy: 3),
                            chalkColor: chalkColor
                        )
                    }
                    write(
                        row[column],
                        in: CGRect(
                            x: columnLefts[column] + cellPadding,
                            y: rowTops[rowIndex] + (rowHeights[rowIndex] - textHeight) / 2,
                            width: textWidth,
                            height: textHeight
                        ),
                        fontSize: fontSize,
                        chalkColor: chalkColor
                    )
                }
            }

            cursorY = tableBottom + ChalkboardLayout.sectionSpacing
        }

        /// Columns that fit the board. Spare room is shared out, up to a little
        /// over twice their width. When short, narrow columns keep their width and the wide
        /// ones share what is left, and wrap.
        private static func columnWidths(fitting unwrappedWidths: [CGFloat], into availableWidth: CGFloat) -> [CGFloat] {
            let totalWidth = unwrappedWidths.reduce(0, +)
            if totalWidth <= availableWidth {
                let stretch = min(2.2, availableWidth / totalWidth)
                return unwrappedWidths.map { $0 * stretch }
            }
            var columnWidths = unwrappedWidths
            var remainingWidth = availableWidth
            let narrowestFirst = unwrappedWidths.indices.sorted { unwrappedWidths[$0] < unwrappedWidths[$1] }
            for (position, column) in narrowestFirst.enumerated() {
                columnWidths[column] = min(unwrappedWidths[column], remainingWidth / CGFloat(narrowestFirst.count - position))
                remainingWidth -= columnWidths[column]
            }
            return columnWidths
        }

        // MARK: Sketch

        /// A freehand drawing, scaled from its grid to the width of the board.
        /// Room nothing was drawn in above and below is left out.
        mutating func addSketch(title: String, shapes: [SketchShape]) {
            if !title.isEmpty {
                let size = measure(title, fontSize: 22, maximumWidth: width)
                write(title, in: CGRect(x: 0, y: cursorY, width: width, height: size.height), fontSize: 22, chalkColor: .yellow, alignment: .leading)
                cursorY += size.height + 8
            }

            let labelFontSize: CGFloat = 19
            // Room above and below for a label centered on the edge of the drawing
            let margin: CGFloat = 16
            let scale = width / SketchShape.gridWidth
            let topOfDrawing = shapes.map(\.bounds.minY).min() ?? 0
            let bottomOfDrawing = shapes.map(\.bounds.maxY).max() ?? 0
            let drawingTop = cursorY + margin

            func boardPoint(_ gridPoint: CGPoint) -> CGPoint {
                CGPoint(x: gridPoint.x * scale, y: drawingTop + (gridPoint.y - topOfDrawing) * scale)
            }
            func boardFrame(_ gridFrame: CGRect) -> CGRect {
                CGRect(origin: boardPoint(gridFrame.origin), size: CGSize(width: gridFrame.width * scale, height: gridFrame.height * scale))
            }

            for shape in shapes {
                let chalkColor = Self.chalkColor(named: shape.colorName)

                switch shape.kind {
                case .line(let points):
                    stroke(ChalkStrokes.lines(through: points.map(boardPoint), isClosed: false), chalkColor: chalkColor)
                case .polygon(let points):
                    stroke(ChalkStrokes.lines(through: points.map(boardPoint), isClosed: true), chalkColor: chalkColor)
                case .curve(let points):
                    stroke(ChalkStrokes.smooth(through: points.map(boardPoint), isClosed: false), chalkColor: chalkColor)
                case .blob(let points):
                    stroke(ChalkStrokes.smooth(through: points.map(boardPoint), isClosed: true), chalkColor: chalkColor)
                case .box(let frame):
                    stroke(ChalkStrokes.box(boardFrame(frame)), chalkColor: chalkColor)
                case .oval(let frame):
                    stroke(ChalkStrokes.oval(boardFrame(frame)), chalkColor: chalkColor)
                case .circle(let center, let radius):
                    let frame = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    stroke(ChalkStrokes.oval(boardFrame(frame)), chalkColor: chalkColor)
                case .arrow(let points):
                    let start = boardPoint(points[0])
                    let end = boardPoint(points[points.count - 1])
                    let halfway = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                    let through = points.count > 2 ? boardPoint(points[1]) : halfway
                    // The control point that makes the curve pass through that point
                    let controlPoint = CGPoint(x: through.x * 2 - halfway.x, y: through.y * 2 - halfway.y)
                    stroke(ChalkStrokes.arrow(from: start, to: end, controlPoint: controlPoint), chalkColor: chalkColor)
                case .label(let position, let words):
                    let size = measure(words, fontSize: labelFontSize, maximumWidth: width / 2)
                    let center = boardPoint(position)
                    let frame = CGRect(
                        x: min(max(0, center.x - size.width / 2), width - size.width),
                        y: max(cursorY, center.y - size.height / 2),
                        width: size.width,
                        height: size.height
                    )
                    write(words, in: frame, fontSize: labelFontSize, chalkColor: chalkColor)
                }
            }

            cursorY = drawingTop + (bottomOfDrawing - topOfDrawing) * scale + margin + ChalkboardLayout.sectionSpacing
        }

        private static func chalkColor(named colorName: String?) -> ChalkColor {
            switch colorName {
            case "yellow": return .yellow
            case "blue": return .blue
            case "green": return .green
            case "pink": return .pink
            default: return .white
            }
        }

        // MARK: Flowchart

        /// Where an arrow's words go. Arrows that meet at one box run together
        /// there, so their words are kept at the ends that are apart.
        enum ArrowLabelPlace {
            case underSource, aboveTarget, besideArrow
        }

        /// Boxes in rows, each below everything that points to it.
        mutating func addFlowchart(nodes: [ChalkboardContent.FlowNode], links: [ChalkboardContent.FlowLink]) {
            let indexByIdentifier = Dictionary(
                nodes.enumerated().map { ($0.element.identifier, $0.offset) },
                uniquingKeysWith: { firstIndex, _ in firstIndex }
            )
            let edges = links.compactMap { link -> (from: Int, to: Int, label: String?)? in
                guard let from = indexByIdentifier[link.fromIdentifier],
                      let to = indexByIdentifier[link.toIdentifier],
                      from != to else { return nil }
                return (from, to, link.label)
            }

            let rowByNode = Self.rows(nodeCount: nodes.count, edges: edges.map { ($0.from, $0.to) })
            let rowCount = (rowByNode.max() ?? 0) + 1
            let nodesByRow = (0..<rowCount).map { row in nodes.indices.filter { rowByNode[$0] == row } }

            let horizontalGap: CGFloat = 26
            // Room is kept on the right for arrows that loop back up
            let usableWidth = width - 50
            let boxWidthByRow = nodesByRow.map { rowNodes in
                min(230, (usableWidth - horizontalGap * CGFloat(rowNodes.count - 1)) / CGFloat(max(1, rowNodes.count)))
            }

            let downwardEdges = edges.filter { rowByNode[$0.to] > rowByNode[$0.from] }
            func labelPlace(from: Int, to: Int) -> ArrowLabelPlace {
                guard rowByNode[to] > rowByNode[from] else { return .besideArrow }
                let arrowsIntoTarget = downwardEdges.filter { $0.to == to }.count
                let arrowsOutOfSource = downwardEdges.filter { $0.from == from }.count
                if arrowsIntoTarget > 1 && arrowsOutOfSource == 1 { return .underSource }
                if arrowsOutOfSource > 1 && arrowsIntoTarget == 1 { return .aboveTarget }
                return .besideArrow
            }

            // The room each row needs under or over its boxes for arrows' words
            var roomUnderRow = Array(repeating: CGFloat(0), count: rowCount)
            var roomOverRow = Array(repeating: CGFloat(0), count: rowCount)
            var hasWordsBesideArrows = false
            for edge in edges {
                guard let label = edge.label else { continue }
                func labelHeight(inRow row: Int) -> CGFloat {
                    measure(label, fontSize: 16, maximumWidth: boxWidthByRow[row]).height
                }
                switch labelPlace(from: edge.from, to: edge.to) {
                case .underSource:
                    let row = rowByNode[edge.from]
                    roomUnderRow[row] = max(roomUnderRow[row], labelHeight(inRow: row))
                case .aboveTarget:
                    let row = rowByNode[edge.to]
                    roomOverRow[row] = max(roomOverRow[row], labelHeight(inRow: row))
                case .besideArrow:
                    hasWordsBesideArrows = true
                }
            }
            let plainRowGap: CGFloat = hasWordsBesideArrows ? 58 : 44
            arrowLabelFrames = []
            labelledArrowMiddles = []

            var boxFrames = Array(repeating: CGRect.zero, count: nodes.count)
            var rowTop = cursorY
            var bottomOfLastRow = cursorY
            for (row, rowNodes) in nodesByRow.enumerated() {
                let boxWidth = boxWidthByRow[row]
                let labelSizes = rowNodes.map { measure(nodes[$0].label, fontSize: 19, maximumWidth: boxWidth - 18) }
                let boxHeight = max(46, (labelSizes.map(\.height).max() ?? 0) + 18)
                let rowWidth = boxWidth * CGFloat(rowNodes.count) + horizontalGap * CGFloat(rowNodes.count - 1)

                for (column, nodeIndex) in rowNodes.enumerated() {
                    boxFrames[nodeIndex] = CGRect(
                        x: (width - rowWidth) / 2 + CGFloat(column) * (boxWidth + horizontalGap),
                        y: rowTop,
                        width: boxWidth,
                        height: boxHeight
                    )
                }
                bottomOfLastRow = rowTop + boxHeight
                let roomForWords = roomUnderRow[row] + (row + 1 < rowCount ? roomOverRow[row + 1] : 0)
                rowTop = bottomOfLastRow + max(plainRowGap, roomForWords > 0 ? roomForWords + 44 : 0)
            }

            // Drawn row by row, each box followed by the arrows leaving it
            for nodeIndex in nodesByRow.flatMap({ $0 }) {
                let boxFrame = boxFrames[nodeIndex]
                boxFramesByElementIndex[elements.count] = boxFrame
                boxLabelsByElementIndex[elements.count] = nodes[nodeIndex].label
                stroke(ChalkStrokes.box(boxFrame))

                let boxWidth = boxFrame.width
                let labelSize = measure(nodes[nodeIndex].label, fontSize: 19, maximumWidth: boxWidth - 18)
                write(
                    nodes[nodeIndex].label,
                    in: CGRect(x: boxFrame.minX + 6, y: boxFrame.midY - labelSize.height / 2, width: boxWidth - 12, height: labelSize.height),
                    fontSize: 19
                )

                for edge in edges where edge.from == nodeIndex {
                    let place = labelPlace(from: edge.from, to: edge.to)
                    addArrow(
                        from: boxFrames[edge.from],
                        to: boxFrames[edge.to],
                        label: edge.label,
                        labelPlace: place,
                        roomForLabel: place == .underSource ? roomUnderRow[rowByNode[edge.from]]
                            : place == .aboveTarget ? roomOverRow[rowByNode[edge.to]] : 0
                    )
                }
            }

            cursorY = bottomOfLastRow + ChalkboardLayout.sectionSpacing
        }

        private mutating func addArrow(
            from source: CGRect,
            to target: CGRect,
            label: String?,
            labelPlace: ArrowLabelPlace,
            roomForLabel: CGFloat
        ) {
            let start: CGPoint
            let end: CGPoint
            let controlPoint: CGPoint

            if target.minY > source.maxY {
                // Down to a lower row
                start = CGPoint(x: source.midX, y: source.maxY + 3 + (labelPlace == .underSource ? roomForLabel : 0))
                end = CGPoint(x: target.midX, y: target.minY - 4 - (labelPlace == .aboveTarget ? roomForLabel : 0))
                controlPoint = CGPoint(x: (start.x + end.x) / 2 + 4, y: (start.y + end.y) / 2)
            } else if abs(target.minY - source.minY) < 1 {
                // Across the same row
                let isRightward = target.midX > source.midX
                start = CGPoint(x: isRightward ? source.maxX + 3 : source.minX - 3, y: source.midY)
                end = CGPoint(x: isRightward ? target.minX - 4 : target.maxX + 4, y: target.midY)
                controlPoint = CGPoint(x: (start.x + end.x) / 2, y: source.midY - 14)
            } else {
                // Back up to an earlier row, round the right hand side
                start = CGPoint(x: source.maxX + 3, y: source.midY)
                end = CGPoint(x: target.maxX + 4, y: target.midY)
                controlPoint = CGPoint(x: min(width, max(source.maxX, target.maxX) + 90), y: (start.y + end.y) / 2)
            }

            stroke(ChalkStrokes.arrow(from: start, to: end, controlPoint: controlPoint), chalkColor: .blue)

            guard let label else { return }
            switch labelPlace {
            case .underSource, .aboveTarget:
                let box = labelPlace == .underSource ? source : target
                let height = measure(label, fontSize: 16, maximumWidth: box.width).height
                let labelY = labelPlace == .underSource ? box.maxY + 2 : box.minY - height - 2
                let frame = CGRect(x: box.minX, y: labelY, width: box.width, height: height)
                arrowLabelFrames.append(frame)
                write(label, in: frame, fontSize: 16, chalkColor: .yellow)
            case .besideArrow:
                let size = measure(label, fontSize: 16, maximumWidth: 150)
                let isAcrossARow = abs(target.minY - source.minY) < 1
                // An arrow heading left is labelled on its left, away from its neighbours
                let isHeadingLeft = end.x < start.x - 20 && target.minY > source.maxY

                // Beside the middle of the curve, or further along it where the
                // middle already has words, as where two arrows cross
                func point(along distance: CGFloat) -> CGPoint {
                    CGPoint(
                        x: (1 - distance) * (1 - distance) * start.x + 2 * (1 - distance) * distance * controlPoint.x + distance * distance * end.x,
                        y: (1 - distance) * (1 - distance) * start.y + 2 * (1 - distance) * distance * controlPoint.y + distance * distance * end.y
                    )
                }
                let middle = point(along: 0.5)
                let isMiddleShared = labelledArrowMiddles.contains { hypot($0.x - middle.x, $0.y - middle.y) < 30 }
                labelledArrowMiddles.append(middle)
                let distances: [CGFloat] = isMiddleShared ? [0.22, 0.78, 0.5] : [0.5, 0.25, 0.75]
                let candidates: [CGRect] = distances.flatMap { distance in
                    let point = point(along: distance)
                    if isAcrossARow {
                        return [CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height - 2), size: size)]
                    }
                    let besideXs = [point.x - size.width - 8, point.x + 10]
                    return (isHeadingLeft ? besideXs : besideXs.reversed()).map { besideX in
                        CGRect(origin: CGPoint(x: max(0, min(width - size.width, besideX)), y: point.y - size.height / 2), size: size)
                    }
                }
                let frame = candidates.first { candidate in
                    !arrowLabelFrames.contains { $0.intersects(candidate) }
                } ?? candidates[0]
                arrowLabelFrames.append(frame)
                write(label, in: frame, fontSize: 16, chalkColor: .yellow, alignment: .leading)
            }
        }

        /// The row each box belongs in: one below the lowest box pointing to it.
        /// Arrows that would close a loop are left out of the count.
        private static func rows(nodeCount: Int, edges: [(Int, Int)]) -> [Int] {
            var forwardEdges: [(Int, Int)] = []
            var visitState = Array(repeating: 0, count: nodeCount)  // 0 new, 1 in progress, 2 done

            func visit(_ node: Int) {
                visitState[node] = 1
                for (from, to) in edges where from == node {
                    if visitState[to] == 1 { continue }
                    forwardEdges.append((from, to))
                    if visitState[to] == 0 { visit(to) }
                }
                visitState[node] = 2
            }
            for node in 0..<nodeCount where visitState[node] == 0 {
                visit(node)
            }

            var rowByNode = Array(repeating: 0, count: nodeCount)
            for _ in 0..<nodeCount {
                for (from, to) in forwardEdges {
                    rowByNode[to] = max(rowByNode[to], rowByNode[from] + 1)
                }
            }
            return rowByNode
        }

        // MARK: Function graphs

        /// Graphs side by side: two or four in two columns, otherwise three.
        mutating func addPlotGrid(_ plots: [FunctionPlot]) {
            let graphs = plots.compactMap { plot in FunctionCurve(plot: plot).map { (plot: plot, curve: $0) } }
            guard !graphs.isEmpty else { return }

            let columnGap: CGFloat = 22
            // Fewer columns on a narrow board, so each graph stays readable
            let columnsThatFit = max(1, Int((width + columnGap) / (250 + columnGap)))
            let columnCount = min(columnsThatFit, graphs.count == 1 ? 1 : (graphs.count == 2 || graphs.count == 4 ? 2 : 3))
            let cellWidth = (width - columnGap * CGFloat(columnCount - 1)) / CGFloat(columnCount)
            let plotHeight: CGFloat = graphs.count == 1 ? 220 : 140
            let cellHeight = 30 + plotHeight + 24

            for (index, graph) in graphs.enumerated() {
                let cellOrigin = CGPoint(
                    x: CGFloat(index % columnCount) * (cellWidth + columnGap),
                    y: cursorY + CGFloat(index / columnCount) * (cellHeight + 16)
                )
                addGraph(graph.plot, curve: graph.curve,
                         in: CGRect(origin: cellOrigin, size: CGSize(width: cellWidth, height: cellHeight)))
            }

            let rowCount = (graphs.count + columnCount - 1) / columnCount
            cursorY += CGFloat(rowCount) * (cellHeight + 16) - 16 + ChalkboardLayout.sectionSpacing
        }

        private mutating func addGraph(_ plot: FunctionPlot, curve: FunctionCurve, in cell: CGRect) {
            write(plot.heading, in: CGRect(x: cell.minX, y: cell.minY, width: cell.width, height: 24), fontSize: 18, chalkColor: .yellow)

            // Room on the left for the values, underneath for the positions
            let area = CGRect(x: cell.minX + 34, y: cell.minY + 32, width: cell.width - 42, height: cell.height - 32 - 22)

            func boardPoint(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(
                    x: area.minX + area.width * CGFloat((x - plot.lowestX) / (plot.highestX - plot.lowestX)),
                    y: area.maxY - area.height * CGFloat((y - curve.lowestY) / (curve.highestY - curve.lowestY))
                )
            }

            // The axes sit at zero when zero is on the graph, else along the edge
            let horizontalAxisY = boardPoint(plot.lowestX, min(max(0, curve.lowestY), curve.highestY)).y
            let verticalAxisX = boardPoint(min(max(0, plot.lowestX), plot.highestX), curve.lowestY).x
            stroke(ChalkStrokes.line(from: CGPoint(x: area.minX, y: horizontalAxisY), to: CGPoint(x: area.maxX, y: horizontalAxisY)), lineWidth: 1.8)
            stroke(ChalkStrokes.line(from: CGPoint(x: verticalAxisX, y: area.minY), to: CGPoint(x: verticalAxisX, y: area.maxY)), lineWidth: 1.8)

            let positionTicks = Self.positionTicks(from: plot.lowestX, to: plot.highestX)
            for tick in positionTicks {
                let tickX = boardPoint(tick.value, curve.lowestY).x
                var tickMark = Path()
                tickMark.move(to: CGPoint(x: tickX, y: horizontalAxisY - 3))
                tickMark.addLine(to: CGPoint(x: tickX, y: horizontalAxisY + 3))
                stroke(tickMark, lineWidth: 1.8)
                write(tick.label, in: CGRect(x: tickX - 24, y: area.maxY + 3, width: 48, height: 19), fontSize: 14)
            }

            var writtenValues = [curve.highestY, curve.lowestY]
            // Zero too, when it would not run into the other two
            let span = curve.highestY - curve.lowestY
            if curve.highestY > span * 0.15, curve.lowestY < -span * 0.15 {
                writtenValues.append(0)
            }
            var valueTicks: [(label: String, y: CGFloat)] = []
            for value in writtenValues {
                let valueY = boardPoint(plot.lowestX, value).y
                let valueLabel = value.formatted(.number.precision(.fractionLength(0...1)))
                valueTicks.append((valueLabel, valueY))
                write(
                    valueLabel,
                    in: CGRect(x: cell.minX - 4, y: valueY - 10, width: 36, height: 19),
                    fontSize: 14
                )
            }

            if !curve.asymptoteXs.isEmpty {
                var dashes = Path()
                for asymptoteX in curve.asymptoteXs {
                    let dashX = boardPoint(asymptoteX, curve.lowestY).x
                    for dashTop in stride(from: area.minY, to: area.maxY, by: 11) {
                        dashes.move(to: CGPoint(x: dashX, y: dashTop))
                        dashes.addLine(to: CGPoint(x: dashX, y: min(area.maxY, dashTop + 5)))
                    }
                }
                stroke(dashes, chalkColor: .pink, lineWidth: 1.5)
            }

            var curvePath = Path()
            for piece in curve.pieces {
                curvePath.addLines(piece.map { boardPoint($0.x, $0.y) })
            }
            stroke(curvePath, chalkColor: .blue, lineWidth: 2.5)

            graphs.append(Graph(
                heading: plot.heading,
                cell: cell,
                positionTicks: positionTicks.map { ($0.label, boardPoint($0.value, curve.lowestY).x) },
                valueTicks: valueTicks,
                zeroCrossings: curve.zeroCrossings.map { boardPoint($0.x, $0.y) },
                turningPoints: curve.turningPoints.map { boardPoint($0.x, $0.y) }
            ))
        }

        /// Where to mark the horizontal axis: in multiples of π when the range
        /// is given that way, as for trigonometry, otherwise in round numbers.
        private static func positionTicks(from lowest: Double, to highest: Double) -> [(value: Double, label: String)] {
            let span = highest - lowest

            func isMultipleOfQuarterPi(_ value: Double) -> Bool {
                let quarters = value / (.pi / 4)
                return abs(quarters - quarters.rounded()) < 1e-6
            }

            if isMultipleOfQuarterPi(lowest), isMultipleOfQuarterPi(highest), span <= 16 * .pi {
                let step = [1, 2, 4, 8, 16].map { Double($0) * .pi / 4 }.first { span / $0 <= 4.01 } ?? 4 * .pi
                return stride(from: (lowest / step - 1e-6).rounded(.up) * step, through: highest + 1e-6, by: step).map { value in
                    let quarters = Int((value / (.pi / 4)).rounded())
                    return (value, piLabel(quarters: quarters))
                }
            }

            let roughStep = span / 4
            let magnitude = pow(10, floor(log10(roughStep)))
            let step = [1, 2, 5, 10].map { $0 * magnitude }.first { $0 >= roughStep } ?? roughStep
            return stride(from: (lowest / step - 1e-6).rounded(.up) * step, through: highest + step * 1e-6, by: step).map { value in
                // Adding the steps up can leave a hair's breadth off zero
                let tidyValue = abs(value) < step * 1e-6 ? 0 : value
                return (tidyValue, tidyValue.formatted(.number.precision(.fractionLength(0...2))))
            }
        }

        /// A number of quarter turns as it is written: "π/2", "-π", "3π/4".
        private static func piLabel(quarters: Int) -> String {
            guard quarters != 0 else { return "0" }
            var numerator = quarters
            var denominator = 4
            while numerator % 2 == 0 && denominator % 2 == 0 {
                numerator /= 2
                denominator /= 2
            }
            let multiple = numerator == 1 ? "π" : (numerator == -1 ? "-π" : "\(numerator)π")
            return denominator == 1 ? multiple : "\(multiple)/\(denominator)"
        }

        // MARK: Charts

        mutating func addChart(title: String, points: [ChalkboardContent.DataPoint], isLineChart: Bool) {
            if !title.isEmpty {
                let size = measure(title, fontSize: 22, maximumWidth: width)
                write(title, in: CGRect(x: 0, y: cursorY, width: width, height: size.height), fontSize: 22, chalkColor: .yellow, alignment: .leading)
                cursorY += size.height + 6
            }

            let valueLabelHeight: CGFloat = 24
            let plotHeight: CGFloat = 170
            let plotTop = cursorY + valueLabelHeight
            let plotLeft: CGFloat = 8
            let slotWidth = (width - plotLeft * 2) / CGFloat(points.count)

            // Zero is always on the scale, so bar heights can be compared fairly
            let lowestValue = min(0, points.map(\.value).min() ?? 0)
            let highestValue = max(0, points.map(\.value).max() ?? 0)
            let valueSpan = highestValue - lowestValue > 0 ? highestValue - lowestValue : 1

            func height(of value: Double) -> CGFloat {
                plotTop + plotHeight * CGFloat((highestValue - value) / valueSpan)
            }
            let zeroY = height(of: 0)

            stroke(ChalkStrokes.line(from: CGPoint(x: 0, y: zeroY), to: CGPoint(x: width, y: zeroY)))

            // A line chart over numbers, such as the graph of a function, puts each
            // point at its true distance along the axis. Spaced evenly, log(n) at
            // 1, 2, 4, 8 would come out as a straight line
            let positionsAlongAxis = isLineChart ? Self.positionsAlongNumberAxis(of: points) : nil
            let numberAxisInset: CGFloat = 28
            let centerXs: [CGFloat] = points.indices.map { index in
                guard let positionsAlongAxis else { return plotLeft + slotWidth * (CGFloat(index) + 0.5) }
                return numberAxisInset + (width - numberAxisInset * 2) * CGFloat(positionsAlongAxis[index])
            }

            let valueTexts = points.map { $0.value.formatted(.number.precision(.fractionLength(0...2))) }
            let valueFrames: [CGRect] = points.indices.map { index in
                let labelWidth = positionsAlongAxis == nil ? slotWidth : measure(valueTexts[index], fontSize: 16, maximumWidth: width).width
                let valueY = height(of: points[index].value)
                // Below a negative value, clear of the zero line
                let labelY = points[index].value < 0 ? valueY + 4 : valueY - valueLabelHeight - 3
                // A line climbing from the first point would cross a label above it
                let isLineRisingFromFirstPoint = positionsAlongAxis != nil && index == 0 && points[1].value > points[0].value
                let labelX = isLineRisingFromFirstPoint
                    ? max(0, centerXs[index] - labelWidth - 5)
                    : centerXs[index] - labelWidth / 2
                return CGRect(x: labelX, y: labelY, width: labelWidth, height: valueLabelHeight)
            }
            // Numbers can sit close together, where writing every one would overprint
            let writtenValueIndices = positionsAlongAxis == nil ? Set(points.indices) : Self.indicesWithRoom(for: valueFrames)

            var linePath = Path()
            for (index, point) in points.enumerated() {
                let centerX = centerXs[index]
                let valueY = height(of: point.value)
                let chalkColor = ChalkboardLayout.barColors[index % ChalkboardLayout.barColors.count]

                if isLineChart {
                    let position = CGPoint(x: centerX, y: valueY)
                    if index == 0 {
                        linePath.move(to: position)
                    } else {
                        linePath.addLine(to: position)
                    }
                } else {
                    let barWidth = min(64, slotWidth * 0.6)
                    let bar = CGRect(x: centerX - barWidth / 2, y: min(valueY, zeroY), width: barWidth, height: abs(zeroY - valueY))
                    stroke(ChalkStrokes.hatchedBar(bar), chalkColor: chalkColor, lineWidth: 2)
                }

                if writtenValueIndices.contains(index) {
                    write(valueTexts[index], in: valueFrames[index], fontSize: 16)
                }
            }

            if isLineChart {
                stroke(linePath, chalkColor: .blue, lineWidth: 3)
                for (index, point) in points.enumerated() {
                    let center = CGPoint(x: centerXs[index], y: height(of: point.value))
                    stroke(Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)), chalkColor: .yellow, lineWidth: 3)
                }
            }

            // Category names go under the lowest point of the plot
            let labelTop = plotTop + plotHeight + 6 + (lowestValue < 0 ? valueLabelHeight : 0)
            let labelFrames: [CGRect] = points.indices.map { index in
                let size = measure(points[index].label, fontSize: 16, maximumWidth: positionsAlongAxis == nil ? slotWidth - 4 : width)
                let labelWidth = positionsAlongAxis == nil ? slotWidth : size.width
                return CGRect(x: centerXs[index] - labelWidth / 2, y: labelTop, width: labelWidth, height: size.height)
            }
            let writtenLabelIndices = positionsAlongAxis == nil ? Set(points.indices) : Self.indicesWithRoom(for: labelFrames)
            var tallestLabelHeight: CGFloat = 0
            for (index, point) in points.enumerated() where writtenLabelIndices.contains(index) {
                write(point.label, in: labelFrames[index], fontSize: 16)
                tallestLabelHeight = max(tallestLabelHeight, labelFrames[index].height)
            }

            cursorY = labelTop + tallestLabelHeight + ChalkboardLayout.sectionSpacing
        }

        /// Where each point falls from 0 to 1, when every label is a number and
        /// they only go up. Nil for names, such as days of the week.
        private static func positionsAlongNumberAxis(of points: [ChalkboardContent.DataPoint]) -> [Double]? {
            let numbers = points.compactMap { Double($0.label.replacingOccurrences(of: ",", with: "")) }
            guard numbers.count == points.count, numbers.count > 1,
                  zip(numbers, numbers.dropFirst()).allSatisfy({ $0 < $1 }),
                  let firstNumber = numbers.first, let lastNumber = numbers.last,
                  (lastNumber - firstNumber).isFinite else { return nil }
            return numbers.map { ($0 - firstNumber) / (lastNumber - firstNumber) }
        }

        /// Which labels can be written side by side without touching. The first
        /// and last mark the ends of the scale, so they get their places first.
        private static func indicesWithRoom(for frames: [CGRect]) -> Set<Int> {
            var writtenIndices: Set<Int> = []
            for index in [0, frames.count - 1] + Array(frames.indices.dropFirst().dropLast()) {
                let isCrowded = writtenIndices.contains { writtenIndex in
                    frames[index].minX < frames[writtenIndex].maxX + 4 && frames[writtenIndex].minX < frames[index].maxX + 4
                }
                if !isCrowded {
                    writtenIndices.insert(index)
                }
            }
            return writtenIndices
        }
    }
}

/// Strokes with a slight tremble, as if drawn by hand. The tremble comes from
/// the coordinates, so the board looks the same every time it redraws.
private enum ChalkStrokes {
    static func line(from start: CGPoint, to end: CGPoint) -> Path {
        var path = Path()
        path.move(to: start)
        addTrembling(to: &path, from: start, to: end)
        return path
    }

    private static func addTrembling(to path: inout Path, from start: CGPoint, to end: CGPoint) {
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 0 else { return }
        let segmentCount = max(1, Int(length / 22))
        // At right angles to the line
        let sideways = CGPoint(x: -(end.y - start.y) / length, y: (end.x - start.x) / length)

        for segment in 1...segmentCount {
            let progress = CGFloat(segment) / CGFloat(segmentCount)
            let offset = segment == segmentCount ? 0 : sin(start.x * 0.7 + start.y * 1.3 + CGFloat(segment) * 2.1) * 1.3
            path.addLine(to: CGPoint(
                x: start.x + (end.x - start.x) * progress + sideways.x * offset,
                y: start.y + (end.y - start.y) * progress + sideways.y * offset
            ))
        }
    }

    /// Straight strokes from point to point, back to the first when closed.
    static func lines(through points: [CGPoint], isClosed: Bool) -> Path {
        var path = Path()
        path.move(to: points[0])
        let corners = isClosed ? points + [points[0]] : points
        for (start, end) in zip(corners, corners.dropFirst()) {
            addTrembling(to: &path, from: start, to: end)
        }
        return path
    }

    /// A rounded stroke through every point (a Catmull-Rom spline).
    static func smooth(through points: [CGPoint], isClosed: Bool) -> Path {
        var path = Path()
        path.move(to: points[0])
        let segmentCount = isClosed ? points.count : points.count - 1

        /// The neighbor of a segment, which wraps around a closed outline.
        func point(_ index: Int) -> CGPoint {
            isClosed ? points[(index + points.count) % points.count] : points[min(max(0, index), points.count - 1)]
        }

        for segment in 0..<segmentCount {
            let before = point(segment - 1)
            let start = point(segment)
            let end = point(segment + 1)
            let after = point(segment + 2)
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + (end.x - before.x) / 6, y: start.y + (end.y - before.y) / 6),
                control2: CGPoint(x: end.x - (after.x - start.x) / 6, y: end.y - (after.y - start.y) / 6)
            )
        }
        return path
    }

    /// An ellipse drawn a little unevenly, running past where it started.
    static func oval(_ frame: CGRect) -> Path {
        // Enough steps that a big circle does not show its corners
        let stepCount = max(24, Int((frame.width + frame.height) / 9))
        var path = Path()
        for step in 0...(stepCount + 2) {
            let angle = CGFloat(step) / CGFloat(stepCount) * 2 * .pi - .pi / 2
            // A few slow swells around the way, as per-step tremble looks ragged
            let wobble = 1 + sin(angle * 3 + frame.minX * 0.7 + frame.minY * 1.3) * 0.012
            let point = CGPoint(
                x: frame.midX + cos(angle) * frame.width / 2 * wobble,
                y: frame.midY + sin(angle) * frame.height / 2 * wobble
            )
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }

    /// Four sides in one stroke, running a little past where it started.
    static func box(_ frame: CGRect) -> Path {
        let topLeft = CGPoint(x: frame.minX, y: frame.minY)
        let topRight = CGPoint(x: frame.maxX, y: frame.minY + 1.5)
        let bottomRight = CGPoint(x: frame.maxX - 1, y: frame.maxY)
        let bottomLeft = CGPoint(x: frame.minX + 1, y: frame.maxY - 1.5)

        var path = Path()
        path.move(to: topLeft)
        addTrembling(to: &path, from: topLeft, to: topRight)
        addTrembling(to: &path, from: topRight, to: bottomRight)
        addTrembling(to: &path, from: bottomRight, to: bottomLeft)
        addTrembling(to: &path, from: bottomLeft, to: CGPoint(x: topLeft.x, y: topLeft.y - 3))
        return path
    }

    /// A bar outlined and shaded with slanting strokes.
    static func hatchedBar(_ bar: CGRect) -> Path {
        var path = box(bar)
        let spacing: CGFloat = 13
        var diagonalOffset = spacing

        // Each slant runs up and to the right, clipped to the bar
        while diagonalOffset < bar.width + bar.height {
            let start = CGPoint(
                x: bar.minX + max(0, diagonalOffset - bar.height),
                y: bar.minY + min(bar.height, diagonalOffset)
            )
            let end = CGPoint(
                x: bar.minX + min(bar.width, diagonalOffset),
                y: bar.minY + max(0, diagonalOffset - bar.width)
            )
            path.move(to: start)
            path.addLine(to: end)
            diagonalOffset += spacing
        }
        return path
    }

    static func arrow(from start: CGPoint, to end: CGPoint, controlPoint: CGPoint) -> Path {
        var path = Path()
        path.move(to: start)
        path.addQuadCurve(to: end, control: controlPoint)

        // The head follows the direction the curve arrives from
        let arrivalAngle = atan2(end.y - controlPoint.y, end.x - controlPoint.x)
        let headLength: CGFloat = 11

        func headEnd(turnedBy turnAngle: CGFloat) -> CGPoint {
            CGPoint(
                x: end.x - cos(arrivalAngle + turnAngle) * headLength,
                y: end.y - sin(arrivalAngle + turnAngle) * headLength
            )
        }

        path.move(to: headEnd(turnedBy: 0.5))
        path.addLine(to: end)
        path.addLine(to: headEnd(turnedBy: -0.5))
        return path
    }
}
