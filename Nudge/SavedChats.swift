//
//  SavedChats.swift
//  Nudge
//
//  Conversations kept between launches, one file each in Application Support.
//  They hold what was said and drawn. Screenshots are never saved.
//

import Foundation

nonisolated struct SavedChat: Identifiable, Equatable, Codable {
    var id = UUID()
    var lastUsedDate = Date()
    var exchanges: [ConversationExchange] = []
    /// The chalkboards that belong to this chat, as Claude wrote them.
    var boardBlocks: [String] = []
    /// The 3D models that belong to this chat. Optional so that chats saved
    /// before there were models can still be read.
    var modelTexts: [String]?

    /// The first thing the user said, on one line.
    var title: String {
        let firstMessage = exchanges.first?.userTranscript ?? ""
        let words = firstMessage.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return "New chat" }
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// Reads and writes the chat files.
nonisolated struct SavedChatStore {
    let folderURL: URL

    static let standard = SavedChatStore(
        folderURL: FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nudge/Chats", isDirectory: true)
    )

    /// All chats, the latest first. A file that can't be read is skipped and left alone.
    func loadChats() -> [SavedChat] {
        let fileURLs = (try? FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)) ?? []
        return fileURLs
            .filter { $0.pathExtension == "json" }
            .compactMap { fileURL in
                guard let fileData = try? Data(contentsOf: fileURL) else { return nil }
                return try? JSONDecoder().decode(SavedChat.self, from: fileData)
            }
            .sorted { $0.lastUsedDate > $1.lastUsedDate }
    }

    func save(_ chat: SavedChat) throws {
        // Conversations are private, so other accounts on this Mac can't open them
        try FileManager.default.createDirectory(
            at: folderURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(chat).write(to: fileURL(for: chat.id), options: .atomic)
    }

    func delete(chatID: UUID) throws {
        try FileManager.default.removeItem(at: fileURL(for: chatID))
    }

    private func fileURL(for chatID: UUID) -> URL {
        folderURL.appendingPathComponent(chatID.uuidString + ".json")
    }
}
