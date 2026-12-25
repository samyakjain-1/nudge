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
    /// Name something on the screen, and it is circled with the rest dimmed.
    case find
    /// Name anything, and how it works is drawn on a board.
    case explain
    case circle
    case type
    case dictate
    case finished

    /// The steps the progress dots count, in order.
    static let dottedSteps: [WelcomeTourStep] = [.find, .explain, .circle, .type, .dictate]

    var spokenLine: String {
        switch self {
        case .offer: return "want to see what else i can do?"
        case .find: return "hold control and option, and ask me to find anything on your screen."
        case .explain: return "now ask me how anything works. pick one of these, or think of your own."
        case .circle: return "now you try. hold control and option, circle something, and ask what it is."
        case .type: return "you don't have to talk. tap control twice, point at something, and type."
        case .dictate: return "now hold command and shift, and say anything."
        case .finished: return "that's it for now. you can play this again from settings."
        }
    }
}

@MainActor
final class WelcomeTour: ObservableObject {
    /// Offered on the explain step's card, for anyone with no topic in mind.
    static let topicIdeas = ["how does wifi work?", "how do planes fly?", "how is chocolate made?"]

    @Published private(set) var step: WelcomeTourStep?
    /// True once the user has done what the card asks.
    @Published private(set) var hasUserActed = false
    /// True once that has had its result, shortly before the tour moves on.
    @Published private(set) var isStepDone = false
    /// What was dictated on the practice step.
    @Published private(set) var practiceText = ""
    /// True after a question on the circle step that had nothing circled.
    @Published private(set) var needsCircle = false
    /// True after a request on the find or explain step whose answer had no
    /// circle or board to show.
    @Published private(set) var didShowNothing = false

    /// Whether a reply is still being made or spoken.
    var isNudgeAnswering: () -> Bool = { false }
    var didAnswerFail: () -> Bool = { false }
    var narrate: (String) -> Void = { _ in }
    /// Whether the last answer on the find or explain step put up its circle or board.
    var didAnswerShowSomething: () -> Bool = { false }
    /// Takes the find step's circle and dimming off the screen.
    var clearCircle: () -> Void = {}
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
        case .offer: show(.find)
        case .find: show(.explain)
        case .explain: show(.circle)
        case .circle: show(.type)
        case .type: show(.dictate)
        case .dictate: show(.finished)
        case .finished, nil: end()
        }
    }

    func end() {
        advanceTask?.cancel()
        guard step != nil else { return }
        if step == .find {
            clearCircle()
        }
        step = nil
        hasUserActed = false
        isStepDone = false
        practiceText = ""
        needsCircle = false
        didShowNothing = false
        onEnd()
    }

    /// Talking again must not be cut short by the last question's move to the next card.
    func userStartedTalking() {
        guard step == .find || step == .explain || step == .circle || step == .type else { return }
        advanceTask?.cancel()
        hasUserActed = false
        isStepDone = false
    }

    /// A question has been sent, spoken or typed. The card waits for the whole answer.
    /// - Parameters:
    ///   - didCircle: True when the pointer traced around something while asking.
    ///   - didType: True when it was typed in the box at the arrow.
    func userDidAsk(didCircle: Bool = false, didType: Bool = false) {
        switch step {
        case .find, .explain:
            didShowNothing = false
        case .circle:
            needsCircle = !didCircle
            guard didCircle else { return }
        case .type:
            guard didType else { return }
        default:
            return
        }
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
            if (step == .find || step == .explain) && !didAnswerShowSomething() {
                hasUserActed = false
                didShowNothing = true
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
        if step == .find {
            clearCircle()
        }
        hasUserActed = false
        isStepDone = false
        practiceText = ""
        needsCircle = false
        didShowNothing = false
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
