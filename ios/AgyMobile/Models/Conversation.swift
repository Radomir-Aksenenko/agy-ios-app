import Foundation

struct ProjectSummary: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let workspacePaths: [String]
    let conversationCount: Int
    let archivedCount: Int
    let runningCount: Int
    let mediaCount: Int
    let lastModifiedAt: String
    let isCustom: Bool
    let sourceProjectID: String?

    var primaryWorkspace: String? {
        workspacePaths.first
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case workspacePaths = "workspace_paths"
        case conversationCount = "conversation_count"
        case archivedCount = "archived_count"
        case runningCount = "running_count"
        case mediaCount = "media_count"
        case lastModifiedAt = "last_modified_at"
        case isCustom = "is_custom"
        case sourceProjectID = "source_project_id"
    }
}

struct ConversationSummary: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let preview: String?
    let sizeLabel: String
    let modifiedAt: String
    let modifiedISO: String?
    let status: String
    let mediaCount: Int
    let hasBrain: Bool
    let projectID: String?
    let projectName: String?
    let workspacePaths: [String]?
    let parentConversationID: String?
    let isSubagent: Bool?
    let archived: Bool?
    let pinned: Bool?
    let starred: Bool?
    let groupID: String?

    var isRunning: Bool {
        status.lowercased() == "running"
    }

    var isArchived: Bool {
        archived == true
    }

    var isPinned: Bool {
        pinned == true
    }

    var resolvedProjectID: String {
        let p = projectID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return p.isEmpty ? "outside-of-project" : p
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Conversation" : trimmed
    }

    enum CodingKeys: String, CodingKey {
        case id, title, preview, status, archived, pinned, starred
        case sizeLabel = "size_label"
        case modifiedAt = "modified_at"
        case modifiedISO = "modified_iso"
        case mediaCount = "media_count"
        case hasBrain = "has_brain"
        case projectID = "project_id"
        case projectName = "project_name"
        case workspacePaths = "workspace_paths"
        case parentConversationID = "parent_conversation_id"
        case isSubagent = "is_subagent"
        case groupID = "group_id"
    }
}

struct ConversationsResponse: Codable, Sendable {
    let conversations: [ConversationSummary]
}

struct WorkspaceSnapshot: Codable, Sendable {
    let projects: [ProjectSummary]
    let conversations: [ConversationSummary]
}

struct ProjectResponse: Codable, Sendable {
    let project: ProjectSummary
}
