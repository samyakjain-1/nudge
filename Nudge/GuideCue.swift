//
//  GuideCue.swift
//  Nudge
//
//  What the arrow marks on Nudge's own windows while the voice explains them,
//  and when. The assistant lists them at the end of a reply:
//
//      [MARKS]
//      circle Agent loop | runs the agent loop
//      highlight front wing | the wings push the car down
//      [/MARKS]
//
//  Before the bar is what to mark: writing on a board, a part of a 3D model or
//  a picture card. After it are the spoken words at which to mark it.
//

import Foundation

/// One line of a "[MARKS]" block.
nonisolated struct GuideCue: Equatable {
    enum Kind: String {
        case circle, underline, highlight, point
    }

    var kind: Kind
    var target: String
    var spokenPhrase: String?

    private static let maximumCueCount = 12

    static func cues(inBlock block: String) -> [GuideCue] {
        let cues: [GuideCue] = block.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let firstSpace = line.firstIndex(of: " "),
                  let kind = Kind(rawValue: line[..<firstSpace].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":")))
            else { return nil }

            var target = String(line[line.index(after: firstSpace)...])
            var spokenPhrase: String?
            if let bar = target.lastIndex(of: "|") {
                spokenPhrase = String(target[target.index(after: bar)...])
                target = String(target[..<bar])
            }
            let quotesAndSpaces = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"“”"))
            target = target.trimmingCharacters(in: quotesAndSpaces)
            spokenPhrase = spokenPhrase?.trimmingCharacters(in: quotesAndSpaces)
            guard !target.isEmpty else { return nil }
            return GuideCue(kind: kind, target: target, spokenPhrase: spokenPhrase)
        }
        return Array(cues.prefix(maximumCueCount))
    }
}

nonisolated enum GuideText {
    /// Lowercase words without accents or punctuation, so that "Can't," and
    /// "cant" are the same.
    static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    static func isSameName(_ first: String, _ second: String) -> Bool {
        words(in: first) == words(in: second)
    }

    /// True when every word of the shorter name is in the longer one, allowing
    /// for a plural: "the front wheels" and "front wheel".
    static func isLooselySameName(_ first: String, _ second: String) -> Bool {
        let fillerWords: Set<String> = ["the", "a", "an", "of"]
        func meaningfulWords(_ text: String) -> [String] {
            words(in: text)
                .filter { !fillerWords.contains($0) }
                .map { $0.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 }
        }
        let firstWords = meaningfulWords(first)
        let secondWords = meaningfulWords(second)
        guard !firstWords.isEmpty, !secondWords.isEmpty else { return false }
        let (shorter, longer) = firstWords.count <= secondWords.count ? (firstWords, secondWords) : (secondWords, firstWords)
        return shorter.allSatisfy(longer.contains)
    }

    /// When the voice reaches each cue's words, or nil where they are not said.
    /// Cues are looked for in order, so a word said twice is taken the right time.
    static func spokenTimes(for cues: [GuideCue], in spokenWords: [SubtitleWord]) -> [TimeInterval?] {
        // A spoken word can hold two, such as "step-by-step"
        let timedWords = spokenWords.flatMap { spokenWord in
            words(in: spokenWord.text).map { (word: $0, startTime: spokenWord.startTime) }
        }

        func firstIndex(of phrase: [String], from startIndex: Int) -> Int? {
            guard !phrase.isEmpty, timedWords.count >= phrase.count else { return nil }
            return (startIndex..<max(startIndex, timedWords.count - phrase.count + 1)).first { index in
                phrase.indices.allSatisfy { timedWords[index + $0].word == phrase[$0] }
            }
        }

        var searchStart = 0
        return cues.map { cue in
            let phrase = words(in: cue.spokenPhrase ?? cue.target)
            // The copied words are not always quite what was said
            for length in [phrase.count, 3, 2] where length <= phrase.count && length > 0 {
                let shortened = Array(phrase.prefix(length))
                if let index = firstIndex(of: shortened, from: searchStart) ?? firstIndex(of: shortened, from: 0) {
                    searchStart = index + 1
                    return timedWords[index].startTime
                }
            }
            return nil
        }
    }
}
