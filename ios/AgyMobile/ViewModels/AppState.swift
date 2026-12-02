import Foundation
import SwiftUI

enum ConnectionState: Equatable {
    case disconnected
    case connecting
    case connected(hostname: String, latencyMs: Int)
    case failed(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var profiles: [ServerProfile] = []
    @Published var activeProfileID: UUID?
    @Published var connectionState: ConnectionState = .disconnected
    @Published var models: [ModelInfo] = []
    @Published var projects: [ProjectSummary] = []
    @Published var customizations: CustomizationsResponse?
    @Published var agySettings: AntigravitySettings?
    @Published var quotaResponse: QuotaResponse?
    @Published var isLoadingQuota: Bool = false
    @Published var pinnedConversationIDs: Set<String> = []
    @Published var appearance: AppAppearance = .system
    @Published var showPairingSheet: Bool = false
    @Published var toastMessage: String?
    @Published var selectedTab: Int = 0
    @Published var pendingLaunchDraft: NewChatDraft?

    private let profilesKey = "agymobile.profiles.v1"
    private let activeIDKey = "agymobile.activeProfileID.v1"
    private let pinnedKey = "agymobile.pinnedConversations.v1"
    private let appearanceKey = "agymobile.appearance.v1"

    init() {
        loadPersistedState()
    }

    var activeProfile: ServerProfile? {
        guard let id = activeProfileID else { return profiles.first }
        return profiles.first(where: { $0.id == id }) ?? profiles.first
    }

    var apiClient: AgyAPIClient? {
        guard let profile = activeProfile,
              let token = KeychainStore.load(for: profile.id),
              !token.isEmpty else {
            return nil
        }
        return AgyAPIClient(baseURL: profile.baseURL, token: token)
    }

    func loadPersistedState() {
        if let data = UserDefaults.standard.data(forKey: profilesKey),
           let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data) {
            profiles = decoded
        }
        if let idStr = UserDefaults.standard.string(forKey: activeIDKey),
           let uuid = UUID(uuidString: idStr) {
            activeProfileID = uuid
        } else {
            activeProfileID = profiles.first?.id
        }
        if let pinned = UserDefaults.standard.array(forKey: pinnedKey) as? [String] {
            pinnedConversationIDs = Set(pinned)
        }
        if let rawApp = UserDefaults.standard.string(forKey: appearanceKey),
           let app = AppAppearance(rawValue: rawApp) {
            appearance = app
        }
    }

    func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
        if let id = activeProfileID {
            UserDefaults.standard.set(id.uuidString, forKey: activeIDKey)
        } else {
            UserDefaults.standard.removeObject(forKey: activeIDKey)
        }
    }

    func setAppearance(_ value: AppAppearance) {
        appearance = value
        UserDefaults.standard.set(value.rawValue, forKey: appearanceKey)
    }

    func togglePinned(_ conversationID: String) {
        if pinnedConversationIDs.contains(conversationID) {
            pinnedConversationIDs.remove(conversationID)
        } else {
            pinnedConversationIDs.insert(conversationID)
        }
        UserDefaults.standard.set(Array(pinnedConversationIDs), forKey: pinnedKey)
        AgyTheme.hapticLight()
    }

    func upsertServer(name: String, baseURL: String, token: String, existingID: UUID? = nil) async -> Bool {
        let normalized = ServerProfile.normalizeURL(baseURL)
        let profileID = existingID ?? profiles.first(where: { $0.baseURL == normalized })?.id ?? UUID()

        var profile = profiles.first(where: { $0.id == profileID }) ?? ServerProfile(id: profileID, name: name, baseURL: normalized)
        profile.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Antigravity PC" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.baseURL = normalized

        if let idx = profiles.firstIndex(where: { $0.id == profileID }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        KeychainStore.save(token: token.trimmingCharacters(in: .whitespacesAndNewlines), for: profileID)
        activeProfileID = profileID
        saveProfiles()

        return await verifyConnection()
    }

    func updateActiveProfile(_ mutate: (inout ServerProfile) -> Void) {
        guard let id = activeProfile?.id,
              let idx = profiles.firstIndex(where: { $0.id == id }) else {
            return
        }
        mutate(&profiles[idx])
        saveProfiles()
    }

    func selectProfile(_ id: UUID) async {
        activeProfileID = id
        saveProfiles()
        _ = await verifyConnection()
    }

    func removeProfile(_ id: UUID) {
        profiles.removeAll { $0.id == id }
        KeychainStore.delete(for: id)
        if activeProfileID == id {
            activeProfileID = profiles.first?.id
        }
        saveProfiles()
        if activeProfile == nil {
            connectionState = .disconnected
            models = []
        }
    }

    func handleDeepLink(_ url: URL) async {
        guard let payload = PairingPayload.parse(url.absoluteString) else { return }
        let ok = await upsertServer(name: payload.name, baseURL: payload.url, token: payload.token)
        if ok {
            showToast("Connected to \(payload.name)")
        }
    }

    @discardableResult
    func verifyConnection() async -> Bool {
        guard let client = apiClient else {
            connectionState = .disconnected
            return false
        }
        connectionState = .connecting
        do {
            let (health, ms) = try await client.health()
            let host = health.hostname ?? activeProfile?.name ?? "Bridge"
            connectionState = .connected(hostname: host, latencyMs: ms)
            if let cwd = health.defaultCwd, activeProfile?.defaultCwd.isEmpty == true {
                updateActiveProfile { $0.defaultCwd = cwd }
            }
            if let fetched = try? await client.fetchModels(), !fetched.isEmpty {
                models = fetched
                if activeProfile?.defaultModel.isEmpty == true {
                    updateActiveProfile { $0.defaultModel = fetched[0].id }
                }
            }
            Task { [weak self] in
                await self?.refreshAntigravityMetadata()
            }
            return true
        } catch {
            connectionState = .failed(error.localizedDescription)
            return false
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    func refreshAntigravityMetadata() async {
        guard let client = apiClient else { return }
        async let fetchedSettings = try? client.fetchAntigravitySettings()
        async let fetchedCustom = try? client.fetchCustomizations()
        async let fetchedQuota = try? client.fetchQuota(forceRefresh: false)
        if let s = await fetchedSettings {
            agySettings = s
        }
        if let c = await fetchedCustom {
            customizations = c
        }
        if let q = await fetchedQuota {
            quotaResponse = q
        }
    }

    func refreshQuota(force: Bool = true) async {
        guard let client = apiClient else { return }
        isLoadingQuota = true
        if let q = try? await client.fetchQuota(forceRefresh: force) {
            quotaResponse = q
        }
        isLoadingQuota = false
    }

    func launchChat(draft: NewChatDraft) {
        pendingLaunchDraft = draft
        selectedTab = 0
    }
}
