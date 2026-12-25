//
//  StickyNoteContent.swift
//  leanring-buddy
//
//  The sticky notes Claude asks for at the end of a reply, and where they go:
//
//      [NOTES]
//      note 300,120 420,150 your layers live here
//      note remember to export as PDF
//      [/NOTES]
//
//  A line saying "clear" removes the notes already up.
//

import CoreGraphics
import Foundation

nonisolated struct StickyNotesRequest: Equatable {
    struct Note: Equatable {
        let words: String
        /// The box the note is about, in screenshot pixels, or nil for a note
        /// that is not about anything on screen.
        let targetBox: CGRect?
    }

    /// Which screen the boxes are on (1-based), or nil for the cursor's screen.
    let screenNumber: Int?
    let removesExistingNotes: Bool
    let notes: [Note]

    private static let maximumNoteCount = 8
    private static let maximumNoteCharacterCount = 140

    /// Reads a notes block, or nil if it asks for nothing.
    init?(block: String) {
        var parsedScreenNumber: Int?
        var shouldRemoveExistingNotes = false
        var parsedNotes: [Note] = []

        let number = #"(\d+(?:\.\d+)?)"#
        let point = number + #"\s*,\s*"# + number
        // "note", up to two points, then the words
        let notePattern = "^note\\s+(?:\(point)\\s+(?:\(point)\\s+)?)?(.+)$"
        let noteExpression = try? NSRegularExpression(pattern: notePattern, options: .caseInsensitive)

        for rawLine in block.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)

            if line.hasPrefix("[NOTES:screen") {
                parsedScreenNumber = Int(line.filter(\.isNumber))
            } else if line.lowercased() == "clear" {
                shouldRemoveExistingNotes = true
            } else if let match = noteExpression?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                func group(_ index: Int) -> String? {
                    Range(match.range(at: index), in: line).map { String(line[$0]) }
                }
                guard let rawWords = group(5) else { continue }
                let words = rawWords.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                guard !words.isEmpty, parsedNotes.count < Self.maximumNoteCount else { continue }

                var targetBox: CGRect?
                if let firstX = group(1).flatMap(Double.init), let firstY = group(2).flatMap(Double.init) {
                    // A single point is a box with no size
                    let secondX = group(3).flatMap(Double.init) ?? firstX
                    let secondY = group(4).flatMap(Double.init) ?? firstY
                    targetBox = CGRect(
                        x: min(firstX, secondX),
                        y: min(firstY, secondY),
                        width: abs(secondX - firstX),
                        height: abs(secondY - firstY)
                    )
                }
                parsedNotes.append(Note(words: String(words.prefix(Self.maximumNoteCharacterCount)), targetBox: targetBox))
            }
        }

        guard shouldRemoveExistingNotes || !parsedNotes.isEmpty else { return nil }
        screenNumber = parsedScreenNumber
        removesExistingNotes = shouldRemoveExistingNotes
        notes = parsedNotes
    }
}

/// Finds room for notes beside what they are about, without covering it.
/// Frames are in AppKit screen coordinates, where y grows upwards.
nonisolated enum StickyNotePlacement {
    private static let gapFromTarget: CGFloat = 18
    private static let searchStep: CGFloat = 30

    static func frames(
        noteSizes: [CGSize],
        targetFrames: [CGRect?],
        within availableArea: CGRect,
        avoiding existingNoteFrames: [CGRect]
    ) -> [CGRect] {
        // No note may cover another note, or anything any note is about
        var occupiedFrames = existingNoteFrames + targetFrames.compactMap { $0 }
        var noteFrames: [CGRect] = []

        for (noteSize, targetFrame) in zip(noteSizes, targetFrames) {
            let noteFrame = frame(of: noteSize, near: targetFrame, within: availableArea, avoiding: occupiedFrames)
            noteFrames.append(noteFrame)
            occupiedFrames.append(noteFrame)
        }
        return noteFrames
    }

    private static func frame(
        of size: CGSize,
        near targetFrame: CGRect?,
        within availableArea: CGRect,
        avoiding occupiedFrames: [CGRect]
    ) -> CGRect {
        func overlapArea(_ candidate: CGRect) -> CGFloat {
            occupiedFrames.reduce(0) { total, occupied in
                let overlap = candidate.intersection(occupied)
                return total + (overlap.isNull ? 0 : overlap.width * overlap.height)
            }
        }

        func keptInside(_ origin: CGPoint) -> CGRect {
            CGRect(
                x: max(availableArea.minX, min(origin.x, availableArea.maxX - size.width)),
                y: max(availableArea.minY, min(origin.y, availableArea.maxY - size.height)),
                width: size.width,
                height: size.height
            )
        }

        // Right beside the target is best: right, left, below, then above
        if let targetFrame {
            let besideOrigins = [
                CGPoint(x: targetFrame.maxX + gapFromTarget, y: targetFrame.midY - size.height / 2),
                CGPoint(x: targetFrame.minX - gapFromTarget - size.width, y: targetFrame.midY - size.height / 2),
                CGPoint(x: targetFrame.midX - size.width / 2, y: targetFrame.minY - gapFromTarget - size.height),
                CGPoint(x: targetFrame.midX - size.width / 2, y: targetFrame.maxY + gapFromTarget)
            ]
            if let freeFrame = besideOrigins.map(keptInside).first(where: { overlapArea($0) == 0 }) {
                return freeFrame
            }
        }

        // Otherwise the free spot closest to the target, or to the top right
        // corner. Covering something a little beats not showing the note.
        let preferredCenter = targetFrame.map { CGPoint(x: $0.midX, y: $0.midY) }
            ?? CGPoint(x: availableArea.maxX, y: availableArea.maxY)
        var bestFrame = keptInside(CGPoint(x: availableArea.maxX, y: availableArea.maxY))
        var bestScore = CGFloat.greatestFiniteMagnitude

        for originY in stride(from: availableArea.minY, through: availableArea.maxY, by: searchStep) {
            for originX in stride(from: availableArea.minX, through: availableArea.maxX, by: searchStep) {
                let candidate = keptInside(CGPoint(x: originX, y: originY))
                let distance = hypot(candidate.midX - preferredCenter.x, candidate.midY - preferredCenter.y)
                let score = overlapArea(candidate) * 1000 + distance
                if score < bestScore {
                    bestScore = score
                    bestFrame = candidate
                }
            }
        }
        return bestFrame
    }
}
