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
}

struct WelcomeTourCardView: View {
    let step: WelcomeTourStep
    let status: WelcomeTourStatus
    let practiceText: String
    let cardWidth: CGFloat
    /// The strip level with the camera housing, which nothing is written over.
    let notchStripHeight: CGFloat
    /// Accepts the offer, skips a step or closes the last card.
    let onAdvance: () -> Void
    let onEndTour: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            switch step {
            case .offer:
                heading("I'm Nudge", detail: "Want to see what else I can do?")
                HStack(spacing: 8) {
                    pillButton("Show me", isProminent: true, action: onAdvance)
                    pillButton("Skip", isProminent: false, action: onEndTour)
                }
            case .talk:
                tryItStep(title: "Talk to me", keySymbols: ["⌃", "⌥"], wordsToSay: "what can you do?")
            case .dictate:
                tryItStep(title: "Write with your voice", keySymbols: ["⌘", "⇧"], wordsToSay: "we choose to go to the Moon")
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

    @ViewBuilder
    private func tryItStep(title: String, keySymbols: [String], wordsToSay: String) -> some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(DS.Colors.textPrimary)

        VStack(spacing: 7) {
            Text("Hold")
                .font(.system(size: 12))
                .foregroundColor(DS.Colors.textTertiary)

            HStack(spacing: 8) {
                ForEach(keySymbols, id: \.self) { keySymbol in
                    KeycapView(keySymbol: keySymbol, isLarge: true, isPressed: status == .listening)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step == .talk ? "Hold control and option" : "Hold command and shift")

        Text("\u{201C}\(wordsToSay)\u{201D}")
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(DS.Colors.tourSayText)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(Capsule().fill(DS.Colors.tourSayBubble))

        if step == .dictate {
            Text(practiceText.isEmpty ? "your words appear here" : practiceText)
                .font(.system(size: 12))
                .foregroundColor(practiceText.isEmpty ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous).fill(DS.Colors.panelCard))
        }

        statusLine

        HStack(spacing: 14) {
            HStack(spacing: 5) {
                ForEach(WelcomeTourStep.tryItSteps.indices, id: \.self) { stepIndex in
                    let isCurrent = WelcomeTourStep.tryItSteps[stepIndex] == step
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
            text = step == .dictate ? "Writing it down…" : "Answering… esc stops me."
            color = DS.Colors.notchThinking
        case .done:
            text = step == .dictate
                ? "In any app, it goes where your cursor is."
                : "Got it. Esc stops me any time."
            color = DS.Colors.tourDone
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
                    cardWidth: cardWidth,
                    notchStripHeight: notchStripHeight,
                    onAdvance: { welcomeTour.advance() },
                    onEndTour: { welcomeTour.end() }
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
        if companionManager.isPushToTalkShortcutHeld { return .listening }
        if companionManager.isSpeechModelUnavailable || companionManager.isVoiceModelStillLoading {
            return .gettingReady
        }
        return .waiting
    }
}
