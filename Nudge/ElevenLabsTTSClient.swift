//
//  ElevenLabsTTSClient.swift
//  Nudge
//
//  Streams text-to-speech audio from ElevenLabs and plays it back
//  through the system audio output. Uses the streaming endpoint so
//  playback begins before the full audio has been generated.
//

import AVFoundation
import Foundation
import SwiftUI

@MainActor
final class ElevenLabsTTSClient {
    private let session: URLSession

    /// The audio player for the current TTS playback. Kept alive so the
    /// audio finishes playing even if the caller doesn't hold a reference.
    private var audioPlayer: AVAudioPlayer?
    private let subtitleOverlayManager = SubtitleOverlayManager()
    /// The words of the speech playing and when each is said.
    private(set) var spokenWords: [SubtitleWord] = []

    /// The voice's position, or nil when it is not playing.
    var playbackTime: TimeInterval? {
        guard let audioPlayer, audioPlayer.isPlaying else { return nil }
        return audioPlayer.currentTime
    }

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: configuration)
    }

    /// Sends `text` to ElevenLabs TTS and plays the resulting audio.
    /// Throws on network or decoding errors. Cancellation-safe.
    /// - Parameter subtitleStyle: nil when subtitles are off.
    func speakText(_ text: String, voiceID: String, subtitleStyle: SubtitleStyle?, accentColor: Color) async throws {
        spokenWords = []
        guard let elevenLabsAPIKey = KeychainAPIKeyStore.read(.elevenLabs),
              // Subtitles and marks need to know when each character is said, which
              // only the with-timestamps endpoint returns, alongside the audio as JSON
              let textToSpeechURL = URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(voiceID)/with-timestamps") else {
            throw NSError(domain: "ElevenLabsTTS", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "No ElevenLabs API key configured"])
        }

        var request = URLRequest(url: textToSpeechURL)
        request.httpMethod = "POST"
        request.setValue(elevenLabsAPIKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let body: [String: Any] = [
            "text": text,
            "model_id": "eleven_flash_v2_5",
            "voice_settings": [
                "stability": 0.5,
                "similarity_boost": 0.75
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw NSError(domain: "ElevenLabsTTS", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Invalid response"])
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let errorBody = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw NSError(domain: "ElevenLabsTTS", code: httpResponse.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "TTS API error (\(httpResponse.statusCode)): \(errorBody)"])
        }

        try Task.checkCancellation()

        let timedSpeech = try JSONDecoder().decode(TimedSpeech.self, from: data)
        guard let audioData = Data(base64Encoded: timedSpeech.audio_base64) else {
            throw NSError(domain: "ElevenLabsTTS", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Invalid audio"])
        }
        if let alignment = timedSpeech.alignment {
            spokenWords = SubtitleTiming.words(
                characters: alignment.characters,
                startTimes: alignment.character_start_times_seconds
            )
        }

        let player = try AVAudioPlayer(data: audioData)
        self.audioPlayer = player
        player.play()
        print("🔊 ElevenLabs TTS: playing \(audioData.count / 1024)KB audio")

        if let subtitleStyle, !spokenWords.isEmpty {
            subtitleOverlayManager.show(words: spokenWords, style: subtitleStyle, accentColor: accentColor) { [weak player] in
                guard let player, player.isPlaying else { return nil }
                return player.currentTime
            }
        }
    }

    private struct TimedSpeech: Decodable {
        struct Alignment: Decodable {
            let characters: [String]
            let character_start_times_seconds: [Double]
        }
        let audio_base64: String
        let alignment: Alignment?
    }

    func hideSubtitles() {
        subtitleOverlayManager.hide()
    }

    /// Whether TTS audio is currently playing back.
    var isPlaying: Bool {
        audioPlayer?.isPlaying ?? false
    }

    /// Stops any in-progress playback immediately.
    func stopPlayback() {
        audioPlayer?.stop()
        audioPlayer = nil
        spokenWords = []
        hideSubtitles()
    }
}
