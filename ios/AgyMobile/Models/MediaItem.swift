import Foundation

struct MediaItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let relativePath: String
    let kind: String
    let mimeType: String
    let sizeBytes: Int64
    let modifiedAt: String

    var isImage: Bool { kind == "image" }
    var isVideo: Bool { kind == "video" }
    var isAudio: Bool { kind == "audio" }
    var isMarkdown: Bool { kind == "markdown" }
    var isPDF: Bool { kind == "pdf" }
    var isCode: Bool { kind == "code" }

    var iconName: String {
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
        case id, name, kind
        case relativePath = "relative_path"
        case mimeType = "mime_type"
        case sizeBytes = "size_bytes"
        case modifiedAt = "modified_at"
    }
}

struct MediaListResponse: Codable, Sendable {
    let media: [MediaItem]
}

struct UploadResponse: Codable, Identifiable, Hashable, Sendable {
    var id: String { absolutePath }
    let name: String
    let relativePath: String
    let absolutePath: String
    let sizeBytes: Int64
    let kind: String
    let mimeType: String

    enum CodingKeys: String, CodingKey {
        case name, kind
        case relativePath = "relative_path"
        case absolutePath = "absolute_path"
        case sizeBytes = "size_bytes"
        case mimeType = "mime_type"
    }
}

struct SSEEvent: Codable, Sendable {
    let type: String
    let runID: String?
    let conversationID: String?
    let stepIndex: Int?
    let textDelta: String?
    let tool: ToolCallRecord?
    let response: String?
    let status: String?
    let error: String?
    let usage: UsageRecord?
    let durationSeconds: Double?

    enum CodingKeys: String, CodingKey {
        case type, tool, response, status, error, usage
        case runID = "run_id"
        case conversationID = "conversation_id"
        case stepIndex = "step_index"
        case textDelta = "text_delta"
        case durationSeconds = "duration_seconds"
    }
}
