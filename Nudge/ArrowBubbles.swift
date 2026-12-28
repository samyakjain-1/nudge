//
//  ArrowBubbles.swift
//  Nudge
//
//  The bubbles beside the arrow while a reply is on its way: what was heard,
//  and what Nudge is busy with.
//

import SwiftUI

/// Something that takes a while, worth saying when Nudge is at it.
nonisolated enum ArrowActivity: String {
    case searchingTheWeb = "searching the web"
    case drawing = "drawing it"
    case building = "building it"

    /// What a reply that is still arriving has begun to make, going by the blocks
    /// opened so far. A block that only closes or moves something makes nothing.
    static func beingMade(in partialReplyText: String) -> ArrowActivity? {
        let kinds: [(blockOpening: String, lineThatMakesSomething: String, activity: ArrowActivity)] = [
            ("[DRAW", "", .drawing),
            ("[BOARD", "\ntitle:", .drawing),
            ("[MODEL", "\nbuild:", .building)
        ]
        let begun: [(start: String.Index, activity: ArrowActivity)] = kinds.compactMap { kind in
            guard let opening = partialReplyText.range(of: kind.blockOpening) else { return nil }
            if !kind.lineThatMakesSomething.isEmpty,
               partialReplyText.range(
                   of: kind.lineThatMakesSomething,
                   range: opening.upperBound..<partialReplyText.endIndex
               ) == nil {
                return nil
            }
            return (opening.lowerBound, kind.activity)
        }
        // The one it got to last
        return begun.max { $0.start < $1.start }?.activity
    }
}

nonisolated struct ArrowBubbles: Equatable {
    /// What the user said, so they can see it was heard right.
    var heardWords: String?
    var activity: ArrowActivity?
}

struct ArrowBubblesView: View {
    let bubbles: ArrowBubbles
    let arrowColor: Color
    let arrowTextColor: Color
    /// Which side of this view the arrow is on, for lining the bubbles up with it.
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 5) {
            if let heardWords = bubbles.heardWords {
                bubble(heardWords, fill: arrowColor, textColor: arrowTextColor)
            }
            if let activity = bubbles.activity {
                // The color the notch uses while it thinks
                bubble(activity.rawValue, fill: DS.Colors.notchThinking, textColor: .black)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: bubbles)
    }

    private func bubble(_ text: String, fill: Color, textColor: Color) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(textColor)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
            .transition(.scale(scale: 0.7).combined(with: .opacity))
    }
}
