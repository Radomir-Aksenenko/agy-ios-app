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
    @State private var pendingDelete: ConversationSummary?

    var body: some View {
        NavigationStack(path: $navigationPath) {
            VStack(spacing: 0) {
                filterBar

                if viewModel.isLoading && viewModel.conversations.isEmpty {
                    ProgressView("Syncing conversations...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = viewModel.errorMessage, viewModel.conversations.isEmpty {
                    ContentUnavailableView {
                        Label("Unable to Load Chats", systemImage: "wifi.exclamationmark")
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
                } else {
                    let items = viewModel.filtered(pinnedIDs: appState.pinnedConversationIDs)
                    if items.isEmpty {
                        ContentUnavailableView(
                            "No Conversations",
                            systemImage: "bubble.left.and.bubble.right",
                            description: Text(viewModel.searchText.isEmpty ? "Tap the compose button to start a new Antigravity chat." : "No chats match \"\(viewModel.searchText)\".")
                        )
                    } else {
                        List {
                            ForEach(items) { conv in
                                NavigationLink(value: ChatDestination.existing(conv)) {
                                    ConversationRowView(
                                        conversation: conv,
                                        isPinned: appState.pinnedConversationIDs.contains(conv.id)
                                    )
                                }
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        appState.togglePinned(conv.id)
                                    } label: {
                                        Label(
                                            appState.pinnedConversationIDs.contains(conv.id) ? "Unpin" : "Pin",
                                            systemImage: appState.pinnedConversationIDs.contains(conv.id) ? "pin.slash" : "pin"
                                        )
                                    }
                                    .tint(AgyTheme.accent)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingDelete = conv
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                        .refreshable {
                            await viewModel.refresh(client: appState.apiClient)
                        }
                    }
                }
            }
            .navigationTitle("Antigravity")
            .searchable(text: $viewModel.searchText, prompt: "Search conversations")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    connectionPill
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showNewChatSheet = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .fontWeight(.semibold)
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
                        profile: appState.activeProfile,
                        initialPrompt: draft.prompt.isEmpty ? nil : draft.prompt,
                        overrideModel: draft.model,
                        overrideEffort: draft.effort,
                        overrideCwd: draft.cwd,
                        onConversationCreated: { _ in
                            Task { await viewModel.refresh(client: appState.apiClient) }
                        }
                    )
                }
            }
            .sheet(isPresented: $showNewChatSheet) {
                NewChatSheet(profile: appState.activeProfile) { draft in
                    navigationPath.append(.new(draft))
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
            }
        }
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

private struct ConversationRowView: View {
    let conversation: ConversationSummary
    let isPinned: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer()
            }

            HStack(spacing: 10) {
                if !conversation.modifiedAt.isEmpty {
                    Text(conversation.modifiedAt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !conversation.sizeLabel.isEmpty {
                    Text(conversation.sizeLabel)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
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
        .padding(.vertical, 4)
    }
}
