import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var notificationManager: NotificationManager
    @StateObject private var viewModel: ChatViewModel

    @State private var draftText = ""
    @State private var showMediaSheet = false
    @State private var showInspectorSheet = false
    @State private var showDesktopRemoteSheet = false
    @State private var selectedMedia: MediaItem?
    @State private var initialPromptSent = false
    @AppStorage("agymobile.remote.url") private var savedRemoteURL: String = "https://antigravity.google.com/"

    let initialPrompt: String?
    let onConversationCreated: ((String) -> Void)?

    init(
        conversation: ConversationSummary?,
        project: ProjectSummary? = nil,
        profile: ServerProfile?,
        initialPrompt: String? = nil,
        overrideModel: String? = nil,
        overrideAgent: String? = nil,
        overrideEffort: String? = nil,
        overrideMode: String? = nil,
        overrideSandbox: Bool? = nil,
        overrideSkipPermissions: Bool? = nil,
        overrideCwd: String? = nil,
        onConversationCreated: ((String) -> Void)? = nil
    ) {
        let vm = ChatViewModel(conversation: conversation, project: project, profile: profile)
        if let m = overrideModel, !m.isEmpty { vm.selectedModel = m }
        if let a = overrideAgent, !a.isEmpty { vm.selectedAgent = a }
        if let e = overrideEffort { vm.selectedEffort = e }
        if let md = overrideMode, !md.isEmpty { vm.selectedMode = md }
        if let sb = overrideSandbox { vm.sandbox = sb }
        if let sp = overrideSkipPermissions { vm.skipPermissions = sp }
        if let c = overrideCwd, !c.isEmpty { vm.cwd = c }
        _viewModel = StateObject(wrappedValue: vm)
        self.initialPrompt = initialPrompt
        self.onConversationCreated = onConversationCreated
    }

    var body: some View {
        VStack(spacing: 0) {
            if let err = viewModel.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AgyTheme.warning)
                    Text(err)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        viewModel.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(AgyTheme.warning.opacity(0.14))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if viewModel.isLoading && viewModel.messages.isEmpty {
                            ProgressView("Loading transcript...")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 80)
                        } else if viewModel.messages.isEmpty {
                            emptyChatState
                        } else {
                            ForEach(viewModel.messages) { msg in
                                MessageBubbleView(
                                    message: msg,
                                    conversationID: viewModel.conversationID,
                                    apiClient: appState.apiClient
                                ) { item in
                                    selectedMedia = item
                                }
                                .id(msg.id)
                            }
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("BOTTOM_ANCHOR")
                    }
                    .padding(.horizontal, 15)
                    .padding(.top, 14)
                    .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    await viewModel.load(client: appState.apiClient)
                }
                .onChange(of: viewModel.messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                    }
                }
                .onChange(of: viewModel.messages.last?.content.count) { _, _ in
                    if viewModel.isWorking {
                        proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                    }
                }
                .onChange(of: viewModel.messages.last?.toolCalls?.count) { _, _ in
                    if viewModel.isWorking {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                        }
                    }
                }
            }

            if viewModel.isWorking {
                WorkingStatusBar(
                    statusText: viewModel.workingStatus.isEmpty ? "Working..." : viewModel.workingStatus,
                    startedAt: viewModel.workingStartedAt,
                    toolCount: viewModel.activeToolCount
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            ChatComposerView(
                text: $draftText,
                viewModel: viewModel,
                models: appState.models,
                slashCommands: appState.customizations?.slashCommands ?? [],
                agents: appState.customizations?.agents ?? [],
                apiClient: appState.apiClient,
                onOpenFilesPicker: {
                    showInspectorSheet = true
                },
                onSend: {
                    let prompt = draftText
                    draftText = ""
                    viewModel.send(
                        prompt: prompt,
                        client: appState.apiClient,
                        onConversationCreated: onConversationCreated
                    )
                },
                onStop: {
                    viewModel.stopStreaming(client: appState.apiClient)
                }
            )
        }
        .navigationTitle(viewModel.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let convID = viewModel.conversationID {
                    let armed = notificationManager.isArmed(convID)
                    Button {
                        Task {
                            let nowArmed = await notificationManager.toggleArmed(
                                conversationID: convID,
                                title: viewModel.title,
                                client: appState.apiClient
                            )
                            AgyTheme.hapticLight()
                            appState.showToast(nowArmed ? "Alert set for when this chat finishes" : "Completion alert disabled")
                        }
                    } label: {
                        Image(systemName: armed ? "bell.badge.fill" : "bell")
                            .foregroundStyle(armed ? AgyTheme.accent : .primary)
                    }

                    Button {
                        showDesktopRemoteSheet = true
                    } label: {
                        Image(systemName: "globe")
                    }

                    Button {
                        showMediaSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "photo.stack")
                            if !viewModel.media.isEmpty {
                                Text("\(viewModel.media.count)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                            }
                        }
                    }
                }

                Button {
                    showInspectorSheet = true
                } label: {
                    Image(systemName: "sidebar.right")
                }
            }
        }
        .sheet(isPresented: $showDesktopRemoteSheet) {
            NavigationStack {
                RemoteWorkspaceView(onSwitchToNative: { showDesktopRemoteSheet = false })
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Close") { showDesktopRemoteSheet = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showMediaSheet) {
            if let convID = viewModel.conversationID, let client = appState.apiClient {
                ConversationMediaView(
                    conversationID: convID,
                    conversationTitle: viewModel.title,
                    initialMedia: viewModel.media,
                    apiClient: client
                )
            }
        }
        .sheet(isPresented: $showInspectorSheet) {
            if let client = appState.apiClient {
                ChatInspectorSheet(viewModel: viewModel, apiClient: client) { mention in
                    if draftText.isEmpty || draftText.hasSuffix(" ") {
                        draftText += mention + " "
                    } else {
                        draftText += " " + mention + " "
                    }
                }
            }
        }
        .sheet(item: $selectedMedia) { item in
            if let convID = viewModel.conversationID, let client = appState.apiClient {
                MediaDetailView(
                    conversationID: convID,
                    item: item,
                    allMedia: viewModel.media,
                    apiClient: client
                )
            }
        }
        .task {
            await viewModel.load(client: appState.apiClient)
            viewModel.startWatching(client: appState.apiClient)
            if let initial = initialPrompt, !initial.isEmpty, !initialPromptSent {
                initialPromptSent = true
                // If it's a bare slash command ending with space (e.g. "/plan "), prefill composer instead of firing empty command
                if initial.hasPrefix("/") && initial.hasSuffix(" ") && !initial.trimmingCharacters(in: .whitespaces).contains(" ") {
                    draftText = initial
                } else {
                    viewModel.send(
                        prompt: initial,
                        client: appState.apiClient,
                        onConversationCreated: onConversationCreated
                    )
                }
            }
        }
        .onDisappear {
            viewModel.stopWatching()
        }
    }

    private var emptyChatState: some View {
        VStack(spacing: 12) {
            Image(systemName: viewModel.isOrchestratorModel ? "cpu.fill" : "sparkles")
                .font(.system(size: 36))
                .foregroundStyle(viewModel.isOrchestratorModel ? .indigo : AgyTheme.accent)
            Text(viewModel.projectName.map { "Chat in \($0)" } ?? "Start a conversation")
                .font(.headline)
            Text("Type a message, tap / for slash commands & skills, or tap @ to reference project files.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }
}

private struct WorkingStatusBar: View {
    let statusText: String
    let startedAt: Date?
    let toolCount: Int

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .tint(AgyTheme.accent)

            Text(statusText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer()

            if toolCount > 0 {
                Text(toolCount == 1 ? "1 tool" : "\(toolCount) tools")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(AgyTheme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(AgyTheme.accentSoft, in: Capsule())
            }

            if let startedAt {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let secs = max(0, Int(context.date.timeIntervalSince(startedAt)))
                    Text(String(format: "%d:%02d", secs / 60, secs % 60))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AgyTheme.bgSecondary)
        .overlay(alignment: .top) {
            Divider()
        }
    }
}
