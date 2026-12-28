//
//  PasteContent.swift
//  Nudge
//
//  Text the assistant wrote for the user to put somewhere, which a card offers
//  to paste. Outside a walkthrough it comes as a block at the end of a reply:
//
//      [PASTE:screen2]
//      title: Reply to Sam
//      into 300,700 1000,760
//      paste:
//      Thanks Sam, Thursday at three works for me.
//      [/PASTE]
//

import CoreGraphics
import Foundation

nonisolated struct PasteRequest: Equatable {
    let title: String
    let text: String
    /// Where the text goes, in screenshot pixels. Nil when it could not be seen.
    let box: CGRect?
    /// Which screen the box is on (1-based), or nil for the cursor's screen.
    let screenNumber: Int?

    init?(block: String) {
        let (headerText, pasteText) = Self.separatingPasteText(from: block, closingTag: "[/PASTE]")
        guard let pasteText else { return nil }
        let headerLines = headerText.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }

        title = WalkthroughReply.value(named: "title", in: headerLines) ?? "Ready to paste"
        text = pasteText
        box = headerLines.compactMap { WalkthroughReply.box(named: "into", fromLine: $0) }.first
        screenNumber = headerLines.first.flatMap {
            WalkthroughReply.screenNumber(fromOpeningLine: $0, blockName: "PASTE")
        }
    }

    /// Splits a block at its "paste:" line. What follows is kept as written.
    static func separatingPasteText(from block: String, closingTag: String) -> (headerText: String, pasteText: String?) {
        var lines = block.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let pasteLineIndex = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("paste:")
        }) else { return (block, nil) }

        let headerText = lines[..<pasteLineIndex].joined(separator: "\n")
        lines.removeFirst(pasteLineIndex)
        lines[0] = String(lines[0].trimmingCharacters(in: .whitespaces).dropFirst("paste:".count))
        if let lastLine = lines.last, let closingRange = lastLine.range(of: closingTag, options: .backwards) {
            lines[lines.count - 1] = String(lastLine[..<closingRange.lowerBound])
        }

        // Control characters could act as key presses, in a terminal above all.
        // The joiner inside some emoji counts as one, and is kept
        let unwantedCharacters = CharacterSet.controlCharacters.subtracting(CharacterSet(charactersIn: "\t\u{200D}"))
        lines = lines.map { line in
            String(String.UnicodeScalarView(line.unicodeScalars.filter { !unwantedCharacters.contains($0) }))
        }

        // A line break left at the end would press Return in some apps
        func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).isEmpty }
        while let firstLine = lines.first, isBlank(firstLine) { lines.removeFirst() }
        while let lastLine = lines.last, isBlank(lastLine) { lines.removeLast() }
        if lines.count == 1 {
            lines[0] = lines[0].trimmingCharacters(in: .whitespaces)
        }
        let pasteText = lines.joined(separator: "\n")
        return (headerText, pasteText.isEmpty ? nil : pasteText)
    }
}
