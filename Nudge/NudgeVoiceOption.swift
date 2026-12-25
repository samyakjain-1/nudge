//
//  NudgeVoiceOption.swift
//  Nudge
//
//  The Phonon voices the user can switch between.
//

import Foundation

enum NudgeVoiceOption: String, CaseIterable {
    case harper, zoey

    var displayName: String { rawValue.capitalized }

    /// The voice's name among the model's files.
    var phononVoiceName: String { "en_us_" + displayName }

    /// The voice after this one, so one button can step through them all.
    var next: NudgeVoiceOption {
        let allVoices = Self.allCases
        let currentIndex = allVoices.firstIndex(of: self) ?? 0
        return allVoices[(currentIndex + 1) % allVoices.count]
    }
}
