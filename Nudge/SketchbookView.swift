//
//  SketchbookView.swift
//  Nudge
//
//  Every board Nudge has drawn: the panel's Sketchbook tab, the small pictures of
//  boards it shows, and what an answer drew as it appears in the chat.
//
//  Nothing is stored for this. The boards are read back from the blocks Claude
//  wrote, which the saved chats already keep.
//

import SwiftUI

/// One board somewhere in the saved chats.
struct SketchbookPage: Identifiable {
    let id: String
    let content: ChalkboardContent
    let lastUsedDate: Date

    var title: String { content.title ?? "Untitled" }

    /// The boards of every chat, the latest first. A board that was sent again
    /// with the same title is a new version, and only the newest is listed.
    @MainActor
    static func pages(in savedChats: [SavedChat]) -> [SketchbookPage] {
        savedChats.flatMap { savedChat in
            var titlesSeen = Set<String>()
            var chatPages: [SketchbookPage] = []
            for exchange in savedChat.exchanges.reversed() {
                for (boardIndex, content) in ExchangeDrawings.of(exchange.drawingBlock).boards.enumerated().reversed() {
                    let title = content.title?.lowercased() ?? "\(exchange.id)"
                    guard titlesSeen.insert(title).inserted else { continue }
                    chatPages.append(SketchbookPage(
                        id: "\(exchange.id)-\(boardIndex)",
                        content: content,
                        lastUsedDate: savedChat.lastUsedDate
                    ))
                }
            }
            return chatPages
        }
    }
}

/// What one answer drew that the chat shows. Reading it back takes some work and
/// the chat is redrawn often, so each block is only read once.
@MainActor
struct ExchangeDrawings {
    let boards: [ChalkboardContent]
    /// The small sketch that belongs in the chat itself.
    let chatSketchLayout: ChalkboardLayout?

    static let chatSketchWidth: CGFloat = 270

    private static var drawingsByBlock: [String: ExchangeDrawings] = [:]

    static func of(_ drawingBlock: String?) -> ExchangeDrawings {
        guard let drawingBlock else { return ExchangeDrawings(boards: [], chatSketchLayout: nil) }
        if let drawings = drawingsByBlock[drawingBlock] { return drawings }

        let drawingReply = DrawingReply(fullReplyText: drawingBlock)
        let drawings = ExchangeDrawings(
            // A block that only closes boards has nothing to show
            boards: drawingReply.chalkboardContents.filter { !$0.sections.isEmpty },
            chatSketchLayout: drawingReply.chatSketch.map { ChalkboardLayout(content: $0, width: chatSketchWidth) }
        )
        drawingsByBlock[drawingBlock] = drawings
        return drawings
    }
}

/// A board's strokes and writing, finished, scaled to fit a space.
struct BoardDrawing: View {
    let layout: ChalkboardLayout
    let layoutWidth: CGFloat
    let scale: CGFloat
    let boardStyle: BoardStyle

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(layout.elements.enumerated()), id: \.offset) { elementIndex, element in
                if let tint = layout.tintsByElementIndex[elementIndex] {
                    RoundedRectangle(cornerRadius: DS.CornerRadius.small)
                        .fill(boardStyle.color(for: tint.chalkColor).opacity(0.18))
                        .frame(width: tint.frame.width, height: tint.frame.height)
                        .offset(x: tint.frame.minX, y: tint.frame.minY)
                }
                switch element {
                case .stroke(let path, let chalkColor, let lineWidth):
                    path.stroke(
                        boardStyle.color(for: chalkColor),
                        // Kept thick enough to still be seen when shrunk
                        style: StrokeStyle(lineWidth: max(lineWidth, 0.9 / scale), lineCap: .round, lineJoin: .round)
                    )
                case .writing(let text, let frame, let fontSize, let chalkColor, let alignment):
                    Text(text)
                        .font(HandDrawn.font(size: fontSize))
                        .foregroundColor(boardStyle.color(for: chalkColor))
                        .multilineTextAlignment(alignment)
                        .frame(width: frame.width, height: frame.height, alignment: alignment == .leading ? .topLeading : .top)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
        .frame(width: layoutWidth, height: layout.height, alignment: .topLeading)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: layoutWidth * scale, height: layout.height * scale, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

/// A small picture of a board in its frame.
struct BoardThumbnail: View {
    let content: ChalkboardContent
    let size: CGSize

    @AppStorage(BoardStyle.storageKey) private var boardStyle: BoardStyle = .chalk
    @State private var layout: ChalkboardLayout?

    private let margin: CGFloat = 7

    private var layoutWidth: CGFloat {
        ChalkboardLayout.preferredBoardWidth(for: content) - 68
    }

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 6, style: .continuous)
        ZStack {
            outline.fill(boardStyle.surfaceColor)
            if let layout, layout.height > 0 {
                BoardDrawing(
                    layout: layout,
                    layoutWidth: layoutWidth,
                    scale: min((size.width - margin * 2) / layoutWidth, (size.height - margin * 2) / layout.height),
                    boardStyle: boardStyle
                )
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(outline)
        .overlay(outline.strokeBorder(boardStyle.frameColor, lineWidth: boardStyle == .chalk ? 3 : 2))
        .onAppear {
            if layout == nil {
                layout = ChalkboardLayout(content: content, width: layoutWidth)
            }
        }
    }
}

/// The panel's Sketchbook tab: this week's boards, and the earlier ones behind
/// one line.
struct SketchbookView: View {
    @ObservedObject var companionManager: CompanionManager

    @State private var isShowingEarlierPages = false

    private let height: CGFloat = 272

    var body: some View {
        let pages = SketchbookPage.pages(in: companionManager.savedChats)
        let oneWeekAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        let recentPages = pages.filter { $0.lastUsedDate >= oneWeekAgo }
        let earlierPages = pages.filter { $0.lastUsedDate < oneWeekAgo }

        Group {
            if pages.isEmpty {
                emptyPage
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !recentPages.isEmpty {
                            sectionTitle("This week")
                            grid(recentPages)
                        }

                        if !earlierPages.isEmpty {
                            if !recentPages.isEmpty {
                                Rectangle()
                                    .fill(Color.white.opacity(0.1))
                                    .frame(height: 1)
                            }
                            // With nothing recent there is no reason to hide them
                            if recentPages.isEmpty {
                                sectionTitle("Earlier")
                                grid(earlierPages)
                            } else {
                                earlierButton(pageCount: earlierPages.count)
                                if isShowingEarlierPages {
                                    grid(earlierPages)
                                }
                            }
                        }

                        Text("click a page to put it back up")
                            .font(HandDrawn.font(size: 13))
                            .foregroundColor(DS.Colors.textSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(height: height)
    }

    private var emptyPage: some View {
        VStack(spacing: 10) {
            NudgeBuddyView(color: companionManager.selectedCursorColor.color, mood: .happy, size: 44)
            Text("boards I draw for you\nend up here")
                .font(HandDrawn.font(size: 17))
                .foregroundColor(DS.Colors.chalkWhite)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(DS.Colors.textSecondary)
    }

    private func earlierButton(pageCount: Int) -> some View {
        Button(action: { isShowingEarlierPages.toggle() }) {
            HStack {
                sectionTitle("Earlier")
                Spacer()
                Text("\(pageCount) more \(isShowingEarlierPages ? "⌄" : "›")")
                    .font(.system(size: 12))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private func grid(_ pages: [SketchbookPage]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 12) {
            ForEach(pages) { page in
                SketchbookPageButton(page: page) {
                    companionManager.showBoardAgain(page.content)
                }
            }
        }
    }
}

private struct SketchbookPageButton: View {
    let page: SketchbookPage
    let onClick: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onClick) {
            VStack(spacing: 4) {
                BoardThumbnail(content: page.content, size: CGSize(width: 146, height: 92))
                    .scaleEffect(isHovering ? 1.04 : 1)
                Text(page.title)
                    .font(HandDrawn.font(size: 13))
                    .foregroundColor(isHovering ? DS.Colors.textPrimary : DS.Colors.chalkWhite)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .accessibilityLabel("Put up the board \(page.title)")
    }
}

/// A board an answer drew, under that answer in the chat.
struct ChatBoardCard: View {
    let content: ChalkboardContent
    let onOpen: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                BoardThumbnail(content: content, size: CGSize(width: 62, height: 42))
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.title ?? "Untitled")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(DS.Colors.textPrimary)
                        .lineLimit(1)
                    Text("chalkboard")
                        .font(.system(size: 11))
                        .foregroundColor(DS.Colors.textTertiary)
                }
                Spacer(minLength: 0)
                Text("open ↗")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(isHovering ? DS.Colors.textPrimary : DS.Colors.textSecondary)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                    .fill(isHovering ? DS.Colors.panelSelectedTab : DS.Colors.panelCard)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovering = $0 }
        .accessibilityLabel("Put up the board \(content.title ?? "Untitled")")
    }
}
