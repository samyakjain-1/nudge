//
//  TrackpadTap.swift
//  Nudge
//
//  A light tap on a Force Touch trackpad.
//

import AppKit

enum TrackpadTap {
    /// Felt when the loading ring fills and something opens. macOS only taps
    /// while a finger is resting on the trackpad, so a mouse user feels nothing.
    static func ringFilled() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
