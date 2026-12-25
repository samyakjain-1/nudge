//
//  Model3DContent.swift
//  Nudge
//
//  What goes into a 3D model. The assistant asks for one with a block that says
//  what to build:
//
//      [MODEL]
//      title: bicycle
//      build: a red road bicycle, naming the frame, wheels, seat and pedals
//      [/MODEL]
//
//  A second model then answers with one part on each line, which is read here:
//
//      front wheel | ring 1 0.08 at 1.5,1,0 turn 90,0,0 color #222222
//

import CoreGraphics
import Foundation

/// One "[MODEL]" block.
nonisolated struct Model3DRequest: Equatable {
    var title: String?
    /// What to build or what to change, for the model that makes the parts.
    var buildDescription: String?
    /// Parts written straight into the block, which need no second model.
    var writtenParts: [Model3DPart]
    var writtenPartLines: [String]
    var keptAreas: [ChalkboardContent.KeptArea]
    /// The titles of models to take down, or "all".
    var titlesToClose: [String]

    init?(block: String) {
        var parsedTitle: String?
        var parsedDescription: String?
        var parsedParts: [Model3DPart] = []
        var parsedPartLines: [String] = []
        var parsedKeptAreas: [ChalkboardContent.KeptArea] = []
        var parsedTitlesToClose: [String] = []

        for rawLine in block.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") || line.isEmpty { continue }

            if let text = ChalkboardContent.value(of: "title", in: line) {
                parsedTitle = text.isEmpty ? nil : String(text.prefix(60))
            } else if let text = ChalkboardContent.value(of: "build", in: line) {
                parsedDescription = text.isEmpty ? nil : text
            } else if let text = ChalkboardContent.value(of: "keep", in: line) {
                if parsedKeptAreas.count < 3, let keptArea = ChalkboardContent.keptArea(from: text) {
                    parsedKeptAreas.append(keptArea)
                }
            } else if let text = ChalkboardContent.value(of: "close", in: line) {
                if !text.isEmpty { parsedTitlesToClose.append(text) }
            } else if let formula = ChalkboardContent.value(of: "surface", in: line) {
                let partLine = "surface | surface " + formula
                if let part = Model3DPart(line: partLine) {
                    parsedParts.append(part)
                    parsedPartLines.append(partLine)
                }
            } else if let part = Model3DPart(line: line) {
                parsedParts.append(part)
                parsedPartLines.append(line)
            } else if parsedDescription != nil {
                // A description that ran over onto a second line
                parsedDescription? += " " + line
            }
        }

        title = parsedTitle
        buildDescription = parsedDescription
        writtenParts = parsedParts
        writtenPartLines = parsedPartLines
        keptAreas = parsedKeptAreas
        titlesToClose = parsedTitlesToClose
        guard asksForModel || !titlesToClose.isEmpty else { return nil }
    }

    /// False for a block that only takes models down.
    var asksForModel: Bool {
        buildDescription != nil || !writtenParts.isEmpty
    }
}

/// One shape in a model, with its name and color.
nonisolated struct Model3DPart: Equatable {
    enum Shape: Equatable {
        case box(size: SIMD3<Float>)
        case sphere(radius: Float)
        case cylinder(radius: Float, height: Float)
        case cone(bottomRadius: Float, topRadius: Float, height: Float)
        /// A torus, lying flat until it is turned.
        case ring(radius: Float, thickness: Float)
        case capsule(radius: Float, height: Float)
        /// A round bar between two points.
        case rod(radius: Float, from: SIMD3<Float>, to: SIMD3<Float>)
        /// A smooth thick line through the points.
        case tube(radius: Float, points: [SIMD3<Float>])
        /// A side outline, as distance from the middle and height, spun around the upright axis.
        case lathe(profile: [SIMD2<Float>])
        /// A flat outline given thickness.
        case extrude(depth: Float, outline: [SIMD2<Float>])
        case gear(radius: Float, toothCount: Int, depth: Float)
        case spring(radius: Float, wireRadius: Float, coilCount: Float, from: SIMD3<Float>, to: SIMD3<Float>)
        /// The height over a flat grid, from a formula in x and y.
        case surface(formula: String, lowest: Float, highest: Float)
    }

    let name: String
    let shape: Shape
    /// Red, green and blue from 0 to 1.
    let color: SIMD3<Float>
    let position: SIMD3<Float>
    let turnDegrees: SIMD3<Float>
    let stretch: SIMD3<Float>

    private static let largestNumber: Float = 100_000
    private static let maximumPointCount = 64
    private static let keywords: Set<String> = ["at", "turn", "stretch", "color", "from", "to", "through", "points", "outline"]

    /// Reads "name | shape numbers at x,y,z ... color #rrggbb". The name is
    /// optional. Nil for anything else, so stray text is ignored.
    init?(line: String) {
        let pipeSplit = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let shapeText = String(pipeSplit.last ?? "").trimmingCharacters(in: .whitespaces)
        var words = shapeText.split(separator: " ").map(String.init)
        guard let kind = words.first?.lowercased() else { return nil }
        words.removeFirst()

        let writtenName = pipeSplit.count > 1 ? pipeSplit[0].trimmingCharacters(in: .whitespaces) : ""
        name = writtenName.isEmpty ? kind : String(writtenName.prefix(40))

        if kind == "surface" {
            guard let surface = Self.surfaceShape(from: words.joined(separator: " ")) else { return nil }
            shape = surface
            color = [0.45, 0.65, 0.95]
            position = .zero
            turnDegrees = .zero
            stretch = [1, 1, 1]
            return
        }

        // The sizes come first, then each keyword with what follows it
        var sizes: [Float] = []
        var fields: [String: [String]] = [:]
        var currentKeyword: String?
        for word in words {
            if Self.keywords.contains(word.lowercased()) {
                currentKeyword = word.lowercased()
                fields[word.lowercased()] = []
            } else if let currentKeyword {
                fields[currentKeyword]?.append(word)
            } else {
                sizes += Self.numbers(word)
            }
        }

        func point(_ keyword: String) -> SIMD3<Float>? {
            let values = Self.numbers(fields[keyword]?.joined(separator: ",") ?? "")
            return values.count == 3 ? SIMD3(values[0], values[1], values[2]) : nil
        }
        func pointList(_ keyword: String, dimensions: Int) -> [[Float]] {
            (fields[keyword] ?? []).prefix(Self.maximumPointCount).compactMap { word in
                let values = Self.numbers(word)
                return values.count == dimensions ? values : nil
            }
        }

        switch (kind, sizes.count) {
        case ("box", 3):
            shape = .box(size: [abs(sizes[0]), abs(sizes[1]), abs(sizes[2])])
        case ("sphere", 1):
            shape = .sphere(radius: abs(sizes[0]))
        case ("cylinder", 2):
            shape = .cylinder(radius: abs(sizes[0]), height: abs(sizes[1]))
        case ("cone", 3):
            shape = .cone(bottomRadius: abs(sizes[0]), topRadius: abs(sizes[1]), height: abs(sizes[2]))
        case ("ring", 2):
            shape = .ring(radius: abs(sizes[0]), thickness: abs(sizes[1]))
        case ("capsule", 2):
            shape = .capsule(radius: abs(sizes[0]), height: abs(sizes[1]))
        case ("rod", 1):
            guard let start = point("from"), let end = point("to"), start != end else { return nil }
            shape = .rod(radius: abs(sizes[0]), from: start, to: end)
        case ("tube", 1), ("blob", 1):
            let points = pointList("through", dimensions: 3).map { SIMD3($0[0], $0[1], $0[2]) }
            guard points.count >= 2 else { return nil }
            shape = .tube(radius: abs(sizes[0]), points: points)
        case ("lathe", 0):
            let profile = pointList("points", dimensions: 2).map { SIMD2(abs($0[0]), $0[1]) }
            guard profile.count >= 2 else { return nil }
            shape = .lathe(profile: profile)
        case ("extrude", 1):
            let outline = pointList("outline", dimensions: 2).map { SIMD2($0[0], $0[1]) }
            guard outline.count >= 3 else { return nil }
            shape = .extrude(depth: abs(sizes[0]), outline: outline)
        case ("gear", 3):
            shape = .gear(radius: abs(sizes[0]), toothCount: Int(min(max(sizes[1], 4), 60)), depth: abs(sizes[2]))
        case ("spring", 3):
            guard let start = point("from"), let end = point("to"), start != end else { return nil }
            shape = .spring(radius: abs(sizes[0]), wireRadius: abs(sizes[1]), coilCount: min(max(abs(sizes[2]), 1), 30), from: start, to: end)
        default:
            return nil
        }

        guard let colorWord = fields["color"]?.first, let parsedColor = Self.color(from: colorWord) else { return nil }
        color = parsedColor
        position = point("at") ?? .zero
        turnDegrees = point("turn") ?? .zero
        stretch = point("stretch") ?? [1, 1, 1]
    }

    /// "1,2,3" as numbers. Anything that is not a sensible number is left out.
    private static func numbers(_ text: String) -> [Float] {
        text.split(separator: ",").compactMap { piece in
            guard let number = Float(piece.trimmingCharacters(in: .whitespaces)),
                  number.isFinite, abs(number) <= largestNumber else { return nil }
            return number
        }
    }

    private static func color(from text: String) -> SIMD3<Float>? {
        let digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        return SIMD3(Float(value >> 16 & 255), Float(value >> 8 & 255), Float(value & 255)) / 255
    }

    /// "sin(x)*cos(y) from -3 to 3", with the range optional and used for both x and y.
    private static func surfaceShape(from text: String) -> Shape? {
        var formula = text.lowercased()
        var lowest: Float = -3
        var highest: Float = 3

        if let fromRange = formula.range(of: " from ", options: .backwards) {
            let bounds = String(formula[fromRange.upperBound...]).components(separatedBy: " to ")
            guard bounds.count == 2,
                  let lowestValue = MathExpression(bounds[0])?.constantValue,
                  let highestValue = MathExpression(bounds[1])?.constantValue else { return nil }
            lowest = Float(lowestValue)
            highest = Float(highestValue)
            formula = String(formula[..<fromRange.lowerBound])
        }
        // "z = x^2 + y^2" means the same as "x^2 + y^2"
        if let equalsIndex = formula.lastIndex(of: "=") {
            formula = String(formula[formula.index(after: equalsIndex)...])
        }
        formula = formula.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))

        guard lowest < highest, (highest - lowest).isFinite,
              MathExpression(formula, allowsSecondVariable: true) != nil else { return nil }
        return .surface(formula: formula, lowest: lowest, highest: highest)
    }
}
