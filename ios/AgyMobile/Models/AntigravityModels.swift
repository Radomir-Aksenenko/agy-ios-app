import Foundation

struct SlashCommandInfo: Codable, Identifiable, Hashable, Sendable {
    var id: String { command }
    let command: String
    let title: String
    let description: String
    let category: String
}

struct SkillInfo: Codable, Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let description: String
    let source: String
    let path: String
}

struct MCPServerInfo: Codable, Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let type: String
    var enabled: Bool
    let detail: String
}

struct PluginInfo: Codable, Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    var enabled: Bool
    let version: String?
    let source: String?
    let skills: [String]?
    let rules: [String]?
    let agents: [String]?
    let mcpServers: [String]?
    let hooks: [String]?

    var componentSummary: String {
        var parts: [String] = []
        if let c = skills?.count, c > 0 { parts.append("\(c) skills") }
        if let c = agents?.count, c > 0 { parts.append("\(c) agents") }
        if let c = rules?.count, c > 0 { parts.append("\(c) rules") }
        if let c = mcpServers?.count, c > 0 { parts.append("\(c) MCP") }
        if let c = hooks?.count, c > 0 { parts.append("\(c) hooks") }
        return parts.isEmpty ? "Plugin" : parts.joined(separator: " · ")
    }
}

struct AgentInfo: Codable, Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let description: String?
    let isBuiltIn: Bool

    enum CodingKeys: String, CodingKey {
        case name, description
        case isBuiltIn = "is_builtin"
    }
}

struct CustomizationsResponse: Codable, Sendable {
    var slashCommands: [SlashCommandInfo]
    var skills: [SkillInfo]
    var mcpServers: [MCPServerInfo]
    var plugins: [PluginInfo]
    var agents: [AgentInfo]
    var globalRules: String

    enum CodingKeys: String, CodingKey {
        case skills, plugins, agents
        case slashCommands = "slash_commands"
        case mcpServers = "mcp_servers"
        case globalRules = "global_rules"
    }
}

struct AntigravitySettings: Codable, Equatable, Sendable {
    var model: String
    var effort: String
    var toolPermission: String
    var artifactReviewPolicy: String
    var queuedMessages: String
    var disableSlashCommands: Bool
    var notifications: Bool
    var sandbox: Bool
    var colorScheme: String
    var pickerGrouping: String
    var historySize: Int
    var trustedWorkspaces: [String]
    var permissionAllow: [String]
    var permissionDeny: [String]

    init(
        model: String = "",
        effort: String = "",
        toolPermission: String = "request-review",
        artifactReviewPolicy: String = "asks-for-review",
        queuedMessages: String = "queue",
        disableSlashCommands: Bool = false,
        notifications: Bool = false,
        sandbox: Bool = false,
        colorScheme: String = "dark",
        pickerGrouping: String = "none",
        historySize: Int = 2000,
        trustedWorkspaces: [String] = [],
        permissionAllow: [String] = [],
        permissionDeny: [String] = []
    ) {
        self.model = model
        self.effort = effort
        self.toolPermission = toolPermission
        self.artifactReviewPolicy = artifactReviewPolicy
        self.queuedMessages = queuedMessages
        self.disableSlashCommands = disableSlashCommands
        self.notifications = notifications
        self.sandbox = sandbox
        self.colorScheme = colorScheme
        self.pickerGrouping = pickerGrouping
        self.historySize = historySize
        self.trustedWorkspaces = trustedWorkspaces
        self.permissionAllow = permissionAllow
        self.permissionDeny = permissionDeny
    }
}

struct SearchHit: Codable, Identifiable, Hashable, Sendable {
    var id: String { conversationID }
    let conversationID: String
    let title: String
    let projectName: String
    let snippet: String
    let modifiedAt: String

    enum CodingKeys: String, CodingKey {
        case title, snippet
        case conversationID = "conversation_id"
        case projectName = "project_name"
        case modifiedAt = "modified_at"
    }
}

struct SearchResponse: Codable, Sendable {
    let hits: [SearchHit]
}

struct WorkspaceFileEntry: Codable, Identifiable, Hashable, Sendable {
    var id: String { relativePath }
    let name: String
    let relativePath: String
    let isDir: Bool
    let sizeBytes: Int64
    let kind: String
    let modifiedAt: String

    var iconName: String {
        if isDir { return "folder.fill" }
        switch kind {
        case "image": return "photo.fill"
        case "video": return "film.fill"
        case "audio": return "waveform"
        case "markdown": return "doc.richtext.fill"
        case "pdf": return "doc.text.fill"
        case "code": return "chevron.left.forwardslash.chevron.right"
        default: return "doc.fill"
        }
    }

    enum CodingKeys: String, CodingKey {
        case name, kind
        case relativePath = "relative_path"
        case isDir = "is_dir"
        case sizeBytes = "size_bytes"
        case modifiedAt = "modified_at"
    }
}

struct WorkspaceFilesResponse: Codable, Sendable {
    let root: String
    let rel: String
    let entries: [WorkspaceFileEntry]
}

struct SubagentsResponse: Codable, Sendable {
    let subagents: [ConversationSummary]
}

struct CompactResponse: Codable, Sendable {
    let compacted: String
    let output: String?
}

struct SkillContentResponse: Codable, Sendable {
    let content: String
}

struct GlobalRulesResponse: Codable, Sendable {
    let content: String
    let path: String?
}
