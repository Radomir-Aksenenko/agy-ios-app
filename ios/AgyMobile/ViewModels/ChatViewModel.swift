import Foundation

@MainActor
final class ChatViewModel: ObservableObject {
    @Published var conversationID: String?
    @Published var title: String
    @Published var messages: [ChatMessage] = []
    @Published var media: [MediaItem] = []
    @Published var subagents: [ConversationSummary] = []
    @Published var isLoading: Bool = false
    @Published var isStreaming: Bool = false
    @Published var isRemoteRunning: Bool = false
    @Published var workingStatus: String = ""
    @Published var workingStartedAt: Date?
    @Published var isUploading: Bool = false
    @Published var activeRunID: String?
    @Published var pendingAttachments: [UploadResponse] = []
    @Published var errorMessage: String?

    @Published var selectedModel: String = ""
    @Published var selectedAgent: String = ""
    @Published var selectedEffort: String = ""
    @Published var selectedMode: String = "auto"
    @Published var sandbox: Bool = false
    @Published var skipPermissions: Bool = false
    @Published var disableSlashCommands: Bool = false
    @Published var printTimeout: String = "0s"
    @Published var cwd: String = ""
    @Published var projectID: String?
    @Published var projectName: String?
    @Published var workspacePaths: [String] = []

    private var streamTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?

    var isWorking: Bool {
        isStreaming || isRemoteRunning
    }

    var activeToolCount: Int {
        messages.last?.toolCalls?.count ?? 0
    }

    init(conversation: ConversationSummary?, project: ProjectSummary? = nil, profile: ServerProfile?) {
        self.conversationID = conversation?.id
        self.title = conversation?.displayTitle ?? (project.map { "New · \($0.name)" } ?? "New Chat")
        self.selectedModel = profile?.defaultModel ?? ""
        self.selectedAgent = profile?.defaultAgent ?? ""
        self.selectedEffort = profile?.defaultEffort ?? ""
        self.selectedMode = profile?.defaultMode ?? "auto"
        self.sandbox = profile?.defaultSandbox ?? false
        self.skipPermissions = profile?.skipPermissions ?? false
        self.disableSlashCommands = profile?.disableSlashCommands ?? false
        self.printTimeout = profile?.printTimeout ?? "0s"
        self.projectID = conversation?.projectID ?? project?.id
        self.projectName = conversation?.projectName ?? project?.name
        self.workspacePaths = conversation?.workspacePaths ?? project?.workspacePaths ?? []
        self.cwd = project?.primaryWorkspace ?? conversation?.workspacePaths?.first ?? profile?.defaultCwd ?? ""
    }

    deinit {
        streamTask?.cancel()
        watchTask?.cancel()
        pollTask?.cancel()
    }

    var isOrchestratorModel: Bool {
        selectedModel.lowercased().contains("orchestrator")
    }

    var totalTokenUsage: (input: Int, output: Int, cache: Int) {
        var input = 0
        var output = 0
        var cache = 0
        for msg in messages {
            input += msg.usage?.inputTokens ?? 0
            output += msg.usage?.outputTokens ?? 0
            cache += msg.usage?.cacheReadTokens ?? 0
        }
        return (input, output, cache)
    }

    func load(client: AgyAPIClient?) async {
        guard let client, let convID = conversationID else { return }
        if messages.isEmpty { isLoading = true }
        errorMessage = nil
        do {
            let wasRemoteRunning = isRemoteRunning
            let tr = try await client.fetchTranscript(conversationID: convID)
            messages = tr.messages
            media = tr.media
            let remoteActive = tr.isRunning == true
            isRemoteRunning = remoteActive
            if !isStreaming {
                if remoteActive {
                    workingStatus = (tr.workingStatus?.isEmpty == false) ? tr.workingStatus! : "Working..."
                    if workingStartedAt == nil { workingStartedAt = Date() }
                } else {
                    if wasRemoteRunning && (NotificationManager.shared.notificationsEnabled || NotificationManager.shared.isArmed(convID)) {
                        let reply = tr.messages.last(where: { !$0.isUser })?.content ?? "Task completed."
                        Task {
                            await NotificationManager.shared.notifyCompletion(
                                conversationID: convID,
                                title: self.title,
                                preview: reply,
                                isError: false
                            )
                            NotificationManager.shared.disarm(conversationID: convID)
                        }
                    }
                    workingStatus = ""
                    workingStartedAt = nil
                }
            }
            if let t = tr.title, !t.isEmpty, title == "New Chat" || title == "Untitled Conversation" {
                title = t
            }
            if let subs = try? await client.fetchSubagents(conversationID: convID) {
                subagents = subs
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func startWatching(client: AgyAPIClient?) {
        watchTask?.cancel()
        pollTask?.cancel()
        guard let client, let convID = conversationID else { return }
        watchTask = Task { [weak self] in
            for await _ in client.watchConversation(conversationID: convID) {
                guard let self, !Task.isCancelled else { break }
                if !self.isStreaming {
                    await self.load(client: client)
                }
            }
        }
        // Lightweight fallback poll while active so tool updates appear smoothly even if a proxy buffers SSE.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                guard let self, !Task.isCancelled else { break }
                if self.isRemoteRunning && !self.isStreaming {
                    await self.load(client: client)
                }
            }
        }
    }

    func stopWatching() {
        watchTask?.cancel()
        watchTask = nil
        pollTask?.cancel()
        pollTask = nil
    }

    func uploadAttachment(data: Data, filename: String, mimeType: String, client: AgyAPIClient?) async {
        guard let client else { return }
        isUploading = true
        errorMessage = nil
        do {
            let uploaded = try await client.uploadFile(
                data: data,
                filename: filename,
                mimeType: mimeType,
                conversationID: conversationID
            )
            pendingAttachments.append(uploaded)
            AgyTheme.hapticLight()
        } catch {
            errorMessage = "Upload failed: \(error.localizedDescription)"
        }
        isUploading = false
    }

    func removePendingAttachment(_ item: UploadResponse) {
        pendingAttachments.removeAll { $0.id == item.id }
    }

    func renameConversation(to newTitle: String, client: AgyAPIClient?) async {
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let client, let convID = conversationID else { return }
        do {
            try await client.updateConversationMeta(conversationID: convID, title: clean)
            title = clean
            AgyTheme.hapticSuccess()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func compact(client: AgyAPIClient?) async -> String? {
        guard let client, let convID = conversationID else { return nil }
        do {
            let out = try await client.compactConversation(conversationID: convID)
            AgyTheme.hapticSuccess()
            await load(client: client)
            return out
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func send(prompt rawPrompt: String, client: AgyAPIClient?, onConversationCreated: ((String) -> Void)? = nil) {
        guard let client else { return }
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !pendingAttachments.isEmpty else { return }
        guard !isStreaming else { return }

        let attachments = pendingAttachments
        pendingAttachments = []
        errorMessage = nil
        AgyTheme.hapticMedium()

        let displayPrompt = trimmed.isEmpty
            ? "Attached \(attachments.map(\.name).joined(separator: ", "))"
            : trimmed

        let userMsg = ChatMessage(
            id: "local-user-\(UUID().uuidString)",
            role: "user",
            content: displayPrompt,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            stepIndex: (messages.last?.stepIndex ?? -1) + 1
        )
        messages.append(userMsg)

        let assistantID = "local-assistant-\(UUID().uuidString)"
        let assistantMsg = ChatMessage(
            id: assistantID,
            role: "assistant",
            content: "",
            model: selectedModel.isEmpty ? nil : selectedModel,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            toolCalls: [],
            stepIndex: userMsg.stepIndex + 1,
            isStreaming: true
        )
        messages.append(assistantMsg)
        isStreaming = true
        workingStatus = "Working..."
        workingStartedAt = Date()
        NotificationManager.shared.beginBackgroundGracePeriod()
        Task { _ = await NotificationManager.shared.requestPermissionIfNeeded() }

        let payload = ChatStreamPayload(
            conversationID: conversationID,
            projectID: conversationID == nil ? projectID : nil,
            workspacePaths: workspacePaths,
            newProject: false,
            prompt: trimmed,
            model: selectedModel.isEmpty ? nil : selectedModel,
            agent: (selectedAgent.isEmpty || selectedAgent == "default") ? nil : selectedAgent,
            effort: selectedEffort.isEmpty ? nil : selectedEffort,
            mode: selectedMode.isEmpty ? nil : selectedMode,
            cwd: cwd.isEmpty ? nil : cwd,
            sandbox: sandbox,
            skipPermissions: skipPermissions,
            disableSlashCommands: disableSlashCommands,
            printTimeout: printTimeout == "0s" ? nil : printTimeout,
            attachmentPaths: attachments.map(\.absolutePath)
        )

        streamTask?.cancel()
        streamTask = Task { [weak self] in
            guard let self else { return }
            var streamFailed = false
            do {
                for try await ev in client.streamChat(payload: payload) {
                    if Task.isCancelled { break }
                    self.applyStreamEvent(ev, assistantID: assistantID, onConversationCreated: onConversationCreated)
                }
            } catch {
                streamFailed = true
                self.errorMessage = error.localizedDescription
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    self.messages[idx].isStreaming = false
                    if self.messages[idx].content.isEmpty {
                        self.messages[idx].content = "Error: \(error.localizedDescription)"
                    }
                }
            }

            let finalPreview = self.messages.first(where: { $0.id == assistantID })?.content ?? ""
            if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                self.messages[idx].isStreaming = false
            }
            self.isStreaming = false
            self.activeRunID = nil
            self.workingStatus = ""
            self.workingStartedAt = nil

            await NotificationManager.shared.notifyCompletion(
                conversationID: self.conversationID,
                title: self.title,
                preview: streamFailed ? (self.errorMessage ?? "Error") : finalPreview,
                isError: streamFailed
            )
            if let cid = self.conversationID {
                NotificationManager.shared.disarm(conversationID: cid)
            } else {
                NotificationManager.shared.endBackgroundGracePeriod()
            }

            if self.conversationID != nil {
                await self.load(client: client)
                self.startWatching(client: client)
            }
        }
    }

    private func applyStreamEvent(_ ev: SSEEvent, assistantID: String, onConversationCreated: ((String) -> Void)?) {
        if let runID = ev.runID, !runID.isEmpty {
            activeRunID = runID
        }
        if let newConvID = ev.conversationID, !newConvID.isEmpty, conversationID == nil {
            conversationID = newConvID
            onConversationCreated?(newConvID)
        }
        guard let idx = messages.firstIndex(where: { $0.id == assistantID }) else { return }

        switch ev.type {
        case "run_started", "init":
            workingStatus = "Working..."

        case "status":
            if let st = ev.status, !st.isEmpty {
                workingStatus = st
            }

        case "delta":
            workingStatus = "Responding..."
            if let delta = ev.textDelta, !delta.isEmpty {
                messages[idx].content += delta
            }

        case "tool":
            if let tool = ev.tool {
                if tool.isRunning {
                    workingStatus = tool.summary?.isEmpty == false ? "\(tool.name): \(tool.summary!)" : "Running \(tool.name)..."
                } else {
                    workingStatus = "Working..."
                }
                var calls = messages[idx].toolCalls ?? []
                if let existing = calls.firstIndex(where: { $0.id == tool.id }) {
                    calls[existing] = tool
                } else {
                    calls.append(tool)
                }
                messages[idx].toolCalls = calls
            }

        case "result":
            if let resp = ev.response, !resp.isEmpty, messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages[idx].content = resp
            }
            if let usage = ev.usage {
                messages[idx].usage = usage
            }
            if let err = ev.error, !err.isEmpty, ev.status != "SUCCESS" {
                errorMessage = err
            }
            messages[idx].isStreaming = false
            workingStatus = ""
            workingStartedAt = nil
            AgyTheme.hapticSuccess()

        case "error":
            if let err = ev.error, !err.isEmpty {
                errorMessage = err
            }
            messages[idx].isStreaming = false
            workingStatus = ""
            workingStartedAt = nil

        case "done":
            messages[idx].isStreaming = false
            workingStatus = ""
            workingStartedAt = nil

        default:
            break
        }
    }

    func stopStreaming(client: AgyAPIClient?) {
        let runToCancel = activeRunID
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
        activeRunID = nil
        workingStatus = ""
        workingStartedAt = nil
        AgyTheme.hapticLight()

        if let idx = messages.lastIndex(where: { $0.isStreaming == true }) {
            messages[idx].isStreaming = false
        }
        if let client, let runToCancel {
            Task {
                try? await client.cancelRun(runID: runToCancel)
            }
        }
    }
}
