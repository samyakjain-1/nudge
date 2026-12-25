//
//  PictureWindows.swift
//  Nudge
//
//  Quick reference pictures, each on a small card in its own window. They stay
//  until closed, and can be dragged.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class PictureWindowManager {
    /// A picture being fetched, so it can be on its way before its card is up.
    struct Lookup {
        let searchWords: String
        let task: Task<WikipediaPicture?, Error>
    }

    private struct OpenCard {
        let panel: FloatingPanel
        let card: PictureCard
        let loadingTask: Task<Void, Never>
    }

    /// Replaced by tests, which have no need to reach Wikipedia.
    var findPicture: (String) async throws -> WikipediaPicture? = { try await WikipediaPictureSearch.find($0) }

    /// The cards on screen, oldest first.
    private var openCards: [OpenCard] = []
    var panels: [FloatingPanel] { openCards.map(\.panel) }
    /// Where the cards themselves are, without the clear space around them.
    var cardFrames: [CGRect] { openCards.map { cardFrame(of: $0.panel) } }

    private let maximumCardCount = 4
    private let cardSize = CGSize(width: 300, height: 252)
    /// Clear space around the card, so its shadow and its entrance are not cut off.
    private let windowMargin: CGFloat = 36
    /// Cards put up together arrive one after another.
    private let secondsBetweenArrivals = 0.14
    /// Where a card stays out of the way when Claude names nothing to keep clear:
    /// to the right of this much of the screen.
    private let shareOfScreenLeftFree: CGFloat = 0.65

    func startLooking(for searchWords: [String]) -> [Lookup] {
        searchWords.map { words in
            let findPicture = findPicture
            return Lookup(searchWords: words, task: Task { try await findPicture(words) })
        }
    }

    /// - Parameters:
    ///   - keptAreas: What Claude asked to keep visible, in AppKit screen coordinates.
    ///   - otherFrames: Other windows of Nudge's, which cards should not cover either.
    func show(
        _ lookups: [Lookup],
        closing titlesToClose: [String],
        on screen: NSScreen,
        keptAreas: [CGRect],
        otherFrames: [CGRect]
    ) {
        for title in titlesToClose.map({ $0.lowercased() }) {
            let matchingCards = openCards.filter { openCard in
                title == "all" || openCard.card.title.lowercased() == title || openCard.card.searchWords.lowercased() == title
            }
            matchingCards.forEach { close($0.panel) }
        }

        // A picture that is already up is not put up twice. One that could not
        // be fetched is tried again
        let newLookups = lookups.filter { lookup in
            guard let sameCard = openCards.first(where: { $0.card.searchWords.lowercased() == lookup.searchWords.lowercased() }) else {
                return true
            }
            if case .failed = sameCard.card.state {
                close(sameCard.panel)
                return true
            }
            sameCard.panel.orderFrontRegardless()
            return false
        }
        guard !newLookups.isEmpty else { return }

        // The oldest make way when there are too many
        while !openCards.isEmpty && openCards.count + newLookups.count > maximumCardCount {
            close(openCards[0].panel)
        }

        var areasToLeaveFree = keptAreas
        if areasToLeaveFree.isEmpty {
            var mainWorkArea = screen.visibleFrame
            mainWorkArea.size.width *= shareOfScreenLeftFree
            areasToLeaveFree = [mainWorkArea]
        }
        let placements = ChalkboardPlacer.placeTogether(
            boards: newLookups.map { _ in [cardSize] },
            screenArea: screen.visibleFrame,
            otherScreenAreas: NSScreen.screens.filter { $0 != screen }.map(\.visibleFrame),
            keptAreas: areasToLeaveFree + otherFrames + cardFrames
        )

        for (index, (lookup, placement)) in zip(newLookups, placements).enumerated() {
            open(lookup, frame: placement.frame, appearDelay: Double(index) * secondsBetweenArrivals)
        }
    }

    func closeAll() {
        panels.forEach(close)
    }

    /// The frames of the cards that any of these points is on.
    func frames(containingAnyOf points: [CGPoint]) -> [CGRect] {
        cardFrames.filter { frame in points.contains { frame.contains($0) } }
    }

    /// The card showing this, by its title or what was looked up.
    func cardFrame(named name: String, isExactOnly: Bool) -> CGRect? {
        let matches = isExactOnly ? GuideText.isSameName : GuideText.isLooselySameName
        return openCards.last { matches($0.card.title, name) || matches($0.card.searchWords, name) }
            .map { cardFrame(of: $0.panel) }
    }

    /// Which pictures are up and where, for the system prompt. Nil when none are.
    func descriptionForClaude(in screenCaptures: [CompanionScreenCapture]) -> String? {
        guard !openCards.isEmpty else { return nil }
        let descriptions = openCards.map { openCard in
            let card = openCard.card
            var description: String
            switch card.state {
            case .searching:
                description = "\(card.searchWords): still loading"
            case .found(_, let title, _):
                description = "\(title): the picture from that wikipedia article, asked for as \"\(card.searchWords)\""
            case .notFound:
                description = "\(card.searchWords): wikipedia had no picture for it"
            case .failed:
                description = "\(card.searchWords): the picture could not be fetched"
            }

            let frame = cardFrame(of: openCard.panel)
            let center = CGPoint(x: frame.midX, y: frame.midY)
            if let captureIndex = screenCaptures.firstIndex(where: { $0.displayFrame.contains(center) }) {
                let capture = screenCaptures[captureIndex]
                let pixelsPerPointAcross = CGFloat(capture.screenshotWidthInPixels) / capture.displayFrame.width
                let pixelsPerPointDown = CGFloat(capture.screenshotHeightInPixels) / capture.displayFrame.height
                let left = Int(((frame.minX - capture.displayFrame.minX) * pixelsPerPointAcross).rounded())
                let right = Int(((frame.maxX - capture.displayFrame.minX) * pixelsPerPointAcross).rounded())
                let top = Int(((capture.displayFrame.maxY - frame.maxY) * pixelsPerPointDown).rounded())
                let bottom = Int(((capture.displayFrame.maxY - frame.minY) * pixelsPerPointDown).rounded())
                description += ", at \(left),\(top) to \(right),\(bottom)"
                    + (screenCaptures.count > 1 ? " on screen\(captureIndex + 1)" : "")
            }
            return description
        }
        return "picture cards that are up, with where they are in screenshot pixels:\n\n" + descriptions.joined(separator: "\n")
    }

    private func open(_ lookup: Lookup, frame: CGRect, appearDelay: Double) {
        let card = PictureCard(searchWords: lookup.searchWords)
        let panel = FloatingPanel.make()
        // The view draws the shadow, so it moves with the card
        panel.hasShadow = false
        panel.onEscape = { [weak self, weak panel] in
            if let panel { self?.close(panel) }
        }

        let cardView = PictureCardView(card: card, appearDelay: appearDelay, onClose: { [weak self, weak panel] in
            if let panel { self?.close(panel) }
        })
        .padding(windowMargin)
        panel.setHostedContent(FloatingPanelHostingView(rootView: AnyView(cardView)))
        panel.setFrame(frame.insetBy(dx: -windowMargin, dy: -windowMargin), display: true)
        panel.orderFrontRegardless()

        let loadingTask = Task {
            do {
                if let picture = try await lookup.task.value, let image = NSImage(data: picture.imageData) {
                    card.state = .found(image, title: picture.title, pageURL: picture.pageURL)
                    NudgeLog.record("picture found")
                } else {
                    card.state = .notFound
                    NudgeLog.record("picture not found")
                }
            } catch WikipediaPictureSearch.SearchError.tooManyRequests {
                card.state = .failed("Wikipedia is busy. Try again in a minute.")
                NudgeLog.record("picture refused: too many requests")
            } catch {
                card.state = .failed("Couldn't reach Wikipedia.")
                NudgeLog.record("picture could not be fetched")
            }
        }
        openCards.append(OpenCard(panel: panel, card: card, loadingTask: loadingTask))
    }

    private func cardFrame(of panel: FloatingPanel) -> CGRect {
        panel.frame.insetBy(dx: windowMargin, dy: windowMargin)
    }

    private func close(_ panel: FloatingPanel) {
        openCards.first { $0.panel === panel }?.loadingTask.cancel()
        panel.orderOut(nil)
        panel.contentView = nil
        openCards.removeAll { $0.panel === panel }
    }
}

@MainActor
final class PictureCard: ObservableObject {
    enum State {
        case searching
        case found(NSImage, title: String, pageURL: URL)
        case notFound
        case failed(String)
    }

    let searchWords: String
    @Published var state: State = .searching

    /// The article's name once it is known.
    var title: String {
        if case .found(_, let title, _) = state { return title }
        return searchWords
    }

    init(searchWords: String) {
        self.searchWords = searchWords
    }
}

private struct PictureCardView: View {
    @ObservedObject var card: PictureCard
    let appearDelay: Double
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var isMotionReduced
    @State private var hasAppeared = false
    @State private var shownDate = Date()

    var body: some View {
        VStack(spacing: 0) {
            header
            picture
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
            footer
        }
        .background(DS.Colors.panelCard)
        .clipShape(RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                .strokeBorder(DS.Colors.borderSubtle, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 12, x: 0, y: 6)
        // Springs up into place, leaning a little until it lands
        .scaleEffect(hasAppeared || isMotionReduced ? 1 : 0.6)
        .rotationEffect(.degrees(hasAppeared || isMotionReduced ? 0 : -6))
        .offset(y: hasAppeared || isMotionReduced ? 0 : 28)
        .opacity(hasAppeared ? 1 : 0)
        .animation(.spring(response: 0.45, dampingFraction: 0.64).delay(appearDelay), value: hasAppeared)
        .onAppear {
            shownDate = Date()
            hasAppeared = true
        }
    }

    /// The photo follows the card in. One that arrives later starts at once.
    private var pictureDelay: Double {
        max(0, appearDelay + 0.18 - Date().timeIntervalSince(shownDate))
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(card.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(false)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(DS.Colors.textSecondary)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .accessibilityLabel("Close picture")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 30)
        .background(WindowDragArea())
    }

    @ViewBuilder
    private var picture: some View {
        switch card.state {
        case .searching:
            SearchingSymbol()
        case .found(let image, let title, let pageURL):
            Button {
                NSWorkspace.shared.open(pageURL)
            } label: {
                RevealedPicture(image: image, delay: pictureDelay)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .help("Open the Wikipedia article")
            .accessibilityLabel("Picture of \(title). Opens the Wikipedia article")
        case .notFound:
            message("No picture on Wikipedia for this.")
        case .failed(let explanation):
            message(explanation)
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(DS.Colors.textSecondary)
            .multilineTextAlignment(.center)
            .padding(16)
    }

    @ViewBuilder
    private var footer: some View {
        HStack {
            if case .found(_, _, let pageURL) = card.state {
                Button {
                    NSWorkspace.shared.open(pageURL)
                } label: {
                    Text("Wikipedia \(Image(systemName: "arrow.up.right"))")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 22)
    }
}

/// A photo that comes into focus as it settles.
private struct RevealedPicture: View {
    let image: NSImage
    let delay: Double

    @Environment(\.accessibilityReduceMotion) private var isMotionReduced
    @State private var isRevealed = false

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .scaleEffect(isRevealed || isMotionReduced ? 1 : 1.14)
            .blur(radius: isRevealed || isMotionReduced ? 0 : 10)
            .opacity(isRevealed ? 1 : 0)
            .clipped()
            .animation(.easeOut(duration: 0.55).delay(delay), value: isRevealed)
            .onAppear { isRevealed = true }
    }
}

/// Breathes while the photo is on its way. Unlike a system spinner it moves
/// with the card as the card arrives.
private struct SearchingSymbol: View {
    @State private var isBright = false

    var body: some View {
        Image(systemName: "photo")
            .font(.system(size: 26))
            .foregroundColor(DS.Colors.textSecondary)
            .opacity(isBright ? 0.9 : 0.25)
            .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: isBright)
            .onAppear { isBright = true }
            .accessibilityLabel("Looking for the picture")
    }
}
