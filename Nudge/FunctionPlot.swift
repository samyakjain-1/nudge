//
//  FunctionPlot.swift
//  Nudge
//
//  Graphs of math functions on the chalkboard. Claude writes only the function
//  and its range ("plot: tan(x) from 0 to 2pi") and the app works out the curve,
//  so it has its true shape, including where it shoots off to infinity.
//

import Foundation

/// One function to graph, as read from a "plot:" line.
nonisolated struct FunctionPlot: Equatable {
    let expressionText: String
    let lowestX: Double
    let highestX: Double

    /// Reads "sin(x) from 0 to 2pi". The range is optional. Nil when the
    /// function or the range cannot be understood.
    init?(line: String) {
        var functionText = line.lowercased().trimmingCharacters(in: .whitespaces)
        var lowestX = -5.0
        var highestX = 5.0

        if let fromRange = functionText.range(of: " from ", options: .backwards) {
            let bounds = String(functionText[fromRange.upperBound...]).components(separatedBy: " to ")
            guard bounds.count == 2,
                  let lowest = MathExpression(bounds[0])?.constantValue,
                  let highest = MathExpression(bounds[1])?.constantValue else { return nil }
            lowestX = lowest
            highestX = highest
            functionText = String(functionText[..<fromRange.lowerBound])
        }

        // "y = x^2" and "f(x) = x^2" mean the same as "x^2"
        if let equalsIndex = functionText.lastIndex(of: "=") {
            functionText = String(functionText[functionText.index(after: equalsIndex)...])
        }
        functionText = functionText.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))

        guard lowestX < highestX, (highestX - lowestX).isFinite, MathExpression(functionText) != nil else { return nil }
        expressionText = functionText
        self.lowestX = lowestX
        self.highestX = highestX
    }

    /// The function as it is written above its graph.
    var heading: String {
        "y = " + expressionText
            .replacingOccurrences(of: "pi", with: "π")
            .replacingOccurrences(of: "sqrt", with: "√")
            .replacingOccurrences(of: "*", with: "·")
            .replacingOccurrences(of: #"\^2(?![0-9.])"#, with: "²", options: .regularExpression)
            .replacingOccurrences(of: #"\^3(?![0-9.])"#, with: "³", options: .regularExpression)
    }
}

/// The curve of a plot, cut into the pieces that fit on the graph.
nonisolated struct FunctionCurve {
    /// Where the curve meets zero.
    var zeroCrossings: [Point] {
        let negligible = (highestY - lowestY) * 1e-6
        var crossings: [Point] = []
        for piece in pieces {
            var previousPoint: Point?
            for point in piece {
                let wasAtZero = previousPoint.map { abs($0.y) < negligible } ?? false
                if abs(point.y) < negligible {
                    // A curve that runs along zero meets it once
                    if !wasAtZero { crossings.append(Point(x: point.x, y: 0)) }
                } else if let previousPoint, !wasAtZero, (previousPoint.y < 0) != (point.y < 0) {
                    let share = previousPoint.y / (previousPoint.y - point.y)
                    crossings.append(Point(x: previousPoint.x + (point.x - previousPoint.x) * share, y: 0))
                }
                previousPoint = point
            }
        }
        return crossings
    }

    /// The tops of its hills and the bottoms of its valleys.
    var turningPoints: [Point] {
        let negligible = (highestY - lowestY) * 1e-9
        var turns: [Point] = []
        for piece in pieces {
            var wasRising: Bool?
            for (point, nextPoint) in zip(piece, piece.dropFirst()) where abs(nextPoint.y - point.y) > negligible {
                let isRising = nextPoint.y > point.y
                if let wasRising, wasRising != isRising { turns.append(point) }
                wasRising = isRising
            }
        }
        return turns
    }

    struct Point: Equatable {
        let x: Double
        let y: Double
    }

    /// The values at the bottom and top of the graph.
    let lowestY: Double
    let highestY: Double
    /// Unbroken runs of the curve, all within the graph.
    let pieces: [[Point]]
    /// Where the function shoots off to infinity between the two ends.
    let asymptoteXs: [Double]

    private static let sampleCount = 300

    init?(plot: FunctionPlot) {
        guard let expression = MathExpression(plot.expressionText) else { return nil }

        let samples: [Point] = (0...Self.sampleCount).map { index in
            let x = plot.lowestX + (plot.highestX - plot.lowestX) * Double(index) / Double(Self.sampleCount)
            return Point(x: x, y: expression.value(at: x))
        }
        let sortedValues = samples.map(\.y).filter(\.isFinite).sorted()
        guard let smallest = sortedValues.first, let largest = sortedValues.last else { return nil }

        // A few enormous values next to an asymptote would flatten everything
        // else, so then the graph covers where most of the curve is
        let low = sortedValues[sortedValues.count / 10]
        let high = sortedValues[sortedValues.count * 9 / 10]
        let isCutOff = high > low && largest - smallest > 4 * (high - low)

        var bottom = smallest
        var top = largest
        if isCutOff {
            bottom = max(smallest, low - (high - low) / 2)
            top = min(largest, high + (high - low) / 2)
            if abs(bottom) > 2 { bottom = bottom.rounded() }
            if abs(top) > 2 { top = top.rounded() }
        }
        // Start from zero when it is close by, so the axis is on the graph
        if bottom > 0, bottom < top * 0.3 { bottom = 0 }
        if top - bottom < 1e-9 {
            bottom -= 1
            top += 1
        }
        lowestY = bottom
        highestY = top

        let height = top - bottom
        func isOnGraph(_ point: Point) -> Bool {
            point.y.isFinite && point.y >= bottom - height * 1e-9 && point.y <= top + height * 1e-9
        }
        /// Two samples on either side of an asymptote must not be joined.
        func isJump(_ first: Point, _ second: Point) -> Bool {
            let change = abs(second.y - first.y)
            let isBothOnGraph = isOnGraph(first) && isOnGraph(second)
            return change > height * 0.9 && (isBothOnGraph || first.y * second.y < 0)
        }
        /// Where the line between two samples leaves the graph.
        func edgePoint(from inside: Point, to outside: Point) -> Point {
            let edge = outside.y > top ? top : bottom
            let fraction = (edge - inside.y) / (outside.y - inside.y)
            return Point(x: inside.x + (outside.x - inside.x) * fraction, y: edge)
        }

        var finishedPieces: [[Point]] = []
        var currentPiece: [Point] = []
        var foundAsymptoteXs: [Double] = []

        func finishCurrentPiece() {
            if currentPiece.count > 1 { finishedPieces.append(currentPiece) }
            currentPiece = []
        }

        for index in samples.indices {
            let sample = samples[index]
            guard index > 0 else {
                if isOnGraph(sample) { currentPiece = [sample] }
                continue
            }
            let previous = samples[index - 1]

            guard previous.y.isFinite, sample.y.isFinite else {
                finishCurrentPiece()
                if isOnGraph(sample) { currentPiece = [sample] }
                if isCutOff, !sample.y.isFinite, index < Self.sampleCount { foundAsymptoteXs.append(sample.x) }
                continue
            }

            if isCutOff, !isOnGraph(previous), !isOnGraph(sample), previous.y * sample.y < 0 {
                foundAsymptoteXs.append((previous.x + sample.x) / 2)
            }

            if isJump(previous, sample) {
                finishCurrentPiece()
                if isOnGraph(sample) { currentPiece = [sample] }
            } else if isOnGraph(previous), isOnGraph(sample) {
                currentPiece.append(sample)
            } else if isOnGraph(previous) {
                currentPiece.append(edgePoint(from: previous, to: sample))
                finishCurrentPiece()
            } else if isOnGraph(sample) {
                currentPiece = [edgePoint(from: sample, to: previous), sample]
            }
        }
        finishCurrentPiece()

        guard !finishedPieces.isEmpty else { return nil }
        pieces = finishedPieces
        asymptoteXs = foundAsymptoteXs
    }
}

/// A function written as text, such as "2 sin(x) + 1". Only the arithmetic and
/// functions listed here are understood, so nothing Claude writes is ever run.
nonisolated struct MathExpression {
    private indirect enum Node {
        case number(Double)
        case variable
        case secondVariable
        case negated(Node)
        case operation(Character, Node, Node)
        case function(String, Node)
    }

    private enum Token: Equatable {
        case number(Double)
        case name(String)
        case symbol(Character)
    }

    private static let functions: [String: @Sendable (Double) -> Double] = [
        "sin": { sin($0) }, "cos": { cos($0) }, "tan": { tan($0) },
        "cot": { 1 / tan($0) }, "sec": { 1 / cos($0) }, "csc": { 1 / sin($0) },
        "asin": { asin($0) }, "acos": { acos($0) }, "atan": { atan($0) },
        "sinh": { sinh($0) }, "cosh": { cosh($0) }, "tanh": { tanh($0) },
        "sqrt": { sqrt($0) }, "abs": { abs($0) }, "exp": { exp($0) },
        "ln": { log($0) }, "log": { log10($0) }, "log2": { log2($0) }, "log10": { log10($0) }
    ]

    /// Longer names first, so "asin" is not read as "a" followed by "sin".
    private static let knownNames = (Array(functions.keys) + ["pi", "e", "x", "y"]).sorted { $0.count > $1.count }

    private static let maximumLength = 80

    private let root: Node
    private let usesVariable: Bool

    /// - Parameter allowsSecondVariable: Also reads y, for a surface over x and y.
    init?(_ text: String, allowsSecondVariable: Bool = false) {
        guard let tokens = Self.tokens(in: text), !tokens.isEmpty,
              allowsSecondVariable || !tokens.contains(.name("y")) else { return nil }
        var parser = Parser(tokens: tokens)
        guard let root = parser.sum(), parser.isAtEnd else { return nil }
        self.root = root
        usesVariable = tokens.contains(.name("x")) || tokens.contains(.name("y"))
    }

    /// The value of a function of x, or of x and y. Not finite where it is undefined.
    func value(at x: Double, y: Double = 0) -> Double {
        Self.evaluate(root, x: x, y: y)
    }

    /// The value of an expression without x in it, such as "2pi".
    var constantValue: Double? {
        guard !usesVariable else { return nil }
        let result = value(at: 0)
        return result.isFinite ? result : nil
    }

    private static func evaluate(_ node: Node, x: Double, y: Double) -> Double {
        switch node {
        case .number(let number): return number
        case .variable: return x
        case .secondVariable: return y
        case .negated(let inner): return -evaluate(inner, x: x, y: y)
        case .function(let name, let argument): return functions[name]?(evaluate(argument, x: x, y: y)) ?? .nan
        case .operation(let symbol, let left, let right):
            let leftValue = evaluate(left, x: x, y: y)
            let rightValue = evaluate(right, x: x, y: y)
            switch symbol {
            case "+": return leftValue + rightValue
            case "-": return leftValue - rightValue
            case "*": return leftValue * rightValue
            case "/": return leftValue / rightValue
            default: return pow(leftValue, rightValue)
            }
        }
    }

    private static func tokens(in text: String) -> [Token]? {
        let tidied = text.lowercased()
            .replacingOccurrences(of: "π", with: "pi")
            .replacingOccurrences(of: "θ", with: "x")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "**", with: "^")
            .replacingOccurrences(of: "·", with: "*")
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "²", with: "^2")
            .replacingOccurrences(of: "³", with: "^3")
        guard tidied.count <= maximumLength else { return nil }

        var tokens: [Token] = []
        var remaining = Substring(tidied)
        while let character = remaining.first {
            if character.isWhitespace {
                remaining.removeFirst()
            } else if character.isASCII, character.isNumber || character == "." {
                let digits = remaining.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
                guard let number = Double(digits) else { return nil }
                tokens.append(.number(number))
                remaining.removeFirst(digits.count)
            } else if let name = knownNames.first(where: { remaining.hasPrefix($0) }) {
                tokens.append(.name(name))
                remaining.removeFirst(name.count)
            } else if "+-*/^()".contains(character) {
                tokens.append(.symbol(character))
                remaining.removeFirst()
            } else {
                return nil
            }
        }
        return tokens
    }

    /// Reads the tokens with the usual order of operations.
    private struct Parser {
        let tokens: [Token]
        var position = 0

        init(tokens: [Token]) {
            self.tokens = tokens
        }

        var isAtEnd: Bool { position == tokens.count }
        private var nextToken: Token? { position < tokens.count ? tokens[position] : nil }

        private mutating func take(_ symbol: Character) -> Bool {
            guard nextToken == .symbol(symbol) else { return false }
            position += 1
            return true
        }

        mutating func sum() -> Node? {
            guard var result = product() else { return nil }
            while true {
                if take("+") {
                    guard let right = product() else { return nil }
                    result = .operation("+", result, right)
                } else if take("-") {
                    guard let right = product() else { return nil }
                    result = .operation("-", result, right)
                } else {
                    return result
                }
            }
        }

        private mutating func product() -> Node? {
            guard var result = signed() else { return nil }
            while true {
                if take("*") {
                    guard let right = signed() else { return nil }
                    result = .operation("*", result, right)
                } else if take("/") {
                    guard let right = signed() else { return nil }
                    result = .operation("/", result, right)
                } else if isStartOfValue {
                    // "2x" and "3 sin(x)" multiply without a sign
                    guard let right = power() else { return nil }
                    result = .operation("*", result, right)
                } else {
                    return result
                }
            }
        }

        private var isStartOfValue: Bool {
            switch nextToken {
            case .number, .name, .symbol("("): return true
            default: return false
            }
        }

        private mutating func signed() -> Node? {
            if take("-") { return signed().map { .negated($0) } }
            if take("+") { return signed() }
            return power()
        }

        private mutating func power() -> Node? {
            guard let base = value() else { return nil }
            guard take("^") else { return base }
            guard let exponent = signed() else { return nil }
            return .operation("^", base, exponent)
        }

        private mutating func value() -> Node? {
            if take("(") {
                guard let inner = sum(), take(")") else { return nil }
                return inner
            }
            guard let token = nextToken else { return nil }
            position += 1

            switch token {
            case .number(let number):
                return .number(number)
            case .name("x"):
                return .variable
            case .name("y"):
                return .secondVariable
            case .name("pi"):
                return .number(.pi)
            case .name("e"):
                return .number(M_E)
            case .name(let functionName):
                // "sin^2(x)" is the square of sin(x)
                var exponent: Node?
                if take("^") {
                    guard let written = value() else { return nil }
                    exponent = written
                }
                guard take("("), let argument = sum(), take(")") else { return nil }
                let applied = Node.function(functionName, argument)
                guard let exponent else { return applied }
                return .operation("^", applied, exponent)
            case .symbol:
                return nil
            }
        }
    }
}
