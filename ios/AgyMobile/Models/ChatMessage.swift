import Foundation

struct ToolCallRecord: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var summary: String?
    var argsJSON: String?
    var output: String?
    var error: String?
    var status: String

    var isRunning: Bool { status == "running" }
    var isError: Bool { status == "error" }

    enum CodingKeys: String, CodingKey {
        case id, name, summary, output, error, status
        case argsJSON = "args_json"
    }
}

struct UsageRecord: Codable, Hashable, Sendable {
    let inputTokens: Int?
    let outputTokens: Int?
    let thinkingTokens: Int?
    let cacheReadTokens: Int?
    let totalTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case thinkingTokens = "thinking_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case totalTokens = "total_tokens"
    }
}

struct ChatMessage: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let role: String
    var content: String
    var thinking: String?
    var model: String?
    var createdAt: String?
    var toolCalls: [ToolCallRecord]?
    var mediaRefs: [MediaItem]?
    var usage: UsageRecord?
    var stepIndex: Int
    var isStreaming: Bool?

    var isUser: Bool { role == "user" }

    enum CodingKeys: String, CodingKey {
        case id, role, content, thinking, model, usage
        case createdAt = "created_at"
        case toolCalls = "tool_calls"
        case mediaRefs = "media_refs"
        case stepIndex = "step_index"
        case isStreaming = "is_streaming"
    }
}

struct TranscriptResponse: Codable, Sendable {
    let conversationID: String
    let title: String?
    let messages: [ChatMessage]
    let media: [MediaItem]
    let totalSteps: Int
    let updatedAt: String?
    let isRunning: Bool?
    let workingStatus: String?

    enum CodingKeys: String, CodingKey {
        case title, messages, media
        case conversationID = "conversation_id"
        case totalSteps = "total_steps"
        case updatedAt = "updated_at"
        case isRunning = "is_running"
        case workingStatus = "working_status"
    }
}
