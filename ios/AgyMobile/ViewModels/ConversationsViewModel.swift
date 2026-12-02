import Foundation

enum ConversationFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case pinned = "Pinned"
    case media = "Media"

    var id: String { rawValue }
}

@MainActor
final class ConversationsViewModel: ObservableObject {
    @Published var conversations: [ConversationSummary] = []
    @Published var searchText: String = ""
    @Published var filter: ConversationFilter = .all
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?

    func filtered(pinnedIDs: Set<String>) -> [ConversationSummary] {
        var result = conversations
        switch filter {
        case .all:
            break
        case .active:
            result = result.filter { $0.isRunning }
        case .pinned:
            result = result.filter { pinnedIDs.contains($0.id) }
        case .media:
            result = result.filter { $0.mediaCount > 0 }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            result = result.filter {
                $0.displayTitle.lowercased().contains(q) || $0.id.lowercased().contains(q)
            }
        }

        // Keep pinned conversations at the top unless filtering strictly by active.
        if filter != .active {
            result.sort { lhs, rhs in
                let lp = pinnedIDs.contains(lhs.id)
                let rp = pinnedIDs.contains(rhs.id)
                if lp != rp { return lp }
                if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
                return lhs.modifiedAt > rhs.modifiedAt
            }
        }
        return result
    }

    func refresh(client: AgyAPIClient?) async {
        guard let client else { return }
        if conversations.isEmpty {
            isLoading = true
        }
        errorMessage = nil
        do {
            conversations = try await client.fetchConversations()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func delete(conversationID: String, client: AgyAPIClient?) async -> Bool {
        guard let client else { return false }
        do {
            try await client.deleteConversation(conversationID: conversationID)
            conversations.removeAll { $0.id == conversationID }
            AgyTheme.hapticMedium()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
