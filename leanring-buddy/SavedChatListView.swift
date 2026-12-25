//
//  SavedChatListView.swift
//  leanring-buddy
//
//  The list of past chats in the Chat tab: click one to go back to it, or
//  delete it.
//

import SwiftUI

struct SavedChatListView: View {
    @ObservedObject var companionManager: CompanionManager
    let onChatOpened: () -> Void

    /// The chat whose delete button was clicked once and waits for a second click.
    @State private var chatIDAwaitingDeletion: UUID?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                if companionManager.savedChats.isEmpty {
                    Text("Your chats will show up here.")
                        .font(.system(size: 12))
                        .foregroundColor(DS.Colors.textTertiary)
                        .padding(.top, 90)
                }

                ForEach(companionManager.savedChats) { savedChat in
                    SavedChatRow(
                        savedChat: savedChat,
                        isCurrentChat: savedChat.id == companionManager.currentChat.id,
                        isAwaitingDeletion: savedChat.id == chatIDAwaitingDeletion,
                        onOpen: {
                            companionManager.openChat(savedChat.id)
                            onChatOpened()
                        },
                        onDelete: {
                            if chatIDAwaitingDeletion == savedChat.id {
                                companionManager.deleteChat(savedChat.id)
                                chatIDAwaitingDeletion = nil
                            } else {
                                chatIDAwaitingDeletion = savedChat.id
                            }
                        },
                        onPointerLeft: {
                            if chatIDAwaitingDeletion == savedChat.id { chatIDAwaitingDeletion = nil }
                        }
                    )
                }
            }
        }
    }
}

private struct SavedChatRow: View {
    let savedChat: SavedChat
    let isCurrentChat: Bool
    let isAwaitingDeletion: Bool
    let onOpen: () -> Void
    let onDelete: () -> Void
    let onPointerLeft: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(savedChat.title)
                        .font(.system(size: 12, weight: isCurrentChat ? .semibold : .regular))
                        .foregroundColor(DS.Colors.textPrimary)
                        .lineLimit(1)
                    Text(detailText)
                        .font(.system(size: 10))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()

            Button(action: onDelete) {
                Group {
                    if isAwaitingDeletion {
                        Text("Delete?")
                            .font(.system(size: 11, weight: .medium))
                    } else {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                    }
                }
                .foregroundColor(isAwaitingDeletion ? DS.Colors.destructiveText : DS.Colors.textSecondary)
                .frame(minWidth: 24, minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .opacity(isHovered ? 1 : 0.4)
            .accessibilityLabel(isAwaitingDeletion ? "Confirm deleting chat" : "Delete chat")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isHovered ? DS.Colors.panelSelectedTab : DS.Colors.panelCard)
        )
        .onHover { isPointerInside in
            isHovered = isPointerInside
            if !isPointerInside { onPointerLeft() }
        }
    }

    private var detailText: String {
        var parts = [isCurrentChat ? "Current chat" : savedChat.lastUsedDate.formatted(.relative(presentation: .named))]
        let boardCount = savedChat.boardBlocks.count
        if boardCount > 0 {
            parts.append(boardCount == 1 ? "1 board" : "\(boardCount) boards")
        }
        return parts.joined(separator: " · ")
    }
}

/// A small button above the conversation, with a background while hovered.
struct ChatHeaderButton: View {
    let title: String
    let systemImageName: String
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImageName)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundColor(isHovered ? DS.Colors.textPrimary : DS.Colors.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(isHovered ? DS.Colors.panelCard : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}
