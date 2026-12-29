//
//  NotchStates.swift
//  Nudge
//
//  What the notch shows besides the panel: a color for each thing Nudge is doing
//  (its pen scribble is in HandDrawn), and the message that drops down when
//  something fails.
//

import SwiftUI

extension NotchActivity {
    /// Each state has its own color, so it can be told apart out of the corner
    /// of an eye. They do not follow the arrow color.
    var color: Color {
        switch self {
        case .listening: return DS.Colors.notchListening
        case .thinking: return DS.Colors.notchThinking
        case .speaking: return DS.Colors.notchSpeaking
        case .dictating: return DS.Colors.notchDictating
        case .walkthrough: return DS.Colors.textPrimary
        case .copied, .pasted, .typed: return DS.Colors.success
        }
    }
}

extension NotchActivity {
    /// What the arrow's face shows while this is going on.
    var buddyMood: BuddyMood {
        switch self {
        case .listening: return .surprised
        case .thinking: return .lookingUp
        case .dictating: return .lookingDown
        case .copied, .pasted, .typed: return .happy
        case .speaking, .walkthrough: return .neutral
        }
    }
}

/// Cuts the voice off, beside the word "Speaking".
struct NotchStopVoiceButton: View {
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "stop.fill")
                .font(.system(size: 7, weight: .bold))
                .foregroundColor(NotchActivity.speaking.color)
                .frame(width: 18, height: 18)
                .background(Capsule().fill(isHovering ? DS.Colors.panelSelectedTab : DS.Colors.panelCard))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovering = $0 }
        .help("Stop talking (Esc)")
        .accessibilityLabel("Stop talking")
    }
}

/// Something that went wrong, to drop down from the notch.
struct NotchError: Equatable {
    let id = UUID()
    let title: String
    let detail: String
    var canTryAgain = false
}

struct NotchErrorView: View {
    let notchError: NotchError
    /// The strip level with the camera housing, which nothing is written over.
    let notchStripHeight: CGFloat
    let onTryAgain: () -> Void
    let onDismiss: () -> Void
    /// False shows it in place at once.
    var dropsIn = true

    @State private var hasDropped = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(DS.Colors.notchDictating)

                VStack(alignment: .leading, spacing: 2) {
                    Text(notchError.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(DS.Colors.textPrimary)

                    Text(notchError.detail)
                        .font(.system(size: 11))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DS.Colors.textTertiary)
                        .frame(width: 20, height: 20)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .accessibilityLabel("Dismiss")
            }

            if notchError.canTryAgain {
                Button(action: onTryAgain) {
                    Text("Try again")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.white))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, notchStripHeight + 8)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18, style: .continuous)
                .fill(Color.black)
        )
        // Starts out of sight above the screen's edge
        .offset(y: hasDropped || !dropsIn ? 0 : -(notchStripHeight + 120))
        .onAppear {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                hasDropped = true
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
