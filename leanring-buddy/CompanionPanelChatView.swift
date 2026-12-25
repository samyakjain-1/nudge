//
//  CompanionPanelChatView.swift
//  leanring-buddy
//
//  The panel's Chat tab: the conversation so far, including what was said by
//  voice, a field for typing a message, and the list of saved chats.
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
                messageField
            }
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
                VStack(spacing: 8) {
                    if companionManager.conversationHistory.isEmpty && companionManager.pendingUserMessage == nil {
                        Text("Type a message, or hold ⌃ ⌥ and talk. Nudge sees your screen either way.")
                            .font(.system(size: 12))
                            .foregroundColor(DS.Colors.textTertiary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                            .padding(.top, 70)
                    }

                    ForEach(companionManager.conversationHistory) { exchange in
                        userBubble(exchange.userTranscript)
                        replyBubble(exchange.assistantResponse)
                    }

                    if let pendingUserMessage = companionManager.pendingUserMessage {
                        userBubble(pendingUserMessage)

                        if let chatErrorMessage = companionManager.chatErrorMessage {
                            replyBubble(chatErrorMessage, textColor: DS.Colors.destructiveText)
                        } else {
                            replyBubble("Thinking…", textColor: DS.Colors.textTertiary)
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

    private func userBubble(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundColor(companionManager.selectedCursorColor.bubbleTextColor)
            .textSelection(.enabled)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                    .fill(companionManager.selectedCursorColor.color)
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 44)
    }

    private func replyBubble(_ reply: String, textColor: Color = DS.Colors.textPrimary) -> some View {
        Text(reply)
            .font(.system(size: 12))
            .foregroundColor(textColor)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                    .fill(DS.Colors.panelCard)
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 36)
    }

    private var messageField: some View {
        let isDraftEmpty = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(spacing: 8) {
            TextField("Ask Nudge…", text: $draftMessage)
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
