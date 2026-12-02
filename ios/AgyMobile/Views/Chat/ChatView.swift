import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var viewModel: ChatViewModel

    @State private var draftText = ""
    @State private var showMediaSheet = false
    @State private var selectedMedia: MediaItem?
    @State private var initialPromptSent = false

    let initialPrompt: String?
    let onConversationCreated: ((String) -> Void)?

    init(
        conversation: ConversationSummary?,
        project: ProjectSummary? = nil,
        profile: ServerProfile?,
        initialPrompt: String? = nil,
        overrideModel: String? = nil,
        overrideEffort: String? = nil,
        overrideCwd: String? = nil,
        onConversationCreated: ((String) -> Void)? = nil
    ) {
        let vm = ChatViewModel(conversation: conversation, project: project, profile: profile)
        if let m = overrideModel, !m.isEmpty { vm.selectedModel = m }
        if let e = overrideEffort { vm.selectedEffort = e }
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
                    if viewModel.isStreaming {
                        proxy.scrollTo("BOTTOM_ANCHOR", anchor: .bottom)
                    }
                }
            }

            ChatComposerView(
                text: $draftText,
                viewModel: viewModel,
                models: appState.models,
                apiClient: appState.apiClient,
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
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if viewModel.conversationID != nil {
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
                viewModel.send(
                    prompt: initial,
                    client: appState.apiClient,
                    onConversationCreated: onConversationCreated
                )
            }
        }
        .onDisappear {
            viewModel.stopWatching()
        }
    }

    private var emptyChatState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 36))
                .foregroundStyle(AgyTheme.accent)
            Text("Start a conversation")
                .font(.headline)
            Text("Messages run directly on your Antigravity workstation with full access to tools, files, and media.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }
}
