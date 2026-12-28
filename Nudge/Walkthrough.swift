//
//  Walkthrough.swift
//  Nudge
//
//  Guided steps, shown one at a time. While a walkthrough is under way, Claude ends
//  each reply with a block naming the step to do now:
//
//      [STEP:screen2]
//      goal: export the page as a pdf
//      title: Open the File menu
//      click 60,2 96,22
//      [/STEP]
//
//  A step that puts text in also ends with "paste:" and the text on the lines
//  under it, which a card offers to paste. Or, once there is nothing left to do, a block that only says "done".
//

import CoreGraphics
import Foundation

/// What a [STEP] block asks for.
nonisolated enum WalkthroughReply: Equatable {
    case step(WalkthroughStep)
    case finished

    init?(block: String) {
        // Text to paste is kept as written, and nothing in it is read as a line of the step
        let (stepText, pasteText) = PasteRequest.separatingPasteText(from: block, closingTag: "[/STEP]")
        let blockLines = stepText.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }

        // Claude may also put it on one line, as in "[STEP]done[/STEP]"
        let finishedLines = ["done", "[step]done", "done[/step]", "[step]done[/step]"]
        if blockLines.contains(where: { finishedLines.contains($0.lowercased()) }) {
            self = .finished
            return
        }

        guard let title = Self.value(named: "title", in: blockLines) else { return nil }
        self = .step(WalkthroughStep(
            goal: Self.value(named: "goal", in: blockLines),
            title: title,
            clickBox: blockLines.compactMap { Self.box(named: "click", fromLine: $0) }.first,
            screenNumber: blockLines.first.flatMap { Self.screenNumber(fromOpeningLine: $0, blockName: "STEP") },
            pasteText: pasteText
        ))
    }

    static func value(named name: String, in blockLines: [String]) -> String? {
        let prefix = name + ":"
        guard let line = blockLines.first(where: { $0.lowercased().hasPrefix(prefix) }) else { return nil }
        let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    static func screenNumber(fromOpeningLine line: String, blockName: String) -> Int? {
        let openingPrefix = "[" + blockName + ":screen"
        guard line.hasPrefix(openingPrefix) else { return nil }
        return Int(line.dropFirst(openingPrefix.count).prefix(while: \.isNumber))
    }

    /// The box on a line such as "click 60,2 96,22".
    static func box(named keyword: String, fromLine line: String) -> CGRect? {
        guard line.lowercased().hasPrefix(keyword) else { return nil }
        let coordinates = line.dropFirst(keyword.count)
            .split(whereSeparator: { $0 == "," || $0 == ":" || $0.isWhitespace })
            .compactMap { Double($0) }
        guard coordinates.count == 4 else { return nil }
        return CGRect(
            x: min(coordinates[0], coordinates[2]),
            y: min(coordinates[1], coordinates[3]),
            width: abs(coordinates[2] - coordinates[0]),
            height: abs(coordinates[3] - coordinates[1])
        )
    }
}

nonisolated struct WalkthroughStep: Equatable {
    /// Given with the first step only, so a goal starts a new walkthrough.
    let goal: String?
    let title: String
    /// What to click, in screenshot pixels. Nil when the step is not a click.
    let clickBox: CGRect?
    /// Which screen the box is on (1-based), or nil for the cursor's screen.
    let screenNumber: Int?
    /// Text for the user to put in the box. Clicking the box then only puts the
    /// cursor there, and does not finish the step.
    var pasteText: String? = nil
}

/// The walkthrough under way and the step the user is on.
nonisolated struct Walkthrough: Equatable {
    let goal: String
    private(set) var stepNumber = 1
    private(set) var stepTitle: String
    /// Where a click finishes the step, in AppKit's screen coordinates.
    private(set) var clickArea: CGRect?
    /// Whether steps are spoken, or were asked for by typing and stay silent.
    var shouldSpeakReplies: Bool

    /// Requests sent because of clicks, and clicks that did not finish the step,
    /// since the user last asked for something themselves.
    private var automaticRequestCount = 0
    private var unfinishedClickCount = 0

    /// Each click that moves on costs a request, so these stop one going on forever.
    private static let maximumAutomaticRequestCount = 15
    private static let maximumUnfinishedClickCount = 3
    /// People click slightly beside small buttons, and boxes can be a little off.
    private static let clickTolerance: CGFloat = 8

    init(goal: String, stepTitle: String, clickArea: CGRect?, shouldSpeakReplies: Bool) {
        self.goal = goal
        self.stepTitle = stepTitle
        self.clickArea = clickArea
        self.shouldSpeakReplies = shouldSpeakReplies
    }

    func movesOn(afterClickAt screenLocation: CGPoint) -> Bool {
        guard let clickArea,
              automaticRequestCount < Self.maximumAutomaticRequestCount,
              unfinishedClickCount < Self.maximumUnfinishedClickCount else { return false }
        return clickArea.insetBy(dx: -Self.clickTolerance, dy: -Self.clickTolerance).contains(screenLocation)
    }

    mutating func recordAutomaticRequest() {
        automaticRequestCount += 1
    }

    /// The user pressed Next or said something, so clicks may move on again.
    mutating func recordUserRequest() {
        automaticRequestCount = 0
        unfinishedClickCount = 0
    }

    /// Goes to the step Claude gave. The same title again means it is not done yet.
    mutating func show(stepTitle newStepTitle: String, clickArea newClickArea: CGRect?, afterClick: Bool) {
        if newStepTitle.caseInsensitiveCompare(stepTitle) == .orderedSame {
            if afterClick {
                unfinishedClickCount += 1
            }
        } else {
            stepNumber += 1
            unfinishedClickCount = 0
        }
        stepTitle = newStepTitle
        clickArea = newClickArea
    }

    /// Screenshot pixels count down from the top left, AppKit's points up from the
    /// bottom left of the main display.
    static func screenArea(forClickBox clickBox: CGRect, screenshotSize: CGSize, displayFrame: CGRect) -> CGRect {
        let horizontalScale = displayFrame.width / screenshotSize.width
        let verticalScale = displayFrame.height / screenshotSize.height
        return CGRect(
            x: displayFrame.minX + clickBox.minX * horizontalScale,
            y: displayFrame.maxY - clickBox.maxY * verticalScale,
            width: clickBox.width * horizontalScale,
            height: clickBox.height * verticalScale
        )
    }

    /// Stopping should not have to wait for a reply from Claude.
    static func isStopRequest(_ message: String) -> Bool {
        let words = message.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return ["stop", "stop it", "stop the walkthrough", "stop walkthrough", "cancel", "never mind", "nevermind"]
            .contains(words)
    }

    /// Added to the system prompt while the walkthrough is under way.
    func descriptionForClaude(isAfterClick: Bool) -> String {
        var description = """
        a walkthrough is under way.
        goal: \(goal)
        they are on step \(stepNumber), titled: \(stepTitle)
        """
        if isAfterClick {
            description += "\nthis message was sent by itself because they clicked inside the box of that step. "
                + "the screenshot was taken after the click, so check in it whether the click worked."
        }
        description += "\nif the next click would delete, send, post, pay for or reset something, warn them and give the step without a click line."
        return description
    }
}
