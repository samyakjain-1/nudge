//
//  CohereNanoTranscriptionProvider.swift
//  leanring-buddy
//
//  Push-to-talk transcription that runs on this Mac. Audio is buffered while the
//  shortcut is held and transcribed by Cohere Transcribe 2 Nano on release.
//

import AVFoundation
import Foundation

final class CohereNanoTranscriptionProvider: BuddyTranscriptionProvider {
    let displayName = "Cohere Nano (on this Mac)"
    let requiresSpeechRecognitionPermission = false
    let isConfigured = true
    let unavailableExplanation: String? = nil

    init() {
        // Load at launch so the first push-to-talk doesn't wait for the model
        Task {
            try? await CohereNanoSpeechModel.shared.loadIfNeeded()
        }
    }

    func startStreamingSession(
        keyterms: [String],
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) async throws -> any BuddyStreamingTranscriptionSession {
        // Keyterms are ignored: this model has no way to take a custom vocabulary
        return CohereNanoTranscriptionSession(
            onTranscriptUpdate: onTranscriptUpdate,
            onFinalTranscriptReady: onFinalTranscriptReady,
            onError: onError
        )
    }
}

private final class CohereNanoTranscriptionSession: BuddyStreamingTranscriptionSession {
    // Transcribing takes well under a second, but an utterance spoken right
    // after launch may have to wait for the model to finish loading
    let finalTranscriptFallbackDelaySeconds: TimeInterval = 20.0

    private static let targetSampleRate = 16_000
    /// Recordings shorter than this are an accidental tap of the shortcut.
    private static let shortestTranscribableSampleCount = targetSampleRate / 4
    /// The model tends to invent sentences for clips under a second, so short
    /// ones are padded with silence up to this length.
    private static let shortestModelInputSampleCount = targetSampleRate

    private let onTranscriptUpdate: (String) -> Void
    private let onFinalTranscriptReady: (String) -> Void
    private let onError: (Error) -> Void

    private let stateQueue = DispatchQueue(label: "com.nudge.coherenano.transcription")
    private let audioPCM16Converter = BuddyPCM16AudioConverter(
        targetSampleRate: Double(targetSampleRate)
    )

    private var bufferedPCM16AudioData = Data()
    private var hasRequestedFinalTranscript = false
    private var isCancelled = false

    init(
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.onTranscriptUpdate = onTranscriptUpdate
        self.onFinalTranscriptReady = onFinalTranscriptReady
        self.onError = onError
    }

    func appendAudioBuffer(_ audioBuffer: AVAudioPCMBuffer) {
        guard let audioPCM16Data = audioPCM16Converter.convertToPCM16Data(from: audioBuffer),
              !audioPCM16Data.isEmpty else {
            return
        }

        stateQueue.async {
            guard !self.hasRequestedFinalTranscript, !self.isCancelled else { return }
            self.bufferedPCM16AudioData.append(audioPCM16Data)
        }
    }

    func requestFinalTranscript() {
        stateQueue.async {
            guard !self.hasRequestedFinalTranscript, !self.isCancelled else { return }
            self.hasRequestedFinalTranscript = true

            let recordedPCM16AudioData = self.bufferedPCM16AudioData
            Task {
                await self.transcribe(recordedPCM16AudioData)
            }
        }
    }

    func cancel() {
        stateQueue.async {
            self.isCancelled = true
            self.bufferedPCM16AudioData.removeAll(keepingCapacity: false)
        }
    }

    private func transcribe(_ recordedPCM16AudioData: Data) async {
        var audioSamples = recordedPCM16AudioData.withUnsafeBytes { rawBuffer in
            rawBuffer.bindMemory(to: Int16.self).map { Float($0) / Float(Int16.max) }
        }

        guard audioSamples.count >= Self.shortestTranscribableSampleCount else {
            onFinalTranscriptReady("")
            return
        }

        if audioSamples.count < Self.shortestModelInputSampleCount {
            let missingSampleCount = Self.shortestModelInputSampleCount - audioSamples.count
            audioSamples.append(contentsOf: repeatElement(0, count: missingSampleCount))
        }

        do {
            let transcriptText = try await CohereNanoSpeechModel.shared.transcribe(audioSamples: audioSamples)
            guard !stateQueue.sync(execute: { isCancelled }) else { return }

            if !transcriptText.isEmpty {
                onTranscriptUpdate(transcriptText)
            }

            onFinalTranscriptReady(transcriptText)
        } catch {
            guard !stateQueue.sync(execute: { isCancelled }) else { return }
            onError(error)
        }
    }
}
