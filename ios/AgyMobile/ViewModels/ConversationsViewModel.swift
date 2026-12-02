import Foundation

enum ConversationFilter: String, CaseIterable, Identifiable {
    case projects = "Projects"
    case all = "All"
    case active = "Active"
    case pinned = "Pinned"
    case media = "Media"

    var id: String { rawValue }
}

@MainActor
final class ConversationsViewModel: ObservableObject {
    @Published var projects: [ProjectSummary] = []
    @Published var conversations: [ConversationSummary] = []
    @Published var searchText: String = ""
    @Published var filter: ConversationFilter = .projects
    @Published var includeArchived: Bool = false
    @Published var includeSubagents: Bool = false
    @Published var expandedProjectIDs: Set<String> = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?

    private var didSeedExpanded = false

    func filtered(pinnedIDs: Set<String>) -> [ConversationSummary] {
        var result = conversations
        switch filter {
        case .projects, .all:
            break
        case .active:
            result = result.filter { $0.isRunning }
        case .pinned:
            result = result.filter { $0.isPinned || pinnedIDs.contains($0.id) }
        case .media:
            result = result.filter { $0.mediaCount > 0 }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            result = result.filter {
                $0.displayTitle.lowercased().contains(q)
                    || ($0.projectName?.lowercased().contains(q) ?? false)
                    || ($0.preview?.lowercased().contains(q) ?? false)
                    || $0.id.lowercased().contains(q)
            }
        }

        if filter != .active {
            result.sort { lhs, rhs in
                let lp = lhs.isPinned || pinnedIDs.contains(lhs.id)
                let rp = rhs.isPinned || pinnedIDs.contains(rhs.id)
                if lp != rp { return lp }
                if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
                return (lhs.modifiedISO ?? lhs.modifiedAt) > (rhs.modifiedISO ?? rhs.modifiedAt)
            }
        }
        return result
    }

    func conversations(for projectID: String, pinnedIDs: Set<String>) -> [ConversationSummary] {
        filtered(pinnedIDs: pinnedIDs).filter { $0.resolvedProjectID == projectID }
    }

    func visibleProjects(pinnedIDs: Set<String>) -> [ProjectSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            return projects
        }
        let matchingConvProjIDs = Set(filtered(pinnedIDs: pinnedIDs).map(\.resolvedProjectID))
        return projects.filter { proj in
            proj.name.lowercased().contains(q)
                || proj.workspacePaths.contains(where: { $0.lowercased().contains(q) })
                || matchingConvProjIDs.contains(proj.id)
        }
    }

    func isExpanded(_ projectID: String) -> Bool {
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return expandedProjectIDs.contains(projectID)
    }

    func toggleExpanded(_ projectID: String) {
        if expandedProjectIDs.contains(projectID) {
            expandedProjectIDs.remove(projectID)
        } else {
            expandedProjectIDs.insert(projectID)
        }
        AgyTheme.hapticLight()
    }

    func refresh(client: AgyAPIClient?) async {
        guard let client else { return }
        if conversations.isEmpty && projects.isEmpty {
            isLoading = true
        }
        errorMessage = nil
        do {
            let snap = try await client.fetchWorkspace(
                includeArchived: includeArchived,
                includeSubagents: includeSubagents
            )
            projects = snap.projects
            conversations = snap.conversations
            if !didSeedExpanded && !projects.isEmpty {
                expandedProjectIDs = Set(projects.prefix(3).map(\.id))
                didSeedExpanded = true
            }
        } catch {
            // Fallback to flat conversations list if connecting to an older bridge version.
            do {
                conversations = try await client.fetchConversations()
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    func createProject(name: String, workspacePaths: [String], createDir: Bool, client: AgyAPIClient?) async -> ProjectSummary? {
        guard let client else { return nil }
        do {
            let created = try await client.createProject(name: name, workspacePaths: workspacePaths, createDir: createDir)
            expandedProjectIDs.insert(created.id)
            await refresh(client: client)
            AgyTheme.hapticSuccess()
            return created
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func duplicateProject(sourceID: String, name: String, workspacePaths: [String], createDir: Bool, client: AgyAPIClient?) async -> ProjectSummary? {
        guard let client else { return nil }
        do {
            let duplicated = try await client.duplicateProject(sourceID: sourceID, name: name, workspacePaths: workspacePaths, createDir: createDir)
            expandedProjectIDs.insert(duplicated.id)
            await refresh(client: client)
            AgyTheme.hapticSuccess()
            return duplicated
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func deleteProject(projectID: String, client: AgyAPIClient?) async -> Bool {
        guard let client else { return false }
        do {
            try await client.deleteProject(projectID: projectID)
            projects.removeAll { $0.id == projectID }
            AgyTheme.hapticMedium()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func toggleArchived(_ conv: ConversationSummary, client: AgyAPIClient?) async {
        guard let client else { return }
        let next = !conv.isArchived
        do {
            try await client.updateConversationMeta(conversationID: conv.id, archived: next)
            AgyTheme.hapticLight()
            await refresh(client: client)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func togglePinnedServer(_ conv: ConversationSummary, localPinned: Bool, client: AgyAPIClient?) async {
        guard let client else { return }
        let next = !(conv.isPinned || localPinned)
        try? await client.updateConversationMeta(conversationID: conv.id, pinned: next)
        await refresh(client: client)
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
