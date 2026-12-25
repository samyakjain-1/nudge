//
//  PictureContent.swift
//  Nudge
//
//  What the assistant asks for when it wants pictures on screen:
//
//      [PICTURE]
//      keep: 0,0 900,800
//      find: red panda
//      [/PICTURE]
//
//  Each "find" line becomes one card with a picture from Wikipedia.
//

import Foundation

/// One "[PICTURE]" block.
nonisolated struct PictureRequest: Equatable {
    /// What to look up, one card for each.
    var searchWords: [String]
    /// The titles of cards to take down, or "all".
    var titlesToClose: [String]
    var keptAreas: [ChalkboardContent.KeptArea]

    private static let maximumPictureCount = 4
    /// Article names are short. Anything longer is not one.
    private static let maximumSearchLength = 80

    init?(block: String) {
        var searchWords: [String] = []
        var titlesToClose: [String] = []
        var keptAreas: [ChalkboardContent.KeptArea] = []

        for rawLine in block.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let words = ChalkboardContent.value(of: "find", in: line) {
                let isRepeat = searchWords.contains { $0.lowercased() == words.lowercased() }
                if !words.isEmpty, words.count <= Self.maximumSearchLength, !isRepeat,
                   searchWords.count < Self.maximumPictureCount {
                    searchWords.append(words)
                }
            } else if let title = ChalkboardContent.value(of: "close", in: line), !title.isEmpty {
                titlesToClose.append(title)
            } else if let area = ChalkboardContent.value(of: "keep", in: line),
                      let keptArea = ChalkboardContent.keptArea(from: area) {
                keptAreas.append(keptArea)
            }
        }

        guard !searchWords.isEmpty || !titlesToClose.isEmpty else { return nil }
        self.searchWords = searchWords
        self.titlesToClose = titlesToClose
        self.keptAreas = keptAreas
    }
}
