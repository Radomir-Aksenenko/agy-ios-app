import SwiftUI

enum ChatDestination: Hashable {
    case existing(ConversationSummary)
    case new(NewChatDraft)
}

struct ConversationsListView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var viewModel = ConversationsViewModel()

    @State private var navigationPath: [ChatDestination] = []
    @State private var showNewChatSheet = false
    @State private var preselectedProjectForChat: ProjectSummary?
    @State private var showCreateProjectSheet = false
    @State private var projectToDuplicate: ProjectSummary?
    @State private var pendingDelete: ConversationSummary?

    var body: some View {
        NavigationStack(path: $navigationPath) {
            VStack(spacing: 0) {
                filterBar

                if viewModel.isLoading && viewModel.conversations.isEmpty && viewModel.projects.isEmpty {
                    ProgressView("Loading Antigravity workspace...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = viewModel.errorMessage, viewModel.conversations.isEmpty && viewModel.projects.isEmpty {
                    ContentUnavailableView {
                        Label("Unable to Load Workspace", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(err)
                    } actions: {
                        Button("Retry") {
                            Task {
                                _ = await appState.verifyConnection()
                                await viewModel.refresh(client: appState.apiClient)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if viewModel.filter == .projects && !viewModel.projects.isEmpty {
                    projectsGroupedList
                } else {
                    flatConversationsList
                }
            }
            .navigationTitle("Antigravity")
            .searchable(text: $viewModel.searchText, prompt: "Search projects & chats")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    connectionPill
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Show Archived", isOn: $viewModel.includeArchived)
                        Toggle("Show Subagents", isOn: $viewModel.includeSubagents)
                    } label: {
                        Image(systemName: viewModel.includeArchived || viewModel.includeSubagents
                              ? "line.3.horizontal.decrease.circle.fill"
                              : "line.3.horizontal.decrease.circle")
                    }

                    Menu {
                        Button {
                            preselectedProjectForChat = nil
                            showNewChatSheet = true
                        } label: {
                            Label("New Chat", systemImage: "square.and.pencil")
                        }
                        Button {
                            showCreateProjectSheet = true
                        } label: {
                            Label("New Project", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                    }
                }
            }
            .navigationDestination(for: ChatDestination.self) { dest in
                switch dest {
                case .existing(let conv):
                    ChatView(
                        conversation: conv,
                        profile: appState.activeProfile,
                        onConversationCreated: { _ in
                            Task { await viewModel.refresh(client: appState.apiClient) }
                        }
                    )
                case .new(let draft):
                    ChatView(
                        conversation: nil,
                        project: draft.project,
                        profile: appState.activeProfile,
                        initialPrompt: draft.prompt.isEmpty ? nil : draft.prompt,
                        overrideModel: draft.model,
                        overrideAgent: draft.agent,
                        overrideEffort: draft.effort,
                        overrideMode: draft.mode,
                        overrideSandbox: draft.sandbox,
                        overrideSkipPermissions: draft.skipPermissions,
                        overrideCwd: draft.cwd,
                        onConversationCreated: { _ in
                            Task { await viewModel.refresh(client: appState.apiClient) }
                        }
                    )
                }
            }
            .sheet(isPresented: $showNewChatSheet) {
                NewChatSheet(
                    projects: viewModel.projects,
                    preselectedProject: preselectedProjectForChat,
                    profile: appState.activeProfile
                ) { draft in
                    navigationPath.append(.new(draft))
                }
            }
            .sheet(isPresented: $showCreateProjectSheet) {
                ProjectEditorSheet(defaultCwd: appState.activeProfile?.defaultCwd ?? "") { name, paths, createDir in
                    Task {
                        if let created = await viewModel.createProject(name: name, workspacePaths: paths, createDir: createDir, client: appState.apiClient) {
                            appState.showToast("Created project \(created.name)")
                        }
                    }
                }
            }
            .sheet(item: $projectToDuplicate) { src in
                ProjectEditorSheet(sourceProject: src) { name, paths, createDir in
                    Task {
                        if let dup = await viewModel.duplicateProject(sourceID: src.id, name: name, workspacePaths: paths, createDir: createDir, client: appState.apiClient) {
                            appState.showToast("Duplicated as \(dup.name)")
                        }
                    }
                }
            }
            .alert(
                "Delete Conversation?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                presenting: pendingDelete
            ) { conv in
                Button("Delete", role: .destructive) {
                    Task {
                        _ = await viewModel.delete(conversationID: conv.id, client: appState.apiClient)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { conv in
                Text("This permanently removes \"\(conv.displayTitle)\" from your workstation.")
            }
            .task(id: appState.activeProfileID) {
                await viewModel.refresh(client: appState.apiClient)
                appState.projects = viewModel.projects
            }
            .onChange(of: viewModel.projects) { _, newProjects in
                appState.projects = newProjects
            }
            .onChange(of: appState.pendingLaunchDraft) { _, draft in
                if let draft {
                    appState.pendingLaunchDraft = nil
                    navigationPath.append(.new(draft))
                }
            }
            .onChange(of: viewModel.includeArchived) { _, _ in
                Task { await viewModel.refresh(client: appState.apiClient) }
            }
            .onChange(of: viewModel.includeSubagents) { _, _ in
                Task { await viewModel.refresh(client: appState.apiClient) }
            }
        }
    }

    private var projectsGroupedList: some View {
        let visibleProjects = viewModel.visibleProjects(pinnedIDs: appState.pinnedConversationIDs)
        let pinnedConvs = viewModel.filtered(pinnedIDs: appState.pinnedConversationIDs).filter {
            $0.isPinned || appState.pinnedConversationIDs.contains($0.id)
        }

        return Group {
            if visibleProjects.isEmpty {
                ContentUnavailableView(
                    "No Matching Projects",
                    systemImage: "folder",
                    description: Text("Try a different search or create a new project.")
                )
            } else {
                List {
                    if !pinnedConvs.isEmpty && viewModel.searchText.isEmpty {
                        Section {
                            ForEach(pinnedConvs) { conv in
                                conversationLinkRow(conv, showProjectTag: true)
                            }
                        } header: {
                            Label("Pinned", systemImage: "pin.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AgyTheme.accent)
                        }
                    }

                    ForEach(visibleProjects) { project in
                        let projConvs = viewModel.conversations(for: project.id, pinnedIDs: appState.pinnedConversationIDs)
                        let expanded = viewModel.isExpanded(project.id)

                        Section {
                            if expanded {
                                if projConvs.isEmpty {
                                    Button {
                                        startQuickChat(in: project)
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: "plus.bubble")
                                                .foregroundStyle(AgyTheme.accent)
                                            Text("Start first chat in \(project.name)")
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    ForEach(projConvs) { conv in
                                        conversationLinkRow(conv, showProjectTag: false)
                                    }
                                }
                            }
                        } header: {
                            ProjectSectionHeader(
                                project: project,
                                visibleCount: projConvs.count,
                                isExpanded: expanded,
                                onToggle: {
                                    withAnimation(.snappy(duration: 0.2)) {
                                        viewModel.toggleExpanded(project.id)
                                    }
                                },
                                onNewChat: {
                                    startQuickChat(in: project)
                                },
                                onDuplicate: {
                                    projectToDuplicate = project
                                },
                                onDeleteCustom: project.isCustom ? {
                                    Task {
                                        _ = await viewModel.deleteProject(projectID: project.id, client: appState.apiClient)
                                    }
                                } : nil
                            )
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .refreshable {
                    await viewModel.refresh(client: appState.apiClient)
                }
            }
        }
    }

    private var flatConversationsList: some View {
        let items = viewModel.filtered(pinnedIDs: appState.pinnedConversationIDs)
        return Group {
            if items.isEmpty {
                ContentUnavailableView(
                    "No Conversations",
                    systemImage: "bubble.left.and.bubble.right",
                    description: Text(viewModel.searchText.isEmpty ? "Tap + to start a new Antigravity chat." : "No chats match \"\(viewModel.searchText)\".")
                )
            } else {
                List {
                    ForEach(items) { conv in
                        conversationLinkRow(conv, showProjectTag: true)
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await viewModel.refresh(client: appState.apiClient)
                }
            }
        }
    }

    @ViewBuilder
    private func conversationLinkRow(_ conv: ConversationSummary, showProjectTag: Bool) -> some View {
        let isPinned = conv.isPinned || appState.pinnedConversationIDs.contains(conv.id)
        NavigationLink(value: ChatDestination.existing(conv)) {
            ConversationRowView(
                conversation: conv,
                isPinned: isPinned,
                showProjectTag: showProjectTag
            )
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                appState.togglePinned(conv.id)
                Task { await viewModel.togglePinnedServer(conv, localPinned: isPinned, client: appState.apiClient) }
            } label: {
                Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
            }
            .tint(AgyTheme.accent)

            Button {
                let matchedProj = viewModel.projects.first(where: { $0.id == conv.resolvedProjectID })
                startQuickChat(in: matchedProj)
            } label: {
                Label("New in Project", systemImage: "plus.square.on.square")
            }
            .tint(.indigo)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                pendingDelete = conv
            } label: {
                Label("Delete", systemImage: "trash")
            }

            Button {
                Task { await viewModel.toggleArchived(conv, client: appState.apiClient) }
            } label: {
                Label(conv.isArchived ? "Unarchive" : "Archive", systemImage: conv.isArchived ? "tray.and.arrow.up" : "archivebox")
            }
            .tint(.orange)
        }
    }

    private func startQuickChat(in project: ProjectSummary?) {
        let p = appState.activeProfile
        let draft = NewChatDraft(
            project: project,
            prompt: "",
            model: p?.defaultModel ?? "",
            agent: p?.defaultAgent ?? "",
            effort: p?.defaultEffort ?? "",
            mode: p?.defaultMode ?? "auto",
            sandbox: p?.defaultSandbox ?? false,
            skipPermissions: p?.skipPermissions ?? false,
            cwd: project?.primaryWorkspace ?? p?.defaultCwd ?? ""
        )
        navigationPath.append(.new(draft))
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ConversationFilter.allCases) { f in
                    let active = viewModel.filter == f
                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            viewModel.filter = f
                        }
                        AgyTheme.hapticLight()
                    } label: {
                        Text(f.rawValue)
                            .font(.subheadline.weight(active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(active ? AgyTheme.accent : AgyTheme.bgSecondary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var connectionPill: some View {
        Button {
            Task {
                _ = await appState.verifyConnection()
                await viewModel.refresh(client: appState.apiClient)
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(statusLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(AgyTheme.bgSecondary, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var statusColor: Color {
        switch appState.connectionState {
        case .connected: return AgyTheme.success
        case .connecting: return AgyTheme.warning
        case .failed: return AgyTheme.danger
        case .disconnected: return .gray
        }
    }

    private var statusLabel: String {
        switch appState.connectionState {
        case .connected(let host, let ms): return "\(host) · \(ms)ms"
        case .connecting: return "Connecting..."
        case .failed: return "Offline"
        case .disconnected: return "Not Paired"
        }
    }
}

private struct ProjectSectionHeader: View {
    let project: ProjectSummary
    let visibleCount: Int
    let isExpanded: Bool
    let onToggle: () -> Void
    let onNewChat: () -> Void
    let onDuplicate: () -> Void
    let onDeleteCustom: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                HStack(spacing: 7) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)

                    Image(systemName: project.isCustom ? "folder.badge.gearshape" : "folder.fill")
                        .font(.subheadline)
                        .foregroundStyle(AgyTheme.accent)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(project.name)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                                .textCase(nil)
                                .lineLimit(1)
                            if project.runningCount > 0 {
                                Circle()
                                    .fill(AgyTheme.success)
                                    .frame(width: 7, height: 7)
                            }
                        }
                        if let ws = project.primaryWorkspace, !ws.isEmpty {
                            Text(ws)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .textCase(nil)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 4)

                    Text("\(visibleCount)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(AgyTheme.bgSecondary, in: Capsule())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onNewChat) {
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AgyTheme.accent)
                    .padding(6)
                    .background(AgyTheme.accentSoft, in: Circle())
            }
            .buttonStyle(.plain)

            Menu {
                Button(action: onNewChat) {
                    Label("New Chat in Project", systemImage: "square.and.pencil")
                }
                Button(action: onDuplicate) {
                    Label("Duplicate Project", systemImage: "doc.on.doc")
                }
                if let onDeleteCustom {
                    Divider()
                    Button(role: .destructive, action: onDeleteCustom) {
                        Label("Remove Custom Project", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct ConversationRowView: View {
    let conversation: ConversationSummary
    let isPinned: Bool
    let showProjectTag: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption2)
                        .foregroundStyle(AgyTheme.accent)
                }
                if conversation.isRunning {
                    Circle()
                        .fill(AgyTheme.success)
                        .frame(width: 7, height: 7)
                }
                Text(conversation.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(conversation.isArchived ? .secondary : .primary)
                    .lineLimit(2)
                Spacer()
            }

            if let preview = conversation.preview, !preview.isEmpty {
                Text(preview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                if showProjectTag, let pName = conversation.projectName, !pName.isEmpty {
                    PillBadge(text: pName, color: .secondary, icon: "folder")
                }
                if !conversation.modifiedAt.isEmpty {
                    Text(conversation.modifiedAt)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if conversation.isArchived {
                    PillBadge(text: "Archived", color: .orange)
                }
                if conversation.mediaCount > 0 {
                    PillBadge(
                        text: "\(conversation.mediaCount)",
                        color: AgyTheme.accent,
                        icon: "photo.stack"
                    )
                }
                if conversation.isRunning {
                    PillBadge(text: "Running", color: AgyTheme.success)
                }
            }
        }
        .padding(.vertical, 3)
    }
}
