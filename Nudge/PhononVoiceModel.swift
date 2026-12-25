//
//  PhononVoiceModel.swift
//  Nudge
//
//  Owns Gradium's Phonon text-to-speech model, which speaks Nudge's replies
//  entirely on this Mac through FluidAudio. The model files (about 180 MB) are
//  downloaded from Hugging Face the first time the app runs.
//

import Combine
import FluidAudio
import Foundation

struct PhononVoiceUnavailableError: LocalizedError {
    var errorDescription: String? { "Nudge's voice needs macOS 15 or later." }
}

@MainActor
final class PhononVoiceModel: ObservableObject {
    static let shared = PhononVoiceModel()

    /// How many samples of speech make one second.
    nonisolated static let samplesPerSecond = 24_000.0

    @Published private(set) var status: SpeechModelStatus = .notLoaded

    private var modelLoadingTask: Task<Any, Error>?

    /// FluidAudio puts the voice in `Models/pocket-tts` under this, next to the
    /// speech model.
    private static let nudgeSupportDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Nudge", isDirectory: true)

    /// Downloads (first run only) and loads the model. Safe to call repeatedly:
    /// every caller waits on the same load, and a failed load can be retried.
    func loadIfNeeded() async throws {
        _ = try await loadedManager()
    }

    /// The sound of one piece of text in one of the voices.
    func synthesize(_ text: String, voiceName: String) async throws -> [Float] {
        let manager = try await loadedManager()
        // Loading throws before this on an older macOS
        guard #available(macOS 15.0, *), let phononManager = manager as? PocketTtsSmallManager else {
            throw PhononVoiceUnavailableError()
        }
        return try await phononManager.synthesizeSamples(text: text, voice: voiceName)
    }

    /// Typed `Any` because FluidAudio's manager only exists on macOS 15 and later.
    private func loadedManager() async throws -> Any {
        if let modelLoadingTask {
            return try await modelLoadingTask.value
        }

        let newModelLoadingTask = Task { try await self.loadDownloadingIfMissing() }
        modelLoadingTask = newModelLoadingTask

        do {
            let manager = try await newModelLoadingTask.value
            status = .ready
            return manager
        } catch {
            modelLoadingTask = nil
            status = .failed(message: error.localizedDescription)
            print("❌ Voice model failed to load: \(error)")
            NudgeLog.record("ERROR voice model: \(String(error.localizedDescription.prefix(300)))")
            throw error
        }
    }

    private func loadDownloadingIfMissing() async throws -> Any {
        guard #available(macOS 15.0, *) else { throw PhononVoiceUnavailableError() }
        status = .preparing

        let manager = PocketTtsSmallManager(model: .phonon31m)
        try await manager.initialize(directory: Self.nudgeSupportDirectory, progressHandler: Self.showDownloadProgress)

        // A download cut off part way can leave the model without some voices,
        // which FluidAudio only notices for the default one
        let availableVoiceNames = try await manager.availableVoices()
        if !NudgeVoiceOption.allCases.allSatisfy({ availableVoiceNames.contains($0.phononVoiceName) }) {
            try await ModelHub.download(
                .pocketTts,
                subdirectory: PocketTtsSmallModel.phonon31m.repoSubdirectory,
                to: Self.nudgeSupportDirectory
                    .appendingPathComponent(PocketTtsConstants.defaultModelsSubdirectory)
                    .appendingPathComponent(Repo.pocketTts.folderName),
                progressHandler: Self.showDownloadProgress,
                // Only the voices: the folder also holds versions of the model
                // that are never run, several hundred megabytes of them
                shouldSkip: { !($0.hasSuffix("/voices") || $0.contains("/voices/")) }
            )
        }
        return manager
    }

    private nonisolated static func showDownloadProgress(_ downloadProgress: DownloadProgress) {
        let percentComplete = min(100, Int(downloadProgress.fractionCompleted * 100))
        Task { @MainActor in
            PhononVoiceModel.shared.updateDownloadProgress(percentComplete: percentComplete)
        }
    }

    private func updateDownloadProgress(percentComplete: Int) {
        // A late progress callback must not overwrite a finished or failed load
        switch status {
        case .preparing, .downloading:
            status = percentComplete < 100 ? .downloading(percentComplete: percentComplete) : .preparing
        case .notLoaded, .ready, .failed:
            break
        }
    }
}
