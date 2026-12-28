//
//  GuidePlayer.swift
//  Nudge
//
//  Steps through the marks of an explanation as the voice says them. Only one
//  mark is up at a time, so it is always clear what is being talked about.
//

import Combine
import CoreGraphics
import Foundation

/// Where one thing to be marked is.
struct GuideTarget: Equatable {
    enum Shape: Equatable {
        /// A few words on a board.
        case writing
        /// The middle of a part of a 3D model, which can be turned.
        case part
        /// A whole window, such as a picture card.
        case window
        /// Words written on the user's own screen.
        case screenText
    }

    /// In AppKit screen coordinates.
    var frame: CGRect
    var shape: Shape
    /// For words on the screen, one frame for each line they run over.
    var lineFrames: [CGRect] = []
}

enum GuideLookup: Equatable {
    case found(GuideTarget)
    /// It may still appear, as a model that is being built.
    case notYet
    case missing
}

/// The mark on screen now.
struct GuideMark: Equatable {
    /// A new number for each mark, so each is drawn afresh.
    let number: Int
    let kind: GuideCue.Kind
    let targetName: String
    var target: GuideTarget
    /// Where the pointer sets off from, in AppKit screen coordinates.
    let departurePoint: CGPoint
    let startDate: Date
}

@MainActor
final class GuidePlayer: ObservableObject {
    @Published private(set) var mark: GuideMark?

    /// Finds where a named thing is right now.
    var lookUp: (String) -> GuideLookup = { _ in .missing }
    /// Called with what is being marked, or nil when nothing is.
    var onFocus: (String?) -> Void = { _ in }
    /// Called when the pointer starts and stops being busy with marks.
    var onActivityChange: (Bool) -> Void = { _ in }

    private var playingTask: Task<Void, Never>?
    private var markNumber = 0

    /// True from the start of an explanation until its last mark has gone.
    var isPlaying: Bool { playingTask != nil }

    /// A mark stays at least this long, even when the voice is well past it.
    var shortestMarkSeconds: TimeInterval = 1.3
    /// How long each stays when there is no voice to follow.
    var unspokenMarkSeconds: TimeInterval = 3
    var secondsLastMarkStays: TimeInterval = 2.5
    private let longestWaitForTarget: TimeInterval = 8

    /// - Parameters:
    ///   - spokenWords: The words the voice has so far. Empty when the reply is not
    ///     spoken or its timing is unknown.
    ///   - isMoreSpeechComing: True while there are words still to be added.
    ///   - playbackTime: The voice's position, or nil when it is not playing.
    ///   - delay: Time for the windows to appear first.
    ///   - pointerStart: Where the pointer is before the first mark.
    func start(
        _ cues: [GuideCue],
        spokenWords: @escaping @MainActor () -> [SubtitleWord],
        isMoreSpeechComing: @escaping @MainActor () -> Bool,
        playbackTime: @escaping @MainActor () -> TimeInterval?,
        delay: TimeInterval,
        pointerStart: CGPoint
    ) {
        stop()

        playingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            var cueIndex = 0
            var lastMarkDate = Date.distantPast
            var waitingSince: Date?
            var spokenTimes: [TimeInterval?] = []
            var timedWordCount = -1

            while cueIndex < cues.count {
                guard !Task.isCancelled, let self else { return }
                let cue = cues[cueIndex]
                // Words arrive a sentence at a time while the reply is spoken
                let currentWords = spokenWords()
                if currentWords.count != timedWordCount {
                    timedWordCount = currentWords.count
                    spokenTimes = GuideText.spokenTimes(for: cues, in: currentWords)
                }
                let playbackPosition = playbackTime()
                let spokenTime = spokenTimes[cueIndex]

                let isFollowingVoice = playbackPosition != nil && spokenTime != nil
                let isInASentenceStillToCome = playbackPosition != nil && spokenTime == nil && isMoreSpeechComing()
                let isSaidAlready = isFollowingVoice ? playbackPosition! >= spokenTime! : !isInASentenceStillToCome
                let secondsToStay = isFollowingVoice ? self.shortestMarkSeconds : self.unspokenMarkSeconds

                if isSaidAlready && Date().timeIntervalSince(lastMarkDate) >= secondsToStay {
                    switch self.lookUp(cue.target) {
                    case .found(let target):
                        self.show(cue, at: target, pointerStart: pointerStart)
                        lastMarkDate = Date()
                        waitingSince = nil
                        cueIndex += 1
                    case .notYet:
                        let startedWaiting = waitingSince ?? Date()
                        waitingSince = startedWaiting
                        if Date().timeIntervalSince(startedWaiting) > self.longestWaitForTarget {
                            waitingSince = nil
                            cueIndex += 1
                        }
                    case .missing:
                        cueIndex += 1
                    }
                }
                self.followTarget()
                try? await Task.sleep(for: .milliseconds(33))
            }

            // The last one stays while the voice is still going, and a moment more
            var quietSince: Date?
            while !Task.isCancelled, let self, self.mark != nil {
                if playbackTime() != nil {
                    quietSince = nil
                } else {
                    let startedBeingQuiet = quietSince ?? Date()
                    quietSince = startedBeingQuiet
                    if Date().timeIntervalSince(startedBeingQuiet) >= self.secondsLastMarkStays { break }
                }
                self.followTarget()
                try? await Task.sleep(for: .milliseconds(33))
            }
            guard !Task.isCancelled, let self else { return }
            self.removeMark()
            self.playingTask = nil
        }
    }

    func stop() {
        playingTask?.cancel()
        playingTask = nil
        removeMark()
    }

    private func show(_ cue: GuideCue, at target: GuideTarget, pointerStart: CGPoint) {
        if mark == nil {
            onActivityChange(true)
        }
        // From wherever the last mark left the pointer
        let departurePoint = mark.map { CGPoint(x: $0.target.frame.maxX, y: $0.target.frame.minY) } ?? pointerStart
        markNumber += 1
        mark = GuideMark(
            number: markNumber,
            kind: cue.kind,
            targetName: cue.target,
            target: target,
            departurePoint: departurePoint,
            startDate: Date()
        )
        onFocus(cue.target)
    }

    /// Windows can be dragged, models turned and boards closed under a mark.
    private func followTarget() {
        guard var currentMark = mark else { return }
        switch lookUp(currentMark.targetName) {
        case .found(let target):
            guard target != currentMark.target else { return }
            currentMark.target = target
            mark = currentMark
        case .notYet, .missing:
            removeMark()
        }
    }

    private func removeMark() {
        guard mark != nil else { return }
        mark = nil
        onFocus(nil)
        onActivityChange(false)
    }
}
