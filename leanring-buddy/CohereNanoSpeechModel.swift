//
//  CohereNanoSpeechModel.swift
//  leanring-buddy
//
//  Owns the on-device Cohere Transcribe 2 Nano speech model. The model files
//  are downloaded from Hugging Face the first time the app runs, then loaded
//  from disk and run entirely on this Mac through FluidAudio's Core ML port.
//  Recorded audio never leaves the machine.
//

import Combine
import FluidAudio
import Foundation

enum SpeechModelStatus: Equatable {
    case notLoaded
    case downloading(percentComplete: Int)
    /// Core ML is loading the model. The first load after installing takes
    /// around half a minute while macOS optimizes it for this chip.
    case preparing
    case ready
    case failed(message: String)
}

@MainActor
final class CohereNanoSpeechModel: ObservableObject {
    static let shared = CohereNanoSpeechModel()

    @Published private(set) var status: SpeechModelStatus = .notLoaded

    private var modelLoadingTask: Task<CoherePipeline.LoadedModels, Error>?
    private let transcriptionPipeline = CoherePipeline()

    private static let modelsRootDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Nudge/Models", isDirectory: true)

    private static let modelDirectory = modelsRootDirectory
        .appendingPathComponent(Repo.cohereTranscribe2NanoCoreml.folderName, isDirectory: true)

    /// Downloads (first run only) and loads the model. Safe to call repeatedly:
    /// every caller waits on the same load, and a failed load can be retried.
    @discardableResult
    func loadIfNeeded() async throws -> CoherePipeline.LoadedModels {
        if let modelLoadingTask {
            return try await modelLoadingTask.value
        }

        let newModelLoadingTask = Task { try await self.loadFromDiskDownloadingIfMissing() }
        modelLoadingTask = newModelLoadingTask

        do {
            let loadedModels = try await newModelLoadingTask.value
            status = .ready
            return loadedModels
        } catch {
            modelLoadingTask = nil
            status = .failed(message: error.localizedDescription)
            print("❌ Speech model failed to load: \(error)")
            throw error
        }
    }

    /// Transcribes 16 kHz mono audio spoken in English.
    func transcribe(audioSamples: [Float]) async throws -> String {
        let loadedModels = try await loadIfNeeded()

        // Cohere's models guess the language poorly on short clips, so English
        // is stated outright. "clean" drops filler words and stutters.
        let transcriptionResult = try await transcriptionPipeline.transcribeLong(
            audio: audioSamples,
            models: loadedModels,
            language: .english,
            transcriptMode: .clean
        )

        return transcriptionResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func loadFromDiskDownloadingIfMissing() async throws -> CoherePipeline.LoadedModels {
        status = .preparing

        // Try the files on disk first so launching never depends on the network
        if let loadedModels = try? await loadModelsFromDisk() {
            return loadedModels
        }

        status = .downloading(percentComplete: 0)
        try await ModelHub.download(
            .cohereTranscribe2NanoCoreml,
            to: Self.modelsRootDirectory,
            progressHandler: { downloadProgress in
                // FluidAudio reports the download as the first half of its progress range
                let percentComplete = min(100, Int(downloadProgress.fractionCompleted * 200))
                Task { @MainActor in
                    CohereNanoSpeechModel.shared.updateDownloadProgress(percentComplete: percentComplete)
                }
            }
        )

        status = .preparing
        return try await loadModelsFromDisk()
    }

    private func loadModelsFromDisk() async throws -> CoherePipeline.LoadedModels {
        try await CoherePipeline.loadModels(
            encoderDir: Self.modelDirectory,
            decoderDir: Self.modelDirectory,
            vocabDir: Self.modelDirectory,
            model: .transcribe2Nano,
            wordTimestamps: false
        )
    }

    private func updateDownloadProgress(percentComplete: Int) {
        // A late progress callback must not overwrite a newer status
        guard case .downloading = status else { return }
        status = .downloading(percentComplete: percentComplete)
    }
}
