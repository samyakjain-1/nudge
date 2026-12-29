//
//  ScreenDrawing.swift
//  Nudge
//
//  The marks Nudge can draw on screen, and how Claude's reply is split into what
//  to say and what to show. A reply that draws on screen ends with a block such as:
//
//      [DRAW:screen2]
//      circle 100,40 180,62
//      arrow 300,200 185,60
//      write 310,210 click here
//      [/DRAW]
//

import CoreGraphics
import Foundation

/// One marker stroke or handwritten note.
nonisolated struct ScreenDrawingMark: Equatable {
    enum Kind: Equatable {
        case circle
        case underline
        case arrow
        case note(String)
    }

    let kind: Kind
    /// For a circle, one corner of the box it goes around, and `end` the opposite
    /// one. For an arrow, its tail, and `end` its tip. For a note, the left end of
    /// the writing, with `end` unused.
    let start: CGPoint
    let end: CGPoint
}

/// Marks ready to draw on one display, in points from its top-left corner.
nonisolated struct ScreenDrawing: Equatable, Identifiable {
    let id = UUID()
    let displayFrame: CGRect
    let marks: [ScreenDrawingMark]
    /// Where the pointer sets off from to draw them.
    var penRestingPoint: CGPoint
    /// Chalkboards with marks on them, which stay bright so they can be read.
    var undimmedBoardFrames: [CGRect] = []
}

/// Claude's reply, split into what to say and what to show.
nonisolated struct DrawingReply {
    /// The reply without its blocks. It may still hold a point tag.
    let replyText: String
    /// Screen marks in screenshot pixels. Empty if there was no finished block.
    let marks: [ScreenDrawingMark]
    /// Which screen the marks are on (1-based), or nil for the cursor's screen.
    let screenNumber: Int?
    /// What to put on chalkboards, one for each board block.
    let chalkboardContents: [ChalkboardContent]
    /// The titles of boards to take down, or "all".
    let chalkboardTitlesToClose: [String]
    /// The 3D models to build, change or take down, one for each model block.
    let modelRequests: [Model3DRequest]
    /// Text to put on a card for pasting, if any.
    let pasteRequest: PasteRequest?
    /// What the arrow marks on Nudge's windows while the reply is explained.
    let guideCues: [GuideCue]
    /// Pictures to put up or take down, if any.
    let pictureRequest: PictureRequest?
    /// Sticky notes to put up or take down, if any.
    let stickyNotes: StickyNotesRequest?
    /// The walkthrough step to do now, or that it is finished, if there is one.
    let walkthroughReply: WalkthroughReply?
    /// A small drawing shown in the chat with a typed message's answer.
    let chatSketch: ChalkboardContent?
    /// The blocks as Claude wrote them, kept so follow-up questions know what was shown.
    let drawingBlock: String?

    /// The names a block can open with, as in "[DRAW]", "[BOARD]" and "[NOTES]".
    private static let screenBlockName = "DRAW"
    private static let chalkboardBlockName = "BOARD"
    private static let notesBlockName = "NOTES"
    private static let walkthroughBlockName = "STEP"
    private static let modelBlockName = "MODEL"
    private static let pictureBlockName = "PICTURE"
    private static let marksBlockName = "MARKS"
    private static let pasteBlockName = "PASTE"
    private static let chatSketchBlockName = "SKETCH"
    /// More than this would bury the screen in ink.
    private static let maximumMarkCount = 20

    /// What Claude has said before its first block, or nil while no block has
    /// started. Used on a reply that is still arriving.
    static func textBeforeDrawing(in partialReplyText: String) -> String? {
        let openingRanges = [screenBlockName, chalkboardBlockName, notesBlockName, walkthroughBlockName, modelBlockName, pictureBlockName, marksBlockName, pasteBlockName, chatSketchBlockName].compactMap {
            partialReplyText.range(of: "[" + $0)
        }
        guard let firstOpeningIndex = openingRanges.map(\.lowerBound).min() else { return nil }
        return String(partialReplyText[..<firstOpeningIndex])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(fullReplyText: String) {
        var remainingText = fullReplyText
        // Taken out first, as text to paste may itself hold another block's name,
        // and whichever of the two opens first for the same reason
        let walkthroughBlock: String?
        let pasteBlock: String?
        let pasteOpening = remainingText.range(of: "[" + Self.pasteBlockName)?.lowerBound
        let walkthroughOpening = remainingText.range(of: "[" + Self.walkthroughBlockName)?.lowerBound
        if let pasteOpening, pasteOpening < walkthroughOpening ?? remainingText.endIndex {
            pasteBlock = Self.removeBlock(named: Self.pasteBlockName, from: &remainingText)
            walkthroughBlock = Self.removeBlock(named: Self.walkthroughBlockName, from: &remainingText)
        } else {
            walkthroughBlock = Self.removeBlock(named: Self.walkthroughBlockName, from: &remainingText)
            pasteBlock = Self.removeBlock(named: Self.pasteBlockName, from: &remainingText)
        }
        let screenBlock = Self.removeBlock(named: Self.screenBlockName, from: &remainingText)
        var chalkboardBlocks: [String] = []
        while let chalkboardBlock = Self.removeBlock(named: Self.chalkboardBlockName, from: &remainingText) {
            chalkboardBlocks.append(chalkboardBlock)
        }
        let chatSketchBlock = Self.removeBlock(named: Self.chatSketchBlockName, from: &remainingText)
        var modelBlocks: [String] = []
        while let modelBlock = Self.removeBlock(named: Self.modelBlockName, from: &remainingText) {
            modelBlocks.append(modelBlock)
        }
        var pictureBlocks: [String] = []
        while let pictureBlock = Self.removeBlock(named: Self.pictureBlockName, from: &remainingText) {
            pictureBlocks.append(pictureBlock)
        }
        var marksBlocks: [String] = []
        while let marksBlock = Self.removeBlock(named: Self.marksBlockName, from: &remainingText) {
            marksBlocks.append(marksBlock)
        }
        let notesBlock = Self.removeBlock(named: Self.notesBlockName, from: &remainingText)

        replyText = remainingText.trimmingCharacters(in: .whitespacesAndNewlines)
        let titlesToClose = chalkboardBlocks.flatMap { ChalkboardContent.titlesToClose(inBlock: $0) }
        chalkboardTitlesToClose = titlesToClose
        chalkboardContents = chalkboardBlocks.compactMap { ChalkboardContent(block: $0) }.filter { content in
            // Claude sometimes repeats the title of the board it closes, which is
            // not a request for an empty one
            !content.sections.isEmpty || !titlesToClose.contains { $0.lowercased() == content.title?.lowercased() }
        }

        modelRequests = modelBlocks.compactMap { Model3DRequest(block: $0) }
        guideCues = GuideCue.cues(inBlock: marksBlocks.joined(separator: "\n"))
        // Several picture blocks are read as one
        pictureRequest = PictureRequest(block: pictureBlocks.joined(separator: "\n"))
        stickyNotes = notesBlock.flatMap { StickyNotesRequest(block: $0) }
        walkthroughReply = walkthroughBlock.flatMap { WalkthroughReply(block: $0) }
        // Read the way a board's sketch is. The bracketed lines are skipped
        chatSketch = chatSketchBlock
            .flatMap { ChalkboardContent(block: "sketch:\n" + $0) }
            .flatMap { $0.sections.isEmpty ? nil : $0 }
        pasteRequest = pasteBlock.flatMap { PasteRequest(block: $0) }

        let blocks = ([screenBlock] + chalkboardBlocks + modelBlocks + pictureBlocks + marksBlocks + [notesBlock, walkthroughBlock, pasteBlock, chatSketchBlock]).compactMap { $0 }
        drawingBlock = blocks.isEmpty ? nil : blocks.joined(separator: "\n")

        let screenBlockLines = (screenBlock ?? "").split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        screenNumber = screenBlockLines.first
            .flatMap { Self.captureGroups(of: #"^\[DRAW:screen(\d+)\]"#, in: $0) }
            .flatMap { Int($0[0]) }
        marks = Array(screenBlockLines.compactMap(Self.mark(fromLine:)).prefix(Self.maximumMarkCount))
    }

    /// Takes "[NAME…[/NAME]" out of the text and returns it. A block that never
    /// closes was cut off, so it is removed and nothing from it is shown.
    private static func removeBlock(named blockName: String, from text: inout String) -> String? {
        guard let openingRange = text.range(of: "[" + blockName) else { return nil }
        guard let closingRange = text.range(
            of: "[/" + blockName + "]",
            range: openingRange.upperBound..<text.endIndex
        ) else {
            text = String(text[..<openingRange.lowerBound])
            return nil
        }

        let block = String(text[openingRange.lowerBound..<closingRange.upperBound])
        text.removeSubrange(openingRange.lowerBound..<closingRange.upperBound)
        return block
    }

    private static func mark(fromLine line: String) -> ScreenDrawingMark? {
        let number = #"(\d+(?:\.\d+)?)"#
        let point = number + #"\s*,\s*"# + number

        if let groups = captureGroups(of: "^(circle|underline|arrow)\\s+\(point)\\s+\(point)$", in: line),
           let startX = Double(groups[1]), let startY = Double(groups[2]),
           let endX = Double(groups[3]), let endY = Double(groups[4]) {
            let kind: ScreenDrawingMark.Kind = groups[0] == "circle"
                ? .circle
                : (groups[0] == "underline" ? .underline : .arrow)
            return ScreenDrawingMark(kind: kind, start: CGPoint(x: startX, y: startY), end: CGPoint(x: endX, y: endY))
        }

        if let groups = captureGroups(of: "^write\\s+\(point)\\s+(.+)$", in: line),
           let startX = Double(groups[0]), let startY = Double(groups[1]) {
            let words = groups[2].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            guard !words.isEmpty else { return nil }
            let start = CGPoint(x: startX, y: startY)
            return ScreenDrawingMark(kind: .note(words), start: start, end: start)
        }

        return nil
    }

    private static func captureGroups(of pattern: String, in text: String) -> [String]? {
        guard let regularExpression = try? NSRegularExpression(pattern: pattern),
              let match = regularExpression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        return (1..<match.numberOfRanges).compactMap { groupIndex in
            Range(match.range(at: groupIndex), in: text).map { String(text[$0]) }
        }
    }
}
