import Foundation

struct ServerProfile: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var baseURL: String
    var defaultModel: String
    var defaultEffort: String
    var defaultMode: String
    var defaultCwd: String
    var skipPermissions: Bool

    init(
        id: UUID = UUID(),
        name: String = "My PC",
        baseURL: String,
        defaultModel: String = "",
        defaultEffort: String = "high",
        defaultMode: String = "auto",
        defaultCwd: String = "",
        skipPermissions: Bool = false
    ) {
        self.id = id
        self.name = name
        self.baseURL = Self.normalizeURL(baseURL)
        self.defaultModel = defaultModel
        self.defaultEffort = defaultEffort
        self.defaultMode = defaultMode
        self.defaultCwd = defaultCwd
        self.skipPermissions = skipPermissions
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
}

struct ModelsResponse: Codable, Sendable {
    let models: [ModelInfo]
}
