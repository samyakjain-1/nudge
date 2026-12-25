//
//  SubtitleOverlay.swift
//  leanring-buddy
//
//  Subtitles for spoken replies: a few words at a time along the bottom of the
//  screen, with the word being said highlighted.
//

import AppKit
import Combine
import SwiftUI

/// One spoken word and when the voice starts saying it.
nonisolated struct SubtitleWord: Equatable {
    let text: String
    let startTime: TimeInterval
}

nonisolated enum SubtitleTiming {
    private static let maximumWordsPerLine = 12

    /// Joins the per-character timings ElevenLabs returns into words.
    static func words(characters: [String], startTimes: [Double]) -> [SubtitleWord] {
        var words: [SubtitleWord] = []
        var currentText = ""
        var currentStartTime = 0.0
        for (character, startTime) in zip(characters, startTimes) {
            if character.allSatisfy(\.isWhitespace) {
                if !currentText.isEmpty {
                    words.append(SubtitleWord(text: currentText, startTime: currentStartTime))
                    currentText = ""
                }
            } else {
                if currentText.isEmpty { currentStartTime = startTime }
                currentText += character
            }
        }
        if !currentText.isEmpty {
            words.append(SubtitleWord(text: currentText, startTime: currentStartTime))
        }
        return words
    }

    /// The words shown together: a new line starts after a sentence ends, or
    /// once there are too many to read at a glance.
    static func lines(of words: [SubtitleWord]) -> [[SubtitleWord]] {
        var lines: [[SubtitleWord]] = []
        var currentLine: [SubtitleWord] = []
        for word in words {
            currentLine.append(word)
            let endsSentence = word.text.last.map { ".!?".contains($0) } ?? false
            if endsSentence || currentLine.count == maximumWordsPerLine {
                lines.append(currentLine)
                currentLine = []
            }
        }
        if !currentLine.isEmpty { lines.append(currentLine) }
        return lines
    }
}

/// The looks the Style tile offers.
enum SubtitleStyle: String, CaseIterable, Identifiable {
    case highlighter, underline, lightPill, typewriter, stickyNote, notch

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .highlighter: return "Highlighter"
        case .underline: return "Underline"
        case .lightPill: return "Light pill"
        case .typewriter: return "Typewriter"
        case .stickyNote: return "Sticky note"
        case .notch: return "Notch"
        }
    }
}

@MainActor
final class SubtitleOverlayViewModel: ObservableObject {
    @Published var style = SubtitleStyle.highlighter
    /// The arrow's color, used by the underline style.
    @Published var accentColor = Color.blue
    /// Keeps the notch style's text below the camera housing.
    @Published var notchHeight: CGFloat = 0
    @Published var line: [SubtitleWord] = []
    /// Which word of the line is being said.
    @Published var spokenWordIndex = 0
}

/// A click-through panel that follows the voice's own playback clock.
@MainActor
final class SubtitleOverlayManager {
    private let viewModel = SubtitleOverlayViewModel()
    private var panel: NSPanel?
    private var playbackTimer: Timer?

    private let panelSize = NSSize(width: 760, height: 180)
    private let distanceFromBottom: CGFloat = 24

    /// - Parameter playbackTime: The voice's position, or nil once it has stopped.
    func show(
        words: [SubtitleWord],
        style: SubtitleStyle,
        accentColor: Color,
        playbackTime: @escaping @MainActor () -> TimeInterval?
    ) {
        hide()
        let lines = SubtitleTiming.lines(of: words)
        guard !lines.isEmpty,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }

        let subtitlePanel = panel ?? makePanel()
        panel = subtitlePanel
        viewModel.style = style
        viewModel.accentColor = accentColor
        viewModel.notchHeight = screen.safeAreaInsets.top
        // The notch style hangs from the very top of the screen; the rest sit above the Dock
        subtitlePanel.setFrameOrigin(NSPoint(
            x: screen.frame.midX - panelSize.width / 2,
            y: style == .notch
                ? screen.frame.maxY - panelSize.height
                : screen.visibleFrame.minY + distanceFromBottom
        ))

        update(lines: lines, elapsedTime: 0)
        subtitlePanel.orderFrontRegardless()

        playbackTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let elapsedTime = playbackTime() else {
                    self.hide()
                    return
                }
                self.update(lines: lines, elapsedTime: elapsedTime)
            }
        }
    }

    func hide() {
        playbackTimer?.invalidate()
        playbackTimer = nil
        panel?.orderOut(nil)
        viewModel.line = []
    }

    private func update(lines: [[SubtitleWord]], elapsedTime: TimeInterval) {
        let line = lines.last { $0[0].startTime <= elapsedTime } ?? lines[0]
        let spokenWordIndex = line.lastIndex { $0.startTime <= elapsedTime } ?? 0
        // Publishing unchanged values would redraw thirty times a second
        if viewModel.line != line { viewModel.line = line }
        if viewModel.spokenWordIndex != spokenWordIndex { viewModel.spokenWordIndex = spokenWordIndex }
    }

    private func makePanel() -> NSPanel {
        let subtitlePanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        subtitlePanel.level = .statusBar
        subtitlePanel.isOpaque = false
        subtitlePanel.backgroundColor = .clear
        subtitlePanel.hasShadow = false
        subtitlePanel.ignoresMouseEvents = true
        subtitlePanel.hidesOnDeactivate = false
        subtitlePanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        subtitlePanel.setHostedContent(NSHostingView(rootView: SubtitleView(viewModel: viewModel)))
        return subtitlePanel
    }
}

struct SubtitleView: View {
    @ObservedObject var viewModel: SubtitleOverlayViewModel

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.style != .notch { Spacer(minLength: 0) }
            if !viewModel.line.isEmpty { styledLine }
            if viewModel.style == .notch { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var styledLine: some View {
        let text = Text(highlightedLine)
            .font(lineFont)
            .multilineTextAlignment(.center)

        switch viewModel.style {
        case .highlighter, .underline, .typewriter:
            text
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: DS.CornerRadius.large, style: .continuous)
                        .fill(Color.black.opacity(0.82))
                )
        case .lightPill:
            text
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.white))
                .overlay(Capsule().stroke(Color.black.opacity(0.12), lineWidth: 1))
        case .stickyNote:
            text
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(Rectangle().fill(DS.Colors.chalkYellow))
                .rotationEffect(.degrees(-1.5))
                // Room for the tilted corners
                .padding(.bottom, 12)
        case .notch:
            text
                .padding(.horizontal, 24)
                .padding(.top, viewModel.notchHeight + 8)
                .padding(.bottom, 12)
                .background(
                    UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22, style: .continuous)
                        .fill(Color.black)
                )
        }
    }

    private var lineFont: Font {
        viewModel.style == .stickyNote
            ? .custom("Marker Felt", size: 22)
            : .system(size: 20, weight: .semibold)
    }

    private var textColor: Color {
        switch viewModel.style {
        case .lightPill, .stickyNote: return Color.black.opacity(0.85)
        default: return .white
        }
    }

    /// Every style marks the word being said; they differ in how, and in how
    /// the words still to come look.
    private var highlightedLine: AttributedString {
        var highlightedLine = AttributedString()
        for (index, word) in viewModel.line.enumerated() {
            let isBeingSaid = index == viewModel.spokenWordIndex
            let isStillToCome = index > viewModel.spokenWordIndex
            var attributedWord = AttributedString(word.text)
            attributedWord.foregroundColor = textColor

            switch viewModel.style {
            case .highlighter:
                if isBeingSaid {
                    attributedWord.foregroundColor = Color.black
                    attributedWord.backgroundColor = DS.Colors.chalkYellow
                }
                if isStillToCome { attributedWord.foregroundColor = textColor.opacity(0.45) }
            case .underline:
                if isBeingSaid {
                    attributedWord.underlineStyle = Text.LineStyle(pattern: .solid, color: viewModel.accentColor)
                }
                if isStillToCome { attributedWord.foregroundColor = textColor.opacity(0.45) }
            case .lightPill:
                if isBeingSaid {
                    attributedWord.foregroundColor = Color.white
                    attributedWord.backgroundColor = Color.blue
                }
            case .typewriter:
                if isBeingSaid { attributedWord.foregroundColor = DS.Colors.chalkGreen }
                // Invisible rather than missing, so the box does not resize per word
                if isStillToCome { attributedWord.foregroundColor = Color.clear }
            case .stickyNote:
                if isBeingSaid { attributedWord.backgroundColor = DS.Colors.chalkPink }
            case .notch:
                if isBeingSaid { attributedWord.foregroundColor = DS.Colors.chalkBlue }
                if isStillToCome { attributedWord.foregroundColor = textColor.opacity(0.45) }
            }

            if index > 0 {
                var space = AttributedString(" ")
                space.foregroundColor = textColor
                highlightedLine += space
            }
            highlightedLine += attributedWord
        }
        return highlightedLine
    }
}

/// A miniature of one style for the Settings tab, with the highlight walking
/// through a sample sentence.
struct SubtitleStylePreview: View {
    let style: SubtitleStyle
    let accentColor: Color

    @StateObject private var viewModel = SubtitleOverlayViewModel()

    private static let sampleWords = ["This", "is", "your", "subtitle", "style."]
        .map { SubtitleWord(text: $0, startTime: 0) }
    private let previewScale: CGFloat = 0.7
    private let previewHeight: CGFloat = 60

    var body: some View {
        GeometryReader { geometry in
            SubtitleView(viewModel: viewModel)
                // Laid out at full size and then shrunk, so it keeps its proportions
                .frame(width: geometry.size.width / previewScale, height: previewHeight / previewScale)
                .scaleEffect(previewScale, anchor: .topLeading)
                // The other styles sit at the bottom; lift them off the edge
                .offset(y: style == .notch ? 0 : -8)
        }
        .frame(height: previewHeight)
        // A mid grey stands in for whatever is on screen, so dark and light styles both show
        .background(Color.gray.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous))
        .accessibilityHidden(true)
        // Restarts from the first word whenever another style is picked
        .task(id: style) {
            viewModel.line = Self.sampleWords
            viewModel.spokenWordIndex = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                viewModel.spokenWordIndex = (viewModel.spokenWordIndex + 1) % Self.sampleWords.count
            }
        }
        .onChange(of: style, initial: true) { viewModel.style = style }
        .onChange(of: accentColor, initial: true) { viewModel.accentColor = accentColor }
    }
}
