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
    /// Both on the `CACurrentMediaTime` clock. Nil before anything is spoken.
    private var speechStartTime: CFTimeInterval?
    private var speechEndTime: CFTimeInterval = 0
    /// True while later sentences are still being made.
    private(set) var isMakingSpeech = false
    /// Goes up when speech is stopped, so that sound still being made for an
    /// earlier reply is thrown away.
    private var speechNumber = 0
    private let subtitleOverlayManager = SubtitleOverlayManager()

    private let secondsBetweenSentences = 0.12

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
        let sentences = Self.sentences(in: text)
        guard let firstSentence = sentences.first else { return }

        let firstSamples = try await PhononVoiceModel.shared.synthesize(firstSentence, voiceName: voice.phononVoiceName)
        try Task.checkCancellation()
        guard thisSpeechNumber == speechNumber else { throw CancellationError() }
        try play(firstSamples, saying: firstSentence)

        if let subtitleStyle {
            subtitleOverlayManager.show(
                words: { [weak self] in self?.spokenWords ?? [] },
                style: subtitleStyle,
                accentColor: accentColor,
                playbackTime: { [weak self] in self?.playbackTime }
            )
        }

        isMakingSpeech = true
        generationTask = Task {
            do {
                for sentence in sentences.dropFirst() {
                    let samples = try await PhononVoiceModel.shared.synthesize(sentence, voiceName: voice.phononVoiceName)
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

    func hideSubtitles() {
        subtitleOverlayManager.hide()
    }

    /// Stops any in-progress playback immediately.
    func stopPlayback() {
        speechNumber += 1
        generationTask?.cancel()
        generationTask = nil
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

    private static func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map { text[$0].trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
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
