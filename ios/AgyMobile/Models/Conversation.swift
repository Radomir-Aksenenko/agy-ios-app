import Foundation

struct ConversationSummary: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let sizeLabel: String
    let modifiedAt: String
    let status: String
    let mediaCount: Int
    let hasBrain: Bool

    var isRunning: Bool {
        status.lowercased() == "running"
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Conversation" : trimmed
    }

    enum CodingKeys: String, CodingKey {
        case id, title, status
        case sizeLabel = "size_label"
        case modifiedAt = "modified_at"
        case mediaCount = "media_count"
        case hasBrain = "has_brain"
    }
}

struct ConversationsResponse: Codable, Sendable {
    let conversations: [ConversationSummary]
}
