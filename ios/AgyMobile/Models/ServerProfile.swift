import Foundation

struct ServerProfile: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var baseURL: String
    var defaultModel: String
    var defaultAgent: String
    var defaultEffort: String
    var defaultMode: String
    var defaultCwd: String
    var defaultSandbox: Bool
    var skipPermissions: Bool
    var disableSlashCommands: Bool
    var printTimeout: String

    init(
        id: UUID = UUID(),
        name: String = "My PC",
        baseURL: String,
        defaultModel: String = "",
        defaultAgent: String = "",
        defaultEffort: String = "",
        defaultMode: String = "auto",
        defaultCwd: String = "",
        defaultSandbox: Bool = false,
        skipPermissions: Bool = false,
        disableSlashCommands: Bool = false,
        printTimeout: String = "0s"
    ) {
        self.id = id
        self.name = name
        self.baseURL = Self.normalizeURL(baseURL)
        self.defaultModel = defaultModel
        self.defaultAgent = defaultAgent
        self.defaultEffort = defaultEffort
        self.defaultMode = defaultMode
        self.defaultCwd = defaultCwd
        self.defaultSandbox = defaultSandbox
        self.skipPermissions = skipPermissions
        self.disableSlashCommands = disableSlashCommands
        self.printTimeout = printTimeout
    }

    enum CodingKeys: String, CodingKey {
        case id, name, baseURL, defaultModel, defaultAgent, defaultEffort, defaultMode
        case defaultCwd, defaultSandbox, skipPermissions, disableSlashCommands, printTimeout
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        baseURL = try c.decode(String.self, forKey: .baseURL)
        defaultModel = try c.decodeIfPresent(String.self, forKey: .defaultModel) ?? ""
        defaultAgent = try c.decodeIfPresent(String.self, forKey: .defaultAgent) ?? ""
        defaultEffort = try c.decodeIfPresent(String.self, forKey: .defaultEffort) ?? ""
        defaultMode = try c.decodeIfPresent(String.self, forKey: .defaultMode) ?? "auto"
        defaultCwd = try c.decodeIfPresent(String.self, forKey: .defaultCwd) ?? ""
        defaultSandbox = try c.decodeIfPresent(Bool.self, forKey: .defaultSandbox) ?? false
        skipPermissions = try c.decodeIfPresent(Bool.self, forKey: .skipPermissions) ?? false
        disableSlashCommands = try c.decodeIfPresent(Bool.self, forKey: .disableSlashCommands) ?? false
        printTimeout = try c.decodeIfPresent(String.self, forKey: .printTimeout) ?? "0s"
    }

    static func normalizeURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if !trimmed.isEmpty && !trimmed.contains("://") {
            trimmed = "http://" + trimmed
        }
        return trimmed
    }
}

struct PairingPayload: Sendable {
    let url: String
    let token: String
    let name: String

    static func parse(_ raw: String) -> PairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed),
              comps.scheme?.lowercased() == "agybridge",
              let items = comps.queryItems else {
            return nil
        }
        let map = Dictionary(uniqueKeysWithValues: items.compactMap { item -> (String, String)? in
            guard let v = item.value else { return nil }
            return (item.name, v)
        })
        guard let url = map["url"], !url.isEmpty,
              let token = map["token"], !token.isEmpty else {
            return nil
        }
        let name = map["name"]?.isEmpty == false ? map["name"]! : "Antigravity PC"
        return PairingPayload(url: ServerProfile.normalizeURL(url), token: token, name: name)
    }
}

struct HealthResponse: Codable, Sendable {
    let status: String
    let version: String?
    let hostname: String?
    let agyAvailable: Bool?
    let defaultCwd: String?
    let publicURL: String?

    enum CodingKeys: String, CodingKey {
        case status, version, hostname
        case agyAvailable = "agy_available"
        case defaultCwd = "default_cwd"
        case publicURL = "public_url"
    }
}

struct ModelInfo: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String

    var isOrchestrator: Bool {
        id.lowercased().contains("orchestrator") || name.lowercased().contains("orchestrator")
    }
}

struct ModelsResponse: Codable, Sendable {
    let models: [ModelInfo]
}
