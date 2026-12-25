//
//  NudgeVoiceOption.swift
//  leanring-buddy
//
//  The ElevenLabs voices the user can switch between. These two can be used
//  by ID on a free ElevenLabs account.
//

import Foundation

enum NudgeVoiceOption: String, CaseIterable {
    case bella, adam

    var displayName: String { rawValue.capitalized }

    var elevenLabsVoiceID: String {
        switch self {
        case .bella: return "hpp4J3VqNfWAUOO0d1Us"
        case .adam: return "pNInz6obpgDQGcFmaJgB"
        }
    }

    /// The voice after this one, so one button can step through them all.
    var next: NudgeVoiceOption {
        let allVoices = Self.allCases
        let currentIndex = allVoices.firstIndex(of: self) ?? 0
        return allVoices[(currentIndex + 1) % allVoices.count]
    }
}
