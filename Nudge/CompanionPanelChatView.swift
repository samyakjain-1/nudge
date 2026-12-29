//
//  CompanionPanelChatView.swift
//  Nudge
//
//  The panel's Chat tab: the conversation so far, including what was said by
//  voice, a field for typing a message, and the list of saved chats. The user's
//  messages sit in grey bubbles and answers are plain text, followed by what they
//  drew. Only an empty chat has handwriting.
//

import SwiftUI

struct CompanionPanelChatView: View {
    @ObservedObject var companionManager: CompanionManager
    /// Owned by the panel, so a half-typed message survives switching tabs.
    @Binding var draftMessage: String

    /// Marks the end of the conversation, so it can be scrolled into view.
    private let conversationEndID = "conversationEnd"
    /// The list takes the place of the conversation and the message field.
    private let conversationHeight: CGFloat = 196

    @State private var isShowingChatList = false

    var body: some View {
        VStack(spacing: 10) {
            chatHeader
            if isShowingChatList {
                SavedChatListView(companionManager: companionManager, onChatOpened: { isShowingChatList = false })
                    .frame(height: conversationHeight + 42)
            } else {
                conversation
                attachments
                messageField
            }
        }
    }

    /// The files that will go with the next message, each with a way to remove it.
    @ViewBuilder
    private var attachments: some View {
        if !companionManager.attachedFiles.isEmpty {
            VStack(spacing: 4) {
                ForEach(companionManager.attachedFiles) { attachedFile in
                    AttachedFileRow(
                        attachedFile: attachedFile,
                        iconColor: companionManager.selectedCursorColor.color,
                        onRemove: { companionManager.removeAttachedFile(attachedFile.id) }
                    )
                }
            }
        }
        if let attachmentErrorMessage = companionManager.attachmentErrorMessage {
            Text(attachmentErrorMessage)
                .font(.system(size: 11))
                .foregroundColor(DS.Colors.destructiveText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var chatHeader: some View {
        HStack(spacing: 8) {
            ChatHeaderButton(
                title: isShowingChatList ? "Back to chat" : companionManager.currentChat.title,
                systemImageName: isShowingChatList ? "chevron.left" : "clock.arrow.circlepath",
                helpText: isShowingChatList ? "Back to the current chat" : "Show past chats",
                action: { isShowingChatList.toggle() }
            )
            Spacer(minLength: 0)
            ChatHeaderButton(
                title: "New chat",
                systemImageName: "square.and.pencil",
                helpText: "Start a new chat. This one stays saved.",
                action: {
                    companionManager.startNewChat()
                    isShowingChatList = false
                }
            )
            .fixedSize()
        }
        .frame(height: 24)
    }

    private var conversation: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(spacing: 10) {
                    if companionManager.conversationHistory.isEmpty && companionManager.pendingUserMessage == nil {
                        emptyChatHint
                    }

                    ForEach(companionManager.conversationHistory) { exchange in
                        sentFileNames(exchange.attachedFileNames ?? [])
                        userBubble(exchange.userTranscript)
                        replyText(exchange.assistantResponse)
                        drawings(of: exchange)
                    }

                    if let pendingUserMessage = companionManager.pendingUserMessage {
                        sentFileNames(companionManager.filesBeingSent.map(\.name))
                        userBubble(pendingUserMessage)

                        if let chatErrorMessage = companionManager.chatErrorMessage {
                            replyText(chatErrorMessage, textColor: DS.Colors.destructiveText)
                        } else {
                            replyText("Thinking…", textColor: DS.Colors.textTertiary)
                        }
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(conversationEndID)
                }
            }
            .frame(height: conversationHeight)
            .onAppear { scrollProxy.scrollTo(conversationEndID, anchor: .bottom) }
            .onChange(of: companionManager.pendingUserMessage) { _, _ in
                scrollProxy.scrollTo(conversationEndID, anchor: .bottom)
            }
            .onChange(of: companionManager.chatErrorMessage) { _, _ in
                scrollProxy.scrollTo(conversationEndID, anchor: .bottom)
            }
        }
    }

    /// The files that went with a message, named above it.
    @ViewBuilder
    private func sentFileNames(_ fileNames: [String]) -> some View {
        ForEach(Array(fileNames.enumerated()), id: \.offset) { _, fileName in
            Label(fileName, systemImage: "paperclip")
                .font(.system(size: 11))
                .foregroundColor(DS.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 44)
                // Close to the message it belongs to
                .padding(.bottom, -4)
        }
    }

    private func userBubble(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundColor(DS.Colors.textPrimary)
            .textSelection(.enabled)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                    .fill(DS.Colors.panelCard)
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 44)
    }

    private func replyText(_ reply: String, textColor: Color = DS.Colors.textPrimary) -> some View {
        Text(reply)
            .font(.system(size: 12))
            .lineSpacing(2)
            .foregroundColor(textColor)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
            .padding(.trailing, 24)
    }

    /// The small sketch and the boards that came with an answer.
    @ViewBuilder
    private func drawings(of exchange: ConversationExchange) -> some View {
        let exchangeDrawings = ExchangeDrawings.of(exchange.drawingBlock)
        if let chatSketchLayout = exchangeDrawings.chatSketchLayout {
            BoardDrawing(
                layout: chatSketchLayout,
                layoutWidth: ExchangeDrawings.chatSketchWidth,
                scale: 1,
                // The chat is always dark
                boardStyle: .chalk
            )
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                    .fill(DS.Colors.boardSurface)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        ForEach(Array(exchangeDrawings.boards.enumerated()), id: \.offset) { _, content in
            ChatBoardCard(content: content) {
                companionManager.showBoardAgain(content)
            }
        }
    }

    /// Shown only while there is nothing in the chat, so the handwriting never
    /// gets in the way of reading.
    private var emptyChatHint: some View {
        let penColor = companionManager.selectedCursorColor.color

        return VStack(spacing: 6) {
            HStack(spacing: 10) {
                NudgeBuddyView(color: penColor, mood: .happy, size: 36)
                Text("hold these two\nand just talk")
                    .font(HandDrawn.font(size: 18))
                    .foregroundColor(DS.Colors.chalkWhite)
                    .multilineTextAlignment(.leading)
            }
            HandDrawnArrow()
                .stroke(penColor, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                .frame(width: 30, height: 24)
            HStack(spacing: 6) {
                KeycapView(keySymbol: "⌃")
                KeycapView(keySymbol: "⌥")
            }
            .padding(.bottom, 8)
            Text("or tap ⌃ twice to type, or drop a file on the notch")
                .font(HandDrawn.font(size: 13))
                .foregroundColor(DS.Colors.textSecondary)
        }
        .padding(.top, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hold control and option and talk, tap control twice to type, or drop a file on the notch.")
    }

    private var messageField: some View {
        let isDraftEmpty = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(spacing: 8) {
            TextField(companionManager.attachedFiles.isEmpty ? "Message" : "Ask about the file…", text: $draftMessage)
                .textFieldStyle(.plain)
                // The panel is always dark, so the placeholder must not follow a light system theme
                .environment(\.colorScheme, .dark)
                .font(.system(size: 12))
                .foregroundColor(DS.Colors.textPrimary)
                .onSubmit(sendDraftMessage)

            Button(action: sendDraftMessage) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 20))
                    .foregroundColor(companionManager.selectedCursorColor.color)
                    .opacity(isDraftEmpty ? 0.35 : 1)
            }
            .buttonStyle(.plain)
            .pointerCursor(isEnabled: !isDraftEmpty)
            .disabled(isDraftEmpty)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(DS.Colors.panelCard)
        )
    }

    private func sendDraftMessage() {
        guard !draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        companionManager.sendTypedMessage(draftMessage)
        draftMessage = ""
    }
}

/// One attached file and the button that removes it.
private struct AttachedFileRow: View {
    let attachedFile: AttachedFile
    let iconColor: Color
    let onRemove: () -> Void

    @State private var isHoveringRemove = false

    private var systemImageName: String {
        switch attachedFile.contents {
        case .picture: return "photo"
        case .pdf: return "doc.richtext"
        case .text: return "doc.text"
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImageName)
                .foregroundColor(iconColor)
            Text(attachedFile.name)
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(isHoveringRemove ? DS.Colors.textPrimary : DS.Colors.textTertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .onHover { isHoveringRemove = $0 }
            .help("Remove this file")
        }
        .font(.system(size: 11))
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                .fill(DS.Colors.panelCard)
        )
    }
}
