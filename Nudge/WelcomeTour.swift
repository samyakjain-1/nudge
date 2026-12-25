//
//  WelcomeTour.swift
//  Nudge
//
//  The first-run tour that drops from the notch: which card is up, and when
//  the user has done what it asks, so the next one can follow.
//

import Combine
import Foundation

enum WelcomeTourStep: Equatable {
    /// "Want to see what else I can do?"
    case offer
    case talk
    case dictate
    case finished

    /// The steps the user tries for themselves, in order.
    static let tryItSteps: [WelcomeTourStep] = [.talk, .dictate]

    var spokenLine: String {
        switch self {
        case .offer: return "want to see what else i can do?"
        case .talk: return "hold control and option, and ask me what i can do."
        case .dictate: return "now hold command and shift, and say anything."
        case .finished: return "that's it for now. you can play this again from settings."
        }
    }
}

@MainActor
final class WelcomeTour: ObservableObject {
    @Published private(set) var step: WelcomeTourStep?
    /// True once the user has done what the card asks.
    @Published private(set) var hasUserActed = false
    /// True once that has had its result, shortly before the tour moves on.
    @Published private(set) var isStepDone = false
    /// What was dictated on the practice step.
    @Published private(set) var practiceText = ""

    /// Whether a reply is still being made or spoken.
    var isNudgeAnswering: () -> Bool = { false }
    var didAnswerFail: () -> Bool = { false }
    var narrate: (String) -> Void = { _ in }
    var onEnd: () -> Void = {}

    var secondsBetweenChecks = 0.3
    var secondsDoneStays = 3.0
    var secondsFinishedStays = 8.0

    private var advanceTask: Task<Void, Never>?

    var isActive: Bool { step != nil }

    func offer() {
        show(.offer)
    }

    /// The card's button: accepts the offer, skips a step or closes the last card.
    func advance() {
        switch step {
        case .offer: show(.talk)
        case .talk: show(.dictate)
        case .dictate: show(.finished)
        case .finished, nil: end()
        }
    }

    func end() {
        advanceTask?.cancel()
        guard step != nil else { return }
        step = nil
        hasUserActed = false
        isStepDone = false
        practiceText = ""
        onEnd()
    }

    /// Talking again must not be cut short by the last question's move to the next card.
    func userStartedTalking() {
        guard step == .talk else { return }
        advanceTask?.cancel()
        hasUserActed = false
        isStepDone = false
    }

    /// A question has been sent, spoken or typed. The card waits for the whole answer.
    func userDidAsk() {
        guard step == .talk else { return }
        advanceTask?.cancel()
        hasUserActed = true
        isStepDone = false

        advanceTask = Task {
            // The request is not marked as under way until just after this
            repeat {
                try? await Task.sleep(for: .seconds(secondsBetweenChecks))
                guard !Task.isCancelled else { return }
            } while isNudgeAnswering()

            guard !didAnswerFail() else {
                hasUserActed = false
                return
            }
            await finishStep()
        }
    }

    /// - Returns: True when the words went to the practice box, so they must not
    ///   also be typed into an app.
    func takeDictation(_ spokenText: String) -> Bool {
        guard step == .dictate else { return false }
        advanceTask?.cancel()
        practiceText = spokenText
        hasUserActed = true
        advanceTask = Task { await finishStep() }
        return true
    }

    private func finishStep() async {
        isStepDone = true
        try? await Task.sleep(for: .seconds(secondsDoneStays))
        guard !Task.isCancelled else { return }
        advance()
    }

    private func show(_ newStep: WelcomeTourStep) {
        advanceTask?.cancel()
        hasUserActed = false
        isStepDone = false
        practiceText = ""
        step = newStep
        narrate(newStep.spokenLine)

        if newStep == .finished {
            advanceTask = Task {
                try? await Task.sleep(for: .seconds(secondsFinishedStays))
                guard !Task.isCancelled else { return }
                end()
            }
        }
    }
}
