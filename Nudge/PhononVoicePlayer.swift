//
//  PhononVoicePlayer.swift
//  Nudge
//
//  Speaks a reply one sentence at a time, so the voice starts almost at once
//  while the rest is still being made.
//

import AVFoundation
import FluidAudio
import Foundation
import NaturalLanguage
import SwiftUI

@MainActor
final class PhononVoicePlayer {
    /// One player per sentence, each set to start where the one before ends.
    /// Kept alive so their audio finishes playing.
    private var sentencePlayers: [(player: AVAudioPlayer, secondsIntoSpeech: TimeInterval)] = []
    private var generationTask: Task<Void, Never>?
    private var sentencesWaitingToBeMade: [String] = []
    /// How the speech under way sounds and is subtitled, for adding to it.
    private var speakingVoice: NudgeVoiceOption?
    private var speakingSubtitles: (style: SubtitleStyle, accentColor: Color)?
    /// Both on the `CACurrentMediaTime` clock. Nil before anything is spoken.
    private var speechStartTime: CFTimeInterval?
    private var speechEndTime: CFTimeInterval = 0
    /// True while later sentences are still being made.
    private(set) var isMakingSpeech = false
    /// Goes up when speech is stopped, so that sound still being made for an
    /// earlier reply is thrown away.
    private var speechNumber = 0
    private let subtitleOverlayManager = SubtitleOverlayManager()

    /// Added to the little quiet left at each end of a sentence's audio.
    private let secondsBetweenSentences = 0.2

    /// The words made so far and when each is said.
    private(set) var spokenWords: [SubtitleWord] = []

    /// Whether speech is currently playing back.
    var isPlaying: Bool {
        speechStartTime != nil
            && (isMakingSpeech || CACurrentMediaTime() < speechEndTime || sentencePlayers.last?.player.isPlaying == true)
    }

    /// The voice's position, or nil when it is not playing.
    var playbackTime: TimeInterval? {
        guard isPlaying, let speechStartTime else { return nil }
        // Asked of the player itself: sound starts a little after it is asked
        // for, so going by the clock would run ahead of the voice
        if let sounding = sentencePlayers.last(where: { $0.player.isPlaying && $0.player.currentTime > 0 }) {
            return sounding.secondsIntoSpeech + sounding.player.currentTime
        }
        // Between two sentences, or before the first is heard
        let secondsByTheClock = CACurrentMediaTime() - speechStartTime
        return sentencePlayers
            .map { $0.secondsIntoSpeech + $0.player.duration }
            .last { $0 <= secondsByTheClock } ?? 0
    }

    /// Speaks `text`, returning once the first sentence is playing.
    /// - Parameter subtitleStyle: nil when subtitles are off.
    func speakText(_ text: String, voice: NudgeVoiceOption, subtitleStyle: SubtitleStyle?, accentColor: Color) async throws {
        stopPlayback()
        let thisSpeechNumber = speechNumber
        let sentences = SpeechPieces.sentences(in: text)
        guard let firstSentence = sentences.first else { return }

        let firstSamples = try await Self.sound(of: firstSentence, voice: voice)
        try Task.checkCancellation()
        guard thisSpeechNumber == speechNumber else { throw CancellationError() }
        try play(firstSamples, saying: firstSentence)
        speakingVoice = voice
        speakingSubtitles = subtitleStyle.map { (style: $0, accentColor: accentColor) }
        showSubtitles()

        sentencesWaitingToBeMade = Array(sentences.dropFirst())
        makeWaitingSentences(voice: voice)
    }

    /// Adds `text` to the reply being spoken, or just spoken.
    /// - Returns: false if there is none, as when it was stopped.
    func continueSpeaking(with text: String) -> Bool {
        guard speechStartTime != nil, let speakingVoice else { return false }
        let sentences = SpeechPieces.sentences(in: text)
        guard !sentences.isEmpty else { return false }

        let hadFinished = !isPlaying
        sentencesWaitingToBeMade += sentences
        if !isMakingSpeech {
            makeWaitingSentences(voice: speakingVoice)
        }
        // They hide themselves when the voice stops
        if hadFinished {
            showSubtitles()
        }
        return true
    }

    private func makeWaitingSentences(voice: NudgeVoiceOption) {
        let thisSpeechNumber = speechNumber
        isMakingSpeech = true
        generationTask = Task {
            do {
                while !sentencesWaitingToBeMade.isEmpty {
                    let sentence = sentencesWaitingToBeMade.removeFirst()
                    let samples = try await Self.sound(of: sentence, voice: voice)
                    guard thisSpeechNumber == speechNumber else { return }
                    try play(samples, saying: sentence)
                }
            } catch {
                NudgeLog.record("ERROR speech: \(String(error.localizedDescription.prefix(300)))")
            }
            if thisSpeechNumber == speechNumber {
                isMakingSpeech = false
            }
        }
    }

    private func showSubtitles() {
        guard let speakingSubtitles else { return }
        subtitleOverlayManager.show(
            words: { [weak self] in self?.spokenWords ?? [] },
            style: speakingSubtitles.style,
            accentColor: speakingSubtitles.accentColor,
            playbackTime: { [weak self] in self?.playbackTime }
        )
    }

    func hideSubtitles() {
        subtitleOverlayManager.hide()
    }

    /// Stops any in-progress playback immediately.
    func stopPlayback() {
        if let playbackTime {
            // Times only, never what was being said
            NudgeLog.record("speech cut short at \(String(format: "%.1f", playbackTime))s of \(String(format: "%.1f", speechEndTime - (speechStartTime ?? speechEndTime)))s made")
        }
        speechNumber += 1
        generationTask?.cancel()
        generationTask = nil
        sentencesWaitingToBeMade = []
        sentencePlayers.forEach { $0.player.stop() }
        sentencePlayers = []
        speechStartTime = nil
        isMakingSpeech = false
        spokenWords = []
        hideSubtitles()
    }

    private func play(_ samples: [Float], saying sentence: String) throws {
        let audioData = try AudioWAV.data(from: samples, sampleRate: PhononVoiceModel.samplesPerSecond)
        let player = try AVAudioPlayer(data: audioData)
        player.prepareToPlay()

        let currentTime = CACurrentMediaTime()
        let isFirstSentence = speechStartTime == nil
        // Later than planned only if a sentence took longer to make than to say
        let startTime = isFirstSentence
            ? currentTime
            : max(currentTime, speechEndTime + secondsBetweenSentences)
        let secondsLate = isFirstSentence ? 0 : startTime - (speechEndTime + secondsBetweenSentences)
        if secondsLate > 0.1 {
            NudgeLog.record("speech: a sentence was \(String(format: "%.1f", secondsLate))s late being made")
        }
        if startTime <= currentTime {
            player.play()
        } else {
            player.play(atTime: player.deviceCurrentTime + (startTime - currentTime))
        }

        let speechStartTime = speechStartTime ?? startTime
        self.speechStartTime = speechStartTime
        speechEndTime = startTime + player.duration
        sentencePlayers.append((player: player, secondsIntoSpeech: startTime - speechStartTime))
        spokenWords += SpokenWordEstimate.words(
            in: sentence,
            samples: samples,
            samplesPerSecond: PhononVoiceModel.samplesPerSecond,
            startingAt: startTime - speechStartTime
        )
    }

    private static func sound(of sentence: String, voice: NudgeVoiceOption) async throws -> [Float] {
        let samples = try await PhononVoiceModel.shared.synthesize(sentence, voiceName: voice.phononVoiceName)
        return SpeechPieces.trimmingSilence(from: samples, samplesPerSecond: PhononVoiceModel.samplesPerSecond)
    }
}

/// Cutting a reply into the pieces the voice makes one at a time.
nonisolated enum SpeechPieces {
    /// A period after one of these does not end a sentence.
    private static let titlesBeforeNames: Set<String> = ["dr", "mr", "mrs", "ms", "prof", "st", "mt", "vs"]

    /// Replies are written in lowercase, which the system's sentence splitter
    /// reads as one long sentence. It is shown a capitalized copy instead, and
    /// the pieces are cut from the text as written.
    static func sentences(in text: String) -> [String] {
        let written = Array(text)
        var capitalized = written
        var isAfterSentenceEnd = false
        var hasSpaceSinceSentenceEnd = false
        for (index, character) in written.enumerated() {
            if character == ".", titlesBeforeNames.contains(String(written[..<index].reversed().prefix(while: \.isLetter).reversed()).lowercased()) {
                continue
            } else if ".!?".contains(character) {
                isAfterSentenceEnd = true
                hasSpaceSinceSentenceEnd = false
            } else if character.isWhitespace {
                hasSpaceSinceSentenceEnd = isAfterSentenceEnd
            } else {
                if hasSpaceSinceSentenceEnd, character.isLowercase, let capital = character.uppercased().first {
                    capitalized[index] = capital
                }
                isAfterSentenceEnd = false
                hasSpaceSinceSentenceEnd = false
            }
        }

        let capitalizedText = String(capitalized)
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = capitalizedText
        return tokenizer.tokens(for: capitalizedText.startIndex..<capitalizedText.endIndex)
            .map { range in
                // Both copies have the same characters in the same places
                let start = capitalizedText.distance(from: capitalizedText.startIndex, to: range.lowerBound)
                let end = capitalizedText.distance(from: capitalizedText.startIndex, to: range.upperBound)
                return String(written[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
    }

    /// The voice leaves about half a second of quiet after a sentence, which
    /// between sentences sounds like it has stopped. Only near silence is cut,
    /// so that a soft last sound is not.
    static func trimmingSilence(from samples: [Float], samplesPerSecond: Double) -> [Float] {
        let windowSize = max(1, Int(samplesPerSecond * 0.01))
        let loudnesses: [Float] = stride(from: 0, to: samples.count - windowSize + 1, by: windowSize).map { windowStart in
            let window = samples[windowStart..<windowStart + windowSize]
            return (window.reduce(0) { $0 + $1 * $1 } / Float(windowSize)).squareRoot()
        }
        let quietestSound = (loudnesses.max() ?? 0) * 0.02
        guard quietestSound > 0,
              let firstWindow = loudnesses.firstIndex(where: { $0 >= quietestSound }),
              let lastWindow = loudnesses.lastIndex(where: { $0 >= quietestSound }) else { return samples }

        let start = max(0, firstWindow * windowSize - Int(samplesPerSecond * 0.03))
        let end = min(samples.count, (lastWindow + 1) * windowSize + Int(samplesPerSecond * 0.15))
        var trimmed = Array(samples[start..<end])
        // Fades the last hundredth of a second, so the cut does not click
        let fadeLength = min(windowSize, trimmed.count)
        for offset in 0..<fadeLength {
            trimmed[trimmed.count - 1 - offset] *= Float(offset) / Float(fadeLength)
        }
        return trimmed
    }
}

/// The voice model does not say when it reaches each word, so this works it out
/// from the sound. Words are shared over the time there is sound, a longer word
/// taking longer, and the word after punctuation starts when the voice comes
/// back from the pause it made there.
nonisolated enum SpokenWordEstimate {
    /// A part of the audio with sound in it, between two pauses.
    private struct Stretch {
        var startTime: TimeInterval
        var endTime: TimeInterval
        var duration: TimeInterval { endTime - startTime }
    }

    private static let windowSeconds = 0.01
    /// Quieter than this share of the loudest moment is a pause.
    private static let quietFraction: Float = 0.08
    private static let shortestPauseSeconds = 0.1
    /// How far from where a pause is expected to look for it.
    private static let pauseSearchSeconds = 0.5

    static func words(
        in sentence: String,
        samples: [Float],
        samplesPerSecond: Double,
        startingAt sentenceStartTime: TimeInterval
    ) -> [SubtitleWord] {
        let texts = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
        let stretches = stretchesOfSound(in: samples, samplesPerSecond: samplesPerSecond)
        guard !texts.isEmpty, !stretches.isEmpty else {
            return texts.map { SubtitleWord(text: $0, startTime: sentenceStartTime) }
        }
        let weights = texts.map { text in
            // A digit is said as a whole word or more
            text.reduce(1.0) { $0 + ($1.isNumber ? 4 : ($1.isLetter ? 1 : 0)) }
        }

        // Positions below count only the time there is sound, pauses left out
        let soundingSeconds = stretches.reduce(0) { $0 + $1.duration }
        var soundingSecondsBeforePause = 0.0
        let pauses = zip(stretches, stretches.dropFirst()).map { before, after in
            soundingSecondsBeforePause += before.duration
            return (position: soundingSecondsBeforePause, length: after.startTime - before.endTime)
        }

        // Words whose start is known: the first, and each one after punctuation
        // that a pause can be found for
        var knownStarts: [(wordIndex: Int, position: Double)] = [(0, 0)]
        var nextPauseIndex = 0
        for wordIndex in texts.indices.dropFirst() {
            guard let punctuation = texts[wordIndex - 1].last, ",;:.!?—".contains(punctuation),
                  let lastKnown = knownStarts.last else { continue }
            let shareOfWhatIsLeft = weights[lastKnown.wordIndex..<wordIndex].reduce(0, +) / weights[lastKnown.wordIndex...].reduce(0, +)
            let expectedPosition = lastKnown.position + shareOfWhatIsLeft * (soundingSeconds - lastKnown.position)

            // A long pause nearby is more likely the one than a short one closer
            func likelihood(_ pauseIndex: Int) -> Double {
                pauses[pauseIndex].length - abs(pauses[pauseIndex].position - expectedPosition)
            }
            let likeliestPauseIndex = (nextPauseIndex..<pauses.count)
                .filter { abs(pauses[$0].position - expectedPosition) <= pauseSearchSeconds }
                .max { likelihood($0) < likelihood($1) }
            if let likeliestPauseIndex {
                knownStarts.append((wordIndex, pauses[likeliestPauseIndex].position))
                nextPauseIndex = likeliestPauseIndex + 1
            }
        }
        knownStarts.append((texts.count, soundingSeconds))

        var positions: [Double] = []
        for (knownStart, nextKnownStart) in zip(knownStarts, knownStarts.dropFirst()) {
            let wordIndices = knownStart.wordIndex..<nextKnownStart.wordIndex
            let totalWeight = weights[wordIndices].reduce(0, +)
            var weightSoFar = 0.0
            for wordIndex in wordIndices {
                positions.append(knownStart.position + (nextKnownStart.position - knownStart.position) * weightSoFar / totalWeight)
                weightSoFar += weights[wordIndex]
            }
        }
        return zip(texts, positions).map { text, position in
            SubtitleWord(text: text, startTime: sentenceStartTime + time(ofPosition: position, in: stretches))
        }
    }

    private static func stretchesOfSound(in samples: [Float], samplesPerSecond: Double) -> [Stretch] {
        let windowSize = max(1, Int(samplesPerSecond * windowSeconds))
        let loudnesses: [Float] = stride(from: 0, to: samples.count - windowSize + 1, by: windowSize).map { windowStart in
            let window = samples[windowStart..<windowStart + windowSize]
            return (window.reduce(0) { $0 + $1 * $1 } / Float(windowSize)).squareRoot()
        }
        let quietestSound = (loudnesses.max() ?? 0) * quietFraction

        var stretches: [Stretch] = []
        for (windowIndex, loudness) in loudnesses.enumerated() where loudness >= quietestSound {
            let startTime = Double(windowIndex) * windowSeconds
            // A shorter gap is part of speaking, such as before a "t"
            if let previous = stretches.last, startTime - previous.endTime < shortestPauseSeconds {
                stretches[stretches.count - 1].endTime = startTime + windowSeconds
            } else {
                stretches.append(Stretch(startTime: startTime, endTime: startTime + windowSeconds))
            }
        }
        return stretches
    }

    /// The moment in the audio that is `position` seconds into its sound.
    private static func time(ofPosition position: Double, in stretches: [Stretch]) -> TimeInterval {
        var soundingSecondsBefore = 0.0
        for stretch in stretches {
            if position < soundingSecondsBefore + stretch.duration - 0.000_001 {
                return stretch.startTime + (position - soundingSecondsBefore)
            }
            soundingSecondsBefore += stretch.duration
        }
        return stretches.last?.endTime ?? 0
    }
}
