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
    private var sentencePlayers: [AVAudioPlayer] = []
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
        speechStartTime != nil && (isMakingSpeech || CACurrentMediaTime() < speechEndTime)
    }

    /// The voice's position, or nil when it is not playing.
    var playbackTime: TimeInterval? {
        guard isPlaying, let speechStartTime else { return nil }
        return CACurrentMediaTime() - speechStartTime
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
        sentencePlayers.forEach { $0.stop() }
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
        sentencePlayers.append(player)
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
/// from the sound: the words share the time between the first and last sound, a
/// longer word taking longer, with room left for the pause after punctuation.
nonisolated enum SpokenWordEstimate {
    /// Quieter than this is silence.
    private static let silenceLevel: Float = 0.01

    static func words(
        in sentence: String,
        samples: [Float],
        samplesPerSecond: Double,
        startingAt sentenceStartTime: TimeInterval
    ) -> [SubtitleWord] {
        let texts = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !texts.isEmpty else { return [] }

        let firstSoundIndex = samples.firstIndex { abs($0) > silenceLevel } ?? 0
        let lastSoundIndex = samples.lastIndex { abs($0) > silenceLevel } ?? max(0, samples.count - 1)
        let soundStartTime = sentenceStartTime + Double(firstSoundIndex) / samplesPerSecond
        let soundSeconds = Double(max(0, lastSoundIndex - firstSoundIndex)) / samplesPerSecond

        let spokenWeights = texts.map { text in
            // A digit is said as a whole word or more
            text.reduce(1.0) { $0 + ($1.isNumber ? 4 : ($1.isLetter ? 1 : 0)) }
        }
        let pauseWeights = texts.enumerated().map { index, text in
            guard index < texts.count - 1, let lastCharacter = text.last else { return 0.0 }
            return ",;:.!?—".contains(lastCharacter) ? 4.0 : 0
        }
        let totalWeight = spokenWeights.reduce(0, +) + pauseWeights.reduce(0, +)

        var weightSoFar = 0.0
        return texts.indices.map { index in
            let word = SubtitleWord(text: texts[index], startTime: soundStartTime + soundSeconds * weightSoFar / totalWeight)
            weightSoFar += spokenWeights[index] + pauseWeights[index]
            return word
        }
    }
}
