//
//  ChalkboardContent.swift
//  Nudge
//
//  What goes on the chalkboard, and how it is read from the block Claude puts at
//  the end of a reply. Claude gives the content, never where on the board it
//  goes; "keep" says what on the screen the board should not cover:
//
//      [BOARD]
//      keep: 820,120 1200,700
//      title: How a page loads
//      text: Your browser asks, the server answers.
//      flow:
//      a = You type a name
//      b = DNS finds the number
//      a -> b | asks
//      bars: Seconds to load
//      html | 0.4
//      line: Visitors
//      jan | 10
//      table: TCP and UDP
//      | TCP | UDP
//      order | kept | any order
//      sketch: A lever
//      line 40,120 360,90
//      plot: sin(x) from 0 to 2pi
//      [/BOARD]
//

import CoreGraphics
import Foundation

nonisolated struct ChalkboardContent: Equatable {
    struct FlowNode: Equatable {
        let identifier: String
        var label: String
    }

    struct FlowLink: Equatable {
        let fromIdentifier: String
        let toIdentifier: String
        let label: String?
    }

    struct DataPoint: Equatable {
        let label: String
        let value: Double
    }

    /// Something on the user's screen, in screenshot pixels, to leave visible.
    struct KeptArea: Equatable {
        let box: CGRect
        /// Nil for the screen the cursor is on.
        let screenNumber: Int?
    }

    /// One part of the board. They are stacked in the order Claude wrote them.
    enum Section: Equatable {
        case text(String)
        case flowchart(nodes: [FlowNode], links: [FlowLink])
        case barChart(title: String, points: [DataPoint])
        case lineChart(title: String, points: [DataPoint])
        case plot(FunctionPlot)
        /// The first row holds the column headings, and every row is as long as it.
        case table(title: String, rows: [[String]])
        /// A freehand drawing, laid out on its own grid.
        case sketch(title: String, shapes: [SketchShape])
    }

    var title: String?
    var sections: [Section]
    var keptAreas: [KeptArea]
    /// The user asked for the board to get out of the way.
    var isMoveRequested: Bool
    /// The lines as Claude wrote them, without the ones that only apply once, so
    /// that later requests can say what is on the board.
    var writtenLines: [String]

    // Limits that keep a board readable
    private static let maximumSectionCount = 14
    private static let maximumFlowNodeCount = 14
    private static let maximumDataPointCount = 12
    private static let maximumPlotCount = 9
    private static let maximumTableColumnCount = 5
    /// The headings and eight rows under them.
    private static let maximumTableRowCount = 9
    private static let maximumSketchShapeCount = 60
    private static let maximumKeptAreaCount = 3

    /// Reads a board block. Lines it does not understand are skipped, and nil
    /// means there was nothing to show.
    init?(block: String) {
        var parsedTitle: String?
        var parsedSections: [Section] = []

        // The flowchart or chart that the following lines belong to
        var openPart: OpenPart = .nothing
        var plotCount = 0
        var parsedKeptAreas: [KeptArea] = []
        var didFindMoveLine = false
        var linesToKeep: [String] = []

        func closeOpenPart() {
            switch openPart {
            case .nothing:
                break
            case .flow(let nodes, let links):
                if !nodes.isEmpty {
                    parsedSections.append(.flowchart(nodes: nodes, links: links))
                }
            case .chart(let isLineChart, let title, let points):
                if !points.isEmpty {
                    parsedSections.append(isLineChart
                        ? .lineChart(title: title, points: points)
                        : .barChart(title: title, points: points))
                }
            case .table(let title, let rows):
                if let fullRows = Self.rowsOfEqualLength(rows) {
                    parsedSections.append(.table(title: title, rows: fullRows))
                }
            case .sketch(let title, let shapes):
                if !shapes.isEmpty {
                    parsedSections.append(.sketch(title: title, shapes: shapes))
                }
            }
            openPart = .nothing
        }

        for rawLine in block.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("[") || Self.value(of: "close", in: line) != nil { continue }
            if line.lowercased() != "move" && Self.value(of: "keep", in: line) == nil {
                linesToKeep.append(line)
            }

            if line.lowercased() == "move" {
                didFindMoveLine = true
            } else if let areaText = Self.value(of: "keep", in: line) {
                if parsedKeptAreas.count < Self.maximumKeptAreaCount, let keptArea = Self.keptArea(from: areaText) {
                    parsedKeptAreas.append(keptArea)
                }
            } else if let title = Self.value(of: "title", in: line) {
                parsedTitle = title
            } else if let text = Self.value(of: "text", in: line) {
                closeOpenPart()
                if !text.isEmpty {
                    parsedSections.append(.text(text))
                }
            } else if let functionLine = Self.value(of: "plot", in: line) {
                closeOpenPart()
                if plotCount < Self.maximumPlotCount, let plot = FunctionPlot(line: functionLine) {
                    parsedSections.append(.plot(plot))
                    plotCount += 1
                }
            } else if Self.value(of: "flow", in: line) != nil {
                closeOpenPart()
                openPart = .flow(nodes: [], links: [])
            } else if let title = Self.value(of: "bars", in: line) {
                closeOpenPart()
                openPart = .chart(isLineChart: false, title: title, points: [])
            } else if let title = Self.value(of: "line", in: line) {
                closeOpenPart()
                openPart = .chart(isLineChart: true, title: title, points: [])
            } else if let title = Self.value(of: "table", in: line) {
                closeOpenPart()
                openPart = .table(title: title, rows: [])
            } else if let title = Self.value(of: "sketch", in: line) {
                closeOpenPart()
                openPart = .sketch(title: title, shapes: [])
            } else {
                switch openPart {
                case .nothing:
                    break
                case .flow(var nodes, var links):
                    Self.readFlowLine(line, nodes: &nodes, links: &links)
                    openPart = .flow(nodes: nodes, links: links)
                case .chart(let isLineChart, let title, var points):
                    if points.count < Self.maximumDataPointCount, let point = Self.dataPoint(fromLine: line) {
                        points.append(point)
                    }
                    openPart = .chart(isLineChart: isLineChart, title: title, points: points)
                case .table(let title, var rows):
                    if rows.count < Self.maximumTableRowCount, let row = Self.tableRow(fromLine: line) {
                        rows.append(row)
                    }
                    openPart = .table(title: title, rows: rows)
                case .sketch(let title, var shapes):
                    if shapes.count < Self.maximumSketchShapeCount, let shape = SketchShape(line: line) {
                        shapes.append(shape)
                    }
                    openPart = .sketch(title: title, shapes: shapes)
                }
            }
        }
        closeOpenPart()

        guard parsedTitle != nil || !parsedSections.isEmpty else { return nil }
        title = parsedTitle
        sections = Array(parsedSections.prefix(Self.maximumSectionCount))
        keptAreas = parsedKeptAreas
        isMoveRequested = didFindMoveLine
        writtenLines = linesToKeep
    }

    /// The titles after "close:" in a block, which may hold nothing else.
    static func titlesToClose(inBlock block: String) -> [String] {
        block.split(whereSeparator: \.isNewline).compactMap { rawLine in
            value(of: "close", in: rawLine.trimmingCharacters(in: .whitespaces))
        }
        .filter { !$0.isEmpty }
    }

    /// A block with the title of a board that is up is a new version of it.
    func isNewVersion(of otherContent: ChalkboardContent) -> Bool {
        title?.lowercased() == otherContent.title?.lowercased()
    }

    /// "x1,y1 x2,y2", optionally followed by "screen2".
    static func keptArea(from text: String) -> KeptArea? {
        var words = text.lowercased().split(separator: " ")
        var screenNumber: Int?
        if let lastWord = words.last, lastWord.hasPrefix("screen"), let number = Int(lastWord.dropFirst(6)) {
            screenNumber = number
            words.removeLast()
        }
        let numbers = words.joined(separator: " ").split { $0 == "," || $0 == " " }.compactMap { Double($0) }
        guard numbers.count == 4, numbers.allSatisfy(\.isFinite), numbers[2] > numbers[0], numbers[3] > numbers[1] else { return nil }
        return KeptArea(
            box: CGRect(x: numbers[0], y: numbers[1], width: numbers[2] - numbers[0], height: numbers[3] - numbers[1]),
            screenNumber: screenNumber
        )
    }

    private enum OpenPart {
        case nothing
        case flow(nodes: [FlowNode], links: [FlowLink])
        case chart(isLineChart: Bool, title: String, points: [DataPoint])
        case table(title: String, rows: [[String]])
        case sketch(title: String, shapes: [SketchShape])
    }

    /// The rest of a line that starts with "key:", or nil for any other line.
    static func value(of key: String, in line: String) -> String? {
        guard line.lowercased().hasPrefix(key + ":") else { return nil }
        return String(line.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
    }

    /// Either a box ("a = label") or one or more arrows ("a -> b -> c | label").
    private static func readFlowLine(_ line: String, nodes: inout [FlowNode], links: inout [FlowLink]) {
        /// Adds a box the first time its identifier is seen.
        func addNodeIfNew(_ identifier: String) -> Bool {
            if nodes.contains(where: { $0.identifier == identifier }) { return true }
            guard nodes.count < maximumFlowNodeCount else { return false }
            nodes.append(FlowNode(identifier: identifier, label: identifier))
            return true
        }

        if line.contains("->") {
            let labelSplit = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let linkLabel = labelSplit.count > 1 ? labelSplit[1].trimmingCharacters(in: .whitespaces) : ""
            let identifiers = labelSplit[0]
                .components(separatedBy: "->")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }

            for (fromIdentifier, toIdentifier) in zip(identifiers, identifiers.dropFirst()) {
                guard addNodeIfNew(fromIdentifier), addNodeIfNew(toIdentifier) else { continue }
                links.append(FlowLink(
                    fromIdentifier: fromIdentifier,
                    toIdentifier: toIdentifier,
                    label: linkLabel.isEmpty ? nil : linkLabel
                ))
            }
        } else if let equalsIndex = line.firstIndex(of: "=") {
            let identifier = line[..<equalsIndex].trimmingCharacters(in: .whitespaces)
            let label = line[line.index(after: equalsIndex)...].trimmingCharacters(in: .whitespaces)
            guard !identifier.isEmpty, !label.isEmpty, addNodeIfNew(identifier),
                  let nodeIndex = nodes.firstIndex(where: { $0.identifier == identifier }) else { return }
            nodes[nodeIndex].label = label
        }
    }

    /// "cell | cell | cell". A line that starts with "|" has an empty first
    /// cell, unless it ends with one too, which is how Markdown writes rows.
    private static func tableRow(fromLine line: String) -> [String]? {
        guard line.contains("|") else { return nil }
        var rowText = Substring(line)
        if rowText.count > 1 && rowText.hasPrefix("|") && rowText.hasSuffix("|") {
            rowText = rowText.dropFirst().dropLast()
        }
        let cells = rowText
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // Not the line of dashes Markdown puts under the headings
        guard cells.contains(where: { cell in !cell.allSatisfy { "-:".contains($0) } }) else { return nil }
        return Array(cells.prefix(maximumTableColumnCount))
    }

    /// The rows with blank cells added where short, or nil if they make no table.
    private static func rowsOfEqualLength(_ rows: [[String]]) -> [[String]]? {
        let columnCount = rows.map(\.count).max() ?? 0
        guard columnCount > 1 else { return nil }
        return rows.enumerated().map { rowIndex, row in
            let blanks = Array(repeating: "", count: columnCount - row.count)
            // Headings that are one short leave out the one over the row names
            return rowIndex == 0 && blanks.count == 1 ? blanks + row : row + blanks
        }
    }

    /// "label | 12.5". Percent signs, currency signs and thousands commas are ignored.
    private static func dataPoint(fromLine line: String) -> DataPoint? {
        guard let separatorIndex = line.lastIndex(of: "|") else { return nil }
        let label = line[..<separatorIndex].trimmingCharacters(in: .whitespaces)
        let numberText = line[line.index(after: separatorIndex)...]
            .filter { !"%$,".contains($0) }
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(numberText), value.isFinite else { return nil }
        return DataPoint(label: label, value: value)
    }
}
