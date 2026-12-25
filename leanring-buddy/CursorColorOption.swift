//
//  CursorColorOption.swift
//  leanring-buddy
//
//  The colors the user can pick for the arrow cursor. Everything the cursor turns
//  into (waveform, spinner, speech bubbles) and the notch icon follow the choice.
//

import SwiftUI

enum CursorColorOption: String, CaseIterable, Identifiable {
    case blue, purple, pink, red, orange, yellow, green, white

    var id: String { rawValue }
    var displayName: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .blue: return DS.Colors.overlayCursorBlue
        case .purple: return Color(hex: "#8B5CF6")
        case .pink: return Color(hex: "#EC4899")
        case .red: return Color(hex: "#EF4444")
        case .orange: return Color(hex: "#F97316")
        case .yellow: return Color(hex: "#FACC15")
        case .green: return Color(hex: "#22C55E")
        case .white: return Color(hex: "#F5F5F5")
        }
    }

    /// Color of the text in a speech bubble filled with `color`, so it stays readable.
    var bubbleTextColor: Color {
        switch self {
        case .blue, .purple, .pink, .red: return .white
        case .orange, .yellow, .green, .white: return .black
        }
    }
}
