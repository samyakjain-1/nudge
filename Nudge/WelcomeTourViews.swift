//
//  WelcomeTourViews.swift
//  Nudge
//
//  The welcome tour's cards, which drop from the notch, and the keycaps they
//  share with the Home tab.
//

import SwiftUI

/// Drawn like a key on the keyboard, with a lip along the bottom. Not a button.
struct KeycapView: View {
    let keySymbol: String
    var isLarge = false
    var isPressed = false

    var body: some View {
        let keycapShape = RoundedRectangle(cornerRadius: isLarge ? 8 : 6, style: .continuous)

        Text(keySymbol)
            .font(.system(size: isLarge ? 18 : 13, weight: .medium))
            .foregroundColor(DS.Colors.textPrimary)
            .frame(width: isLarge ? 46 : 28, height: isLarge ? 40 : 24)
            .background {
                // The lip is a second key shape peeking out underneath
                keycapShape
                    .fill(DS.Colors.keycapLip)
                    .offset(y: isPressed ? 0 : 2)
                if isPressed {
                    keycapShape.fill(DS.Colors.accent)
                } else {
                    keycapShape.fill(LinearGradient(
                        colors: [DS.Colors.keycapTop, DS.Colors.keycapBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                }
            }
            .overlay(keycapShape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            // Sinks as it is held
            .offset(y: isPressed ? 2 : 0)
            .animation(.easeOut(duration: 0.12), value: isPressed)
    }
}

/// How far the user has got with the step on the card.
enum WelcomeTourStatus: Equatable {
    case waiting
    /// The speech model or the voice is still loading.
    case gettingReady
    case listening
    case working
    case done
    /// The box for typing is open.
    case typing
    /// A question came with nothing circled.
    case needsCircle
    /// The answer had no circle or board to show.
    case nothingShown
}

struct WelcomeTourCardView: View {
    let step: WelcomeTourStep
    let status: WelcomeTourStatus
    let practiceText: String
    /// The arrow's color, which the circling demonstration is drawn in.
    let demonstrationColor: Color
    let cardWidth: CGFloat
    /// The strip level with the camera housing, which nothing is written over.
    let notchStripHeight: CGFloat
    /// Accepts the offer, skips a step or closes the last card.
    let onAdvance: () -> Void
    let onEndTour: () -> Void
    /// Asks one of the explain step's suggested topics.
    let onPickTopic: (String) -> Void

    var body: some View {
        VStack(spacing: 10) {
            switch step {
            case .offer:
                heading("I'm Nudge", detail: "Want to see what else I can do?")
                HStack(spacing: 8) {
                    pillButton("Show me", isProminent: true, action: onAdvance)
                    pillButton("Skip", isProminent: false, action: onEndTour)
                }
            case .find:
                title("Ask me to find something")
                keys(["⌃", "⌥"], caption: "Hold", spokenAs: "Hold control and option")
                sayBubble("find the clock")
                statusLine
                progressRow
            case .explain:
                title("Ask how anything works")
                keys(["⌃", "⌥"], caption: "Hold, and say your own topic", spokenAs: "Hold control and option, and say your own topic")
                Text("or click an idea")
                    .font(.system(size: 12))
                    .foregroundColor(DS.Colors.textTertiary)
                VStack(spacing: 6) {
                    ForEach(WelcomeTour.topicIdeas, id: \.self) { topicQuestion in
                        TopicIdeaButton(topicQuestion: topicQuestion) {
                            onPickTopic(topicQuestion)
                        }
                    }
                }
                statusLine
                progressRow
            case .circle:
                title("Circle it, then ask")
                CircleDemonstrationView(lineColor: demonstrationColor)
                keys(["⌃", "⌥"], caption: "Hold, and circle something", spokenAs: "Hold control and option, and circle something")
                sayBubble("what is this?")
                statusLine
                progressRow
            case .type:
                title("Rather not talk?")
                keys(["⌃", "⌃"], caption: "Tap twice", spokenAs: "Tap control twice")
                Text("then point at something and type")
                    .font(.system(size: 12))
                    .foregroundColor(DS.Colors.textTertiary)
                sayBubble("what does this do?")
                statusLine
                progressRow
            case .dictate:
                title("Write with your voice")
                keys(["⌘", "⇧"], caption: "Hold", spokenAs: "Hold command and shift")
                sayBubble("running five minutes late")
                practiceBox
                statusLine
                progressRow
            case .finished:
                heading("That's it for now", detail: "Play this again any time from Settings.")
                pillButton("Done", isProminent: true, action: onAdvance)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, notchStripHeight + 8)
        .padding(.bottom, 14)
        .frame(width: cardWidth)
        .background(
            UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22, style: .continuous)
                .fill(Color.black)
        )
        .fixedSize(horizontal: false, vertical: true)
    }

    private func heading(_ title: String, detail: String) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(DS.Colors.textPrimary)

            Text(detail)
                .font(.system(size: 12))
                .foregroundColor(DS.Colors.textSecondary)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(DS.Colors.textPrimary)
    }

    /// The keys to press, which light while they are doing something.
    private func keys(_ keySymbols: [String], caption: String, spokenAs: String) -> some View {
        VStack(spacing: 7) {
            Text(caption)
                .font(.system(size: 12))
                .foregroundColor(DS.Colors.textTertiary)

            HStack(spacing: 8) {
                // By position, as both keys can be the same one
                ForEach(keySymbols.indices, id: \.self) { keyIndex in
                    KeycapView(keySymbol: keySymbols[keyIndex], isLarge: true, isPressed: status == .listening || status == .typing)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenAs)
    }

    private func sayBubble(_ words: String) -> some View {
        Text("\u{201C}\(words)\u{201D}")
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(DS.Colors.tourSayText)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(Capsule().fill(DS.Colors.tourSayBubble))
    }

    private var practiceBox: some View {
        Text(practiceText.isEmpty ? "your words appear here" : practiceText)
            .font(.system(size: 12))
            .foregroundColor(practiceText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous).fill(DS.Colors.panelCard))
    }

    private var progressRow: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                ForEach(WelcomeTourStep.dottedSteps.indices, id: \.self) { stepIndex in
                    let isCurrent = WelcomeTourStep.dottedSteps[stepIndex] == step
                    Capsule()
                        .fill(isCurrent ? DS.Colors.accent : DS.Colors.panelSelectedTab)
                        .frame(width: isCurrent ? 16 : 6, height: 6)
                }
            }

            Spacer()

            textButton(status == .done ? "Next" : "Skip", action: onAdvance)
            textButton("End tour", action: onEndTour)
        }
    }

    private var statusLine: some View {
        let text: String
        let color: Color
        switch status {
        case .waiting:
            text = "waiting for you…"
            color = DS.Colors.textTertiary
        case .gettingReady:
            text = "still getting my ears ready…"
            color = DS.Colors.textTertiary
        case .listening:
            text = step == .dictate ? "Dictating…" : "Listening…"
            color = step == .dictate ? DS.Colors.notchDictating : DS.Colors.notchListening
        case .working:
            switch step {
            case .dictate: text = "Writing it down…"
            case .find: text = "Looking… esc stops me."
            case .explain: text = "Drawing it… esc stops me."
            default: text = "Answering… esc stops me."
            }
            color = DS.Colors.notchThinking
        case .done:
            switch step {
            case .dictate: text = "In any app, it goes where your cursor is."
            case .find: text = "There it is. Click anywhere to clear it."
            case .explain: text = "The board stays up until the tour ends."
            case .circle: text = "I see what you circle."
            case .type: text = "I see where you point."
            default: text = "Got it. Esc stops me any time."
            }
            color = DS.Colors.tourDone
        case .typing:
            text = "Type it, then press ↵"
            color = DS.Colors.notchListening
        case .needsCircle:
            text = "Keep the keys held and circle it with the pointer."
            color = DS.Colors.textSecondary
        case .nothingShown:
            text = step == .find ? "I couldn't find that. Try something you can see." : "Ask me how something works."
            color = DS.Colors.textSecondary
        }
        return Text(text)
            .font(.system(size: 11))
            .foregroundColor(color)
            .multilineTextAlignment(.center)
    }

    private func pillButton(_ title: String, isProminent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isProminent ? .black : DS.Colors.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Capsule().fill(isProminent ? Color.white : DS.Colors.panelCard))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }
}

/// A suggested topic, which lights under the pointer as it can be clicked.
private struct TopicIdeaButton: View {
    let topicQuestion: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(topicQuestion)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.tourSayText)
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(Capsule().fill(DS.Colors.tourSayBubble))
                .brightness(isHovered ? 0.08 : 0)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovered = $0 }
    }
}

/// The gesture, drawn over and over: a line going around something on the screen.
private struct CircleDemonstrationView: View {
    let lineColor: Color
    @Environment(\.accessibilityReduceMotion) private var isReduceMotionOn

    private let secondsPerLoop = 2.4
    private let secondsDrawing = 1.6
    private let ringSize = CGSize(width: 66, height: 34)

    var body: some View {
        TimelineView(.animation(paused: isReduceMotionOn)) { timeline in
            let secondsIntoLoop = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: secondsPerLoop)
            let drawnShare = isReduceMotionOn ? 1 : min(1, secondsIntoLoop / secondsDrawing)
            // An ellipse's line starts at its right and goes round clockwise
            let angle = drawnShare * 2 * Double.pi

            ZStack {
                thingOnScreen

                Ellipse()
                    .trim(from: 0, to: drawnShare)
                    .stroke(lineColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .frame(width: ringSize.width, height: ringSize.height)

                Image(systemName: "cursorarrow")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    // The arrow's tip, not its middle, is on the line
                    .offset(
                        x: cos(angle) * ringSize.width / 2 + 5,
                        y: sin(angle) * ringSize.height / 2 + 7
                    )
            }
        }
        .frame(height: 70)
        .accessibilityHidden(true)
    }

    /// A button between two lines of text.
    private var thingOnScreen: some View {
        VStack(spacing: 14) {
            Capsule()
                .fill(DS.Colors.textTertiary)
                .frame(width: 96, height: 4)
            Capsule()
                .fill(DS.Colors.textPrimary)
                .frame(width: 40, height: 14)
            Capsule()
                .fill(DS.Colors.textTertiary)
                .frame(width: 96, height: 4)
        }
    }
}

/// The card for the step under way, kept up to date with what the user is doing.
struct WelcomeTourContainerView: View {
    @ObservedObject var welcomeTour: WelcomeTour
    @ObservedObject var companionManager: CompanionManager
    let cardWidth: CGFloat
    let notchStripHeight: CGFloat
    /// The window is sized from the card.
    let onHeightChange: (CGFloat) -> Void

    @State private var hasDropped = false

    var body: some View {
        Group {
            if let step = welcomeTour.step {
                WelcomeTourCardView(
                    step: step,
                    status: status(for: step),
                    practiceText: welcomeTour.practiceText,
                    demonstrationColor: companionManager.selectedCursorColor.color,
                    cardWidth: cardWidth,
                    notchStripHeight: notchStripHeight,
                    onAdvance: { welcomeTour.advance() },
                    onEndTour: { welcomeTour.end() },
                    onPickTopic: { companionManager.askTourTopic($0) }
                )
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.height
                } action: { cardHeight in
                    onHeightChange(cardHeight)
                }
            }
        }
        // Starts out of sight above the screen's edge
        .offset(y: hasDropped ? 0 : -260)
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                hasDropped = true
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func status(for step: WelcomeTourStep) -> WelcomeTourStatus {
        if welcomeTour.isStepDone { return .done }
        if step == .dictate {
            if companionManager.isDictatingToApp {
                return companionManager.isHoldingToDictate ? .listening : .working
            }
            return companionManager.isSpeechModelUnavailable ? .gettingReady : .waiting
        }
        if welcomeTour.hasUserActed { return .working }
        if step == .type {
            if companionManager.isTypingAtCursor { return .typing }
            return companionManager.isVoiceModelStillLoading ? .gettingReady : .waiting
        }
        if companionManager.isPushToTalkShortcutHeld { return .listening }
        if companionManager.isSpeechModelUnavailable || companionManager.isVoiceModelStillLoading {
            return .gettingReady
        }
        if welcomeTour.didShowNothing { return .nothingShown }
        return welcomeTour.needsCircle ? .needsCircle : .waiting
    }
}
