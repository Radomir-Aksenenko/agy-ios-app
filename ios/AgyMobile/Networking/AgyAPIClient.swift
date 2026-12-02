import Foundation

enum APIError: LocalizedError {
    case invalidURL
    case unauthorized
    case serverError(Int, String)
    case decodingError(String)
    case transportError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid server URL."
        case .unauthorized:
            return "Unauthorized — check your Bearer token."
        case .serverError(let code, let msg):
            return msg.isEmpty ? "Server error (\(code))." : msg
        case .decodingError(let msg):
            return "Invalid response: \(msg)"
        case .transportError(let msg):
            return msg
        }
    }
}

struct ChatStreamPayload: Encodable, Sendable {
    let conversationID: String?
    let projectID: String?
    let workspacePaths: [String]
    let newProject: Bool
    let prompt: String
    let model: String?
    let agent: String?
    let effort: String?
    let mode: String?
    let cwd: String?
    let sandbox: Bool
    let skipPermissions: Bool
    let disableSlashCommands: Bool
    let printTimeout: String?
    let attachmentPaths: [String]

    enum CodingKeys: String, CodingKey {
        case prompt, model, agent, effort, mode, cwd, sandbox
        case conversationID = "conversation_id"
        case projectID = "project_id"
        case workspacePaths = "workspace_paths"
        case newProject = "new_project"
        case skipPermissions = "skip_permissions"
        case disableSlashCommands = "disable_slash_commands"
        case printTimeout = "print_timeout"
        case attachmentPaths = "attachment_paths"
    }
}

final class AgyAPIClient: Sendable {
    let baseURL: String
    let token: String
    private let session: URLSession
    private let streamSession: URLSession

    init(baseURL: String, token: String) {
        self.baseURL = ServerProfile.normalizeURL(baseURL)
        self.token = token

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 120
        cfg.waitsForConnectivity = true
        self.session = URLSession(configuration: cfg)

        let sCfg = URLSessionConfiguration.default
        sCfg.timeoutIntervalForRequest = 300
        sCfg.timeoutIntervalForResource = 3600
        self.streamSession = URLSession(configuration: sCfg)
    }

    var authHeaders: [String: String] {
        ["Authorization": "Bearer \(token)"]
    }

    private func makeURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard var comps = URLComponents(string: baseURL + path) else {
            throw APIError.invalidURL
        }
        if !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        guard let url = comps.url else {
            throw APIError.invalidURL
        }
        return url
    }

    private func makeRequest(
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = "application/json"
    ) throws -> URLRequest {
        let url = try makeURL(path: path, queryItems: queryItems)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        req.httpBody = body
        return req
    }

    private func decodeResponse<T: Decodable>(_ data: Data, _ response: URLResponse, as type: T.Type) throws -> T {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 {
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            let errObj = try? JSONDecoder().decode([String: String].self, from: data)
            let rawText = errObj?["error"] ?? String(data: data, encoding: .utf8) ?? ""
            throw APIError.serverError(http.statusCode, Self.cleanServerErrorMessage(rawText, statusCode: http.statusCode))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decodingError(error.localizedDescription)
        }
    }

    private static func cleanServerErrorMessage(_ raw: String, statusCode: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            if statusCode == 502 || statusCode == 503 || statusCode == 521 || statusCode == 522 || statusCode == 530 {
                return "Bridge temporarily unreachable (HTTP \(statusCode)). Check that agy-bridge is running on your PC."
            }
            return "Upstream proxy returned HTTP \(statusCode)."
        }
        return trimmed
    }

    func health() async throws -> (HealthResponse, Int) {
        let start = Date()
        let req = try makeRequest(path: "/api/v1/health", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        let parsed = try decodeResponse(data, resp, as: HealthResponse.self)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        return (parsed, ms)
    }

    func fetchModels() async throws -> [ModelInfo] {
        let req = try makeRequest(path: "/api/v1/models", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: ModelsResponse.self).models
    }

    func fetchQuota(forceRefresh: Bool = false) async throws -> QuotaResponse {
        let items = forceRefresh ? [URLQueryItem(name: "refresh", value: "1")] : []
        let req = try makeRequest(path: "/api/v1/quota", queryItems: items, contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: QuotaResponse.self)
    }

    func fetchAntigravitySettings() async throws -> AntigravitySettings {
        let req = try makeRequest(path: "/api/v1/settings", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: AntigravitySettings.self)
    }

    func updateAntigravitySettings(_ settings: AntigravitySettings) async throws -> AntigravitySettings {
        let body = try JSONEncoder().encode(settings)
        let req = try makeRequest(path: "/api/v1/settings", method: "PUT", body: body)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: AntigravitySettings.self)
    }

    func fetchCustomizations() async throws -> CustomizationsResponse {
        let req = try makeRequest(path: "/api/v1/customizations", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: CustomizationsResponse.self)
    }

    func fetchSkillContent(path: String) async throws -> String {
        let req = try makeRequest(
            path: "/api/v1/skills/content",
            queryItems: [URLQueryItem(name: "path", value: path)],
            contentType: nil
        )
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: SkillContentResponse.self).content
    }

    func saveGlobalRules(_ content: String) async throws {
        let body = try JSONEncoder().encode(["content": content])
        let req = try makeRequest(path: "/api/v1/rules/global", method: "PUT", body: body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 { throw APIError.unauthorized }
        if !(200..<300).contains(http.statusCode) {
            let errObj = try? JSONDecoder().decode([String: String].self, from: data)
            throw APIError.serverError(http.statusCode, errObj?["error"] ?? "Failed to save rules")
        }
    }

    func toggleMCP(name: String, enabled: Bool) async throws {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        let body = try JSONEncoder().encode(["enabled": enabled])
        let req = try makeRequest(path: "/api/v1/mcp/\(encoded)/toggle", method: "POST", body: body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 { throw APIError.unauthorized }
        if !(200..<300).contains(http.statusCode) {
            let errObj = try? JSONDecoder().decode([String: String].self, from: data)
            throw APIError.serverError(http.statusCode, errObj?["error"] ?? "MCP toggle failed")
        }
    }

    func togglePlugin(name: String, enabled: Bool) async throws {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        let body = try JSONEncoder().encode(["enabled": enabled])
        let req = try makeRequest(path: "/api/v1/plugins/\(encoded)/toggle", method: "POST", body: body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 { throw APIError.unauthorized }
        if !(200..<300).contains(http.statusCode) {
            let errObj = try? JSONDecoder().decode([String: String].self, from: data)
            throw APIError.serverError(http.statusCode, errObj?["error"] ?? "Plugin toggle failed")
        }
    }

    func searchConversations(query: String) async throws -> [SearchHit] {
        let req = try makeRequest(
            path: "/api/v1/search",
            queryItems: [URLQueryItem(name: "q", value: query)],
            contentType: nil
        )
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: SearchResponse.self).hits
    }

    func fetchSubagents(conversationID: String) async throws -> [ConversationSummary] {
        let req = try makeRequest(path: "/api/v1/conversations/\(conversationID)/subagents", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: SubagentsResponse.self).subagents
    }

    func compactConversation(conversationID: String) async throws -> String {
        let req = try makeRequest(path: "/api/v1/conversations/\(conversationID)/compact", method: "POST", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: CompactResponse.self).output ?? "Compacted"
    }

    func listWorkspaceFiles(root: String, rel: String = "") async throws -> WorkspaceFilesResponse {
        var items = [URLQueryItem(name: "root", value: root)]
        if !rel.isEmpty { items.append(URLQueryItem(name: "rel", value: rel)) }
        let req = try makeRequest(path: "/api/v1/fs/list", queryItems: items, contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: WorkspaceFilesResponse.self)
    }

    func readWorkspaceFile(root: String, rel: String) async throws -> Data {
        let req = try makeRequest(
            path: "/api/v1/fs/file",
            queryItems: [
                URLQueryItem(name: "root", value: root),
                URLQueryItem(name: "rel", value: rel)
            ],
            contentType: nil
        )
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.serverError(http.statusCode, "Unable to read file")
        }
        return data
    }

    func fetchConversations() async throws -> [ConversationSummary] {
        let req = try makeRequest(path: "/api/v1/conversations", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: ConversationsResponse.self).conversations
    }

    func fetchWorkspace(includeArchived: Bool = false, includeSubagents: Bool = false) async throws -> WorkspaceSnapshot {
        var items: [URLQueryItem] = []
        if includeArchived { items.append(URLQueryItem(name: "include_archived", value: "1")) }
        if includeSubagents { items.append(URLQueryItem(name: "include_subagents", value: "1")) }
        let req = try makeRequest(path: "/api/v1/workspace", queryItems: items, contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: WorkspaceSnapshot.self)
    }

    func createProject(name: String, workspacePaths: [String], createDir: Bool = false) async throws -> ProjectSummary {
        struct Body: Encodable {
            let name: String
            let workspacePaths: [String]
            let createDir: Bool
            enum CodingKeys: String, CodingKey {
                case name
                case workspacePaths = "workspace_paths"
                case createDir = "create_dir"
            }
        }
        let body = try JSONEncoder().encode(Body(name: name, workspacePaths: workspacePaths, createDir: createDir))
        let req = try makeRequest(path: "/api/v1/projects", method: "POST", body: body)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: ProjectResponse.self).project
    }

    func duplicateProject(sourceID: String, name: String, workspacePaths: [String], createDir: Bool = false) async throws -> ProjectSummary {
        struct Body: Encodable {
            let name: String
            let workspacePaths: [String]
            let createDir: Bool
            enum CodingKeys: String, CodingKey {
                case name
                case workspacePaths = "workspace_paths"
                case createDir = "create_dir"
            }
        }
        let encodedID = sourceID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sourceID
        let body = try JSONEncoder().encode(Body(name: name, workspacePaths: workspacePaths, createDir: createDir))
        let req = try makeRequest(path: "/api/v1/projects/\(encodedID)/duplicate", method: "POST", body: body)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: ProjectResponse.self).project
    }

    func deleteProject(projectID: String) async throws {
        let encodedID = projectID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectID
        let req = try makeRequest(path: "/api/v1/projects/\(encodedID)", method: "DELETE", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 { throw APIError.unauthorized }
        if !(200..<300).contains(http.statusCode) {
            let errObj = try? JSONDecoder().decode([String: String].self, from: data)
            throw APIError.serverError(http.statusCode, errObj?["error"] ?? "Delete project failed")
        }
    }

    func updateConversationMeta(
        conversationID: String,
        title: String? = nil,
        pinned: Bool? = nil,
        archived: Bool? = nil
    ) async throws {
        struct Patch: Encodable {
            let title: String?
            let pinned: Bool?
            let archived: Bool?
        }
        let body = try JSONEncoder().encode(Patch(title: title, pinned: pinned, archived: archived))
        let req = try makeRequest(path: "/api/v1/conversations/\(conversationID)/meta", method: "POST", body: body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 { throw APIError.unauthorized }
        if !(200..<300).contains(http.statusCode) {
            let errObj = try? JSONDecoder().decode([String: String].self, from: data)
            throw APIError.serverError(http.statusCode, errObj?["error"] ?? "Update failed")
        }
    }

    func fetchTranscript(conversationID: String) async throws -> TranscriptResponse {
        let req = try makeRequest(path: "/api/v1/conversations/\(conversationID)/messages", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: TranscriptResponse.self)
    }

    func fetchMedia(conversationID: String) async throws -> [MediaItem] {
        let req = try makeRequest(path: "/api/v1/conversations/\(conversationID)/media", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        return try decodeResponse(data, resp, as: MediaListResponse.self).media
    }

    func deleteConversation(conversationID: String) async throws {
        let req = try makeRequest(path: "/api/v1/conversations/\(conversationID)", method: "DELETE", contentType: nil)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 { throw APIError.unauthorized }
        if !(200..<300).contains(http.statusCode) {
            let errObj = try? JSONDecoder().decode([String: String].self, from: data)
            throw APIError.serverError(http.statusCode, errObj?["error"] ?? "Delete failed")
        }
    }

    func cancelRun(runID: String) async throws {
        let req = try makeRequest(path: "/api/v1/runs/\(runID)/cancel", method: "POST", contentType: nil)
        _ = try await session.data(for: req)
    }

    func mediaFileURL(conversationID: String, relativePath: String, download: Bool = false) -> URL? {
        var items = [URLQueryItem(name: "path", value: relativePath)]
        if download {
            items.append(URLQueryItem(name: "download", value: "1"))
        }
        return try? makeURL(path: "/api/v1/conversations/\(conversationID)/media/file", queryItems: items)
    }

    func downloadMediaData(conversationID: String, relativePath: String) async throws -> Data {
        let req = try makeRequest(
            path: "/api/v1/conversations/\(conversationID)/media/file",
            queryItems: [URLQueryItem(name: "path", value: relativePath)],
            contentType: nil
        )
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw APIError.transportError("No HTTP response")
        }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.serverError(http.statusCode, "Download failed")
        }
        return data
    }

    func uploadFile(data: Data, filename: String, mimeType: String, conversationID: String?) async throws -> UploadResponse {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        let cleanName = filename.replacingOccurrences(of: "\"", with: "")
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(cleanName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        let path = conversationID.map { "/api/v1/conversations/\($0)/upload" } ?? "/api/v1/uploads"
        let req = try makeRequest(
            path: path,
            method: "POST",
            body: body,
            contentType: "multipart/form-data; boundary=\(boundary)"
        )
        let (respData, resp) = try await session.data(for: req)
        return try decodeResponse(respData, resp, as: UploadResponse.self)
    }

    func streamChat(payload: ChatStreamPayload) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let body = try JSONEncoder().encode(payload)
                    var req = try makeRequest(path: "/api/v1/chat/stream", method: "POST", body: body)
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")

                    let (bytes, response) = try await streamSession.bytes(for: req)
                    guard let http = response as? HTTPURLResponse else {
                        throw APIError.transportError("No HTTP response")
                    }
                    if http.statusCode == 401 {
                        throw APIError.unauthorized
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var errText = ""
                        for try await line in bytes.lines {
                            errText += line
                            if errText.count > 400 { break }
                        }
                        throw APIError.serverError(http.statusCode, errText)
                    }

                    let decoder = JSONDecoder()
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data: ") else { continue }
                        let jsonStr = String(line.dropFirst(6))
                        if let data = jsonStr.data(using: .utf8),
                           let event = try? decoder.decode(SSEEvent.self, from: data) {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    if Task.isCancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func watchConversation(conversationID: String) -> AsyncStream<Void> {
        AsyncStream { continuation in
            let task = Task {
                guard let req = try? makeRequest(
                    path: "/api/v1/conversations/\(conversationID)/watch",
                    contentType: nil
                ) else {
                    continuation.finish()
                    return
                }
                do {
                    let (bytes, resp) = try await streamSession.bytes(for: req)
                    guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        continuation.finish()
                        return
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if line.hasPrefix("data: ") {
                            continuation.yield(())
                        }
                    }
                } catch {
                    // Watcher disconnects silently when backgrounded or view closes.
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
