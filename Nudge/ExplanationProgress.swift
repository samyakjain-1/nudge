//
//  ExplanationProgress.swift
//  Nudge
//
//  The thin line on a board or a model that fills while the voice explains it.
//

import Combine
import SwiftUI

/// How far the explanation of one window has got.
@MainActor
final class ExplanationProgress: ObservableObject {
    /// From 0 to 1. Nil while nothing is being explained, which hides the line.
    @Published var fraction: Double?
    /// The arrow's, as the line is its way of showing where it has got to.
    @Published var color = Color.white
}

/// Moves the lines of the windows a reply is about along with the voice.
@MainActor
final class ExplanationProgressFollower {
    private var followingTask: Task<Void, Never>?
    private var followedProgresses: [ExplanationProgress] = []

    /// How long a full line stays before it goes.
    var secondsFullLineStays: TimeInterval = 0.8

    /// - Parameters:
    ///   - totalWordCount: The words in everything being said. The length of the
    ///     speech is not known until all of it has been made, but its words are.
    ///   - spokenWords: The words the voice has so far, with when each is said.
    ///   - playbackTime: The voice's position, or nil when it is not playing.
    func start(
        _ progresses: [ExplanationProgress],
        color: Color,
        totalWordCount: Int,
        spokenWords: @escaping @MainActor () -> [SubtitleWord],
        playbackTime: @escaping @MainActor () -> TimeInterval?
    ) {
        stop()
        // The voice may have finished before the windows were up
        guard !progresses.isEmpty, totalWordCount > 0, playbackTime() != nil else { return }
        followedProgresses = progresses
        progresses.forEach { $0.color = color }

        followingTask = Task { [weak self] in
            var fraction = 0.0
            while let position = playbackTime() {
                let saidWordCount = spokenWords().count { $0.startTime <= position }
                // Never backwards
                fraction = max(fraction, min(1, Double(saidWordCount) / Double(totalWordCount)))
                self?.followedProgresses.forEach { $0.fraction = fraction }
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            guard let self else { return }
            self.followedProgresses.forEach { $0.fraction = 1 }
            try? await Task.sleep(for: .seconds(self.secondsFullLineStays))
            guard !Task.isCancelled else { return }
            self.stop()
        }
    }

    /// Takes the lines away, as when the voice is cut off.
    func stop() {
        followingTask?.cancel()
        followingTask = nil
        followedProgresses.forEach { $0.fraction = nil }
        followedProgresses = []
    }
}

struct ExplanationProgressLine: View {
    @ObservedObject var progress: ExplanationProgress
    let trackColor: Color
    /// Changes a color that would not show where the line is, such as white on paper.
    var readableColor: (Color) -> Color = { $0 }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(trackColor)
                Capsule()
                    .fill(readableColor(progress.color))
                    .frame(width: geometry.size.width * (progress.fraction ?? 0))
                    .animation(.linear(duration: 0.25), value: progress.fraction)
            }
        }
        .frame(height: 3)
        .opacity(progress.fraction == nil ? 0 : 1)
        .animation(.easeOut(duration: 0.3), value: progress.fraction == nil)
        .allowsHitTesting(false)
    }
}
