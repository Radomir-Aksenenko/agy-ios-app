import SwiftUI

enum InspectorTab: String, CaseIterable, Identifiable {
    case controls = "Controls"
    case subagents = "Subagents"
    case files = "Files"
    case media = "Media"

    var id: String { rawValue }
}

struct ChatInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ChatViewModel

    let apiClient: AgyAPIClient
    let onInsertMention: (String) -> Void

    @State private var tab: InspectorTab = .controls
    @State private var renameDraft: String = ""
    @State private var isCompacting = false
    @State private var selectedSubagent: ConversationSummary?

    // Files browser state
    @State private var currentRel: String = ""
    @State private var fileEntries: [WorkspaceFileEntry] = []
    @State private var filesLoading = false
    @State private var filesError: String?
    @State private var viewingFile: WorkspaceFileEntry?
    @State private var viewingFileText: String?

    private let efforts = ["", "low", "medium", "high", "xhigh", "max"]
    private let modes = ["auto", "accept-edits", "plan"]
    private let timeouts = ["0s", "5m", "15m", "30m", "60m"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Inspector", selection: $tab) {
                    ForEach(InspectorTab.allCases) { t in
                        Text(tabLabel(t)).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                switch tab {
                case .controls:
                    controlsView
                case .subagents:
                    subagentsView
                case .files:
                    filesView
                case .media:
                    if let convID = viewModel.conversationID {
                        ConversationMediaView(
                            conversationID: convID,
                            conversationTitle: viewModel.title,
                            initialMedia: viewModel.media,
                            apiClient: apiClient
                        )
                    } else {
                        ContentUnavailableView("Send a message first", systemImage: "photo.stack")
                    }
                }
            }
            .navigationTitle("Chat Inspector")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $selectedSubagent) { sub in
                NavigationStack {
                    ChatView(conversation: sub, profile: appState.activeProfile)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Close") { selectedSubagent = nil }
                            }
                        }
                }
            }
            .sheet(item: $viewingFile) { entry in
                NavigationStack {
                    Group {
                        if let text = viewingFileText {
                            ScrollView([.horizontal, .vertical]) {
                                Text(text)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            ProgressView("Loading file...")
                        }
                    }
                    .navigationTitle(entry.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Close") {
                                viewingFile = nil
                                viewingFileText = nil
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("@ Mention") {
                                let path = entry.relativePath
                                viewingFile = nil
                                viewingFileText = nil
                                dismiss()
                                onInsertMention("@\(path)")
                            }
                            .fontWeight(.semibold)
                        }
                    }
                    .task {
                        let root = effectiveWorkspaceRoot
                        if let data = try? await apiClient.readWorkspaceFile(root: root, rel: entry.relativePath) {
                            viewingFileText = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                        } else {
                            viewingFileText = "Unable to preview this file as text."
                        }
                    }
                }
            }
            .onAppear {
                renameDraft = viewModel.title
            }
            .onChange(of: tab) { _, newTab in
                if newTab == .files && fileEntries.isEmpty {
                    Task { await loadFiles(rel: "") }
                }
            }
        }
    }

    private func tabLabel(_ t: InspectorTab) -> String {
        switch t {
        case .subagents where !viewModel.subagents.isEmpty:
            return "Sub (\(viewModel.subagents.count))"
        case .media where !viewModel.media.isEmpty:
            return "Media (\(viewModel.media.count))"
        default:
            return t.rawValue
        }
    }

    private var effectiveWorkspaceRoot: String {
        if !viewModel.cwd.isEmpty { return viewModel.cwd }
        if let first = viewModel.workspacePaths.first, !first.isEmpty { return first }
        return appState.activeProfile?.defaultCwd ?? ""
    }

    private var controlsView: some View {
        let orchestrators = appState.models.filter(\.isOrchestrator)
        let standard = appState.models.filter { !$0.isOrchestrator }
        let usage = viewModel.totalTokenUsage

        return Form {
            Section("Orchestrator & Model") {
                if !appState.models.isEmpty {
                    Picker("Model / Orchestrator", selection: $viewModel.selectedModel) {
                        Text("CLI Default").tag("")
                        if !orchestrators.isEmpty {
                            Section("Orchestrator") {
                                ForEach(orchestrators) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                        }
                        Section("Standard Models") {
                            ForEach(standard) { m in
                                Text(m.name).tag(m.id)
                            }
                        }
                    }
                }

                if let agents = appState.customizations?.agents, agents.count > 1 {
                    Picker("Agent (--agent)", selection: $viewModel.selectedAgent) {
                        Text("Default").tag("")
                        ForEach(agents.filter { !$0.isBuiltIn }) { ag in
                            Text(ag.name).tag(ag.name)
                        }
                    }
                }

                Picker("Reasoning Effort", selection: $viewModel.selectedEffort) {
                    ForEach(efforts, id: \.self) { e in
                        Text(e.isEmpty ? "CLI Default" : e.capitalized).tag(e)
                    }
                }
            }

            Section("Execution") {
                Picker("Mode", selection: $viewModel.selectedMode) {
                    ForEach(modes, id: \.self) { m in
                        Text(m).tag(m)
                    }
                }
                Picker("Turn Timeout", selection: $viewModel.printTimeout) {
                    ForEach(timeouts, id: \.self) { t in
                        Text(t == "0s" ? "No Limit" : t).tag(t)
                    }
                }
                Toggle("Terminal Sandbox (--sandbox)", isOn: $viewModel.sandbox)
                Toggle("Auto-Approve Tools", isOn: $viewModel.skipPermissions)
                Toggle("Disable Slash Commands", isOn: $viewModel.disableSlashCommands)

                TextField("Workspace Directory", text: $viewModel.cwd)
                    .font(.callout.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            if viewModel.conversationID != nil {
                Section("Conversation Maintenance") {
                    HStack {
                        TextField("Conversation Title", text: $renameDraft)
                        Button("Save") {
                            Task {
                                await viewModel.renameConversation(to: renameDraft, client: apiClient)
                                appState.showToast("Renamed conversation")
                            }
                        }
                        .disabled(renameDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    Button {
                        Task {
                            isCompacting = true
                            if let msg = await viewModel.compact(client: apiClient) {
                                appState.showToast(msg.isEmpty ? "Conversation compacted" : msg)
                            }
                            isCompacting = false
                        }
                    } label: {
                        HStack {
                            Label("Compact Context (Shrink Size)", systemImage: "arrow.down.right.and.arrow.up.left")
                            Spacer()
                            if isCompacting { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(isCompacting)
                }

                Section("Token Usage (This Chat)") {
                    LabeledContent("Input Tokens", value: "\(usage.input)")
                    LabeledContent("Cache Read", value: "\(usage.cache)")
                    LabeledContent("Output Tokens", value: "\(usage.output)")
                    LabeledContent("Messages", value: "\(viewModel.messages.count)")
                }
            }
        }
    }

    private var subagentsView: some View {
        Group {
            if viewModel.subagents.isEmpty {
                ContentUnavailableView(
                    "No Subagents",
                    systemImage: "person.2.wave.2",
                    description: Text("Subagents spawned during this conversation appear here so you can inspect their full transcripts.")
                )
            } else {
                List(viewModel.subagents) { sub in
                    Button {
                        selectedSubagent = sub
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                if sub.isRunning {
                                    Circle().fill(AgyTheme.success).frame(width: 7, height: 7)
                                }
                                Text(sub.displayTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(sub.sizeLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let p = sub.preview, !p.isEmpty {
                                Text(p)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
        }
    }

    private var filesView: some View {
        VStack(spacing: 0) {
            if !currentRel.isEmpty {
                HStack {
                    Button {
                        let parent = (currentRel as NSString).deletingLastPathComponent
                        Task { await loadFiles(rel: parent == "." ? "" : parent) }
                    } label: {
                        Label("Up", systemImage: "chevron.left")
                            .font(.caption.weight(.semibold))
                    }
                    Text("/\(currentRel)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AgyTheme.bgSecondary)
            }

            if effectiveWorkspaceRoot.isEmpty {
                ContentUnavailableView(
                    "No Workspace Linked",
                    systemImage: "folder.badge.questionmark",
                    description: Text("Set a workspace folder in Controls to browse project files.")
                )
            } else if filesLoading {
                ProgressView("Loading files...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = filesError {
                ContentUnavailableView(
                    "Cannot Browse Workspace",
                    systemImage: "exclamationmark.triangle",
                    description: Text(err)
                )
            } else {
                List(fileEntries) { entry in
                    HStack(spacing: 12) {
                        Button {
                            if entry.isDir {
                                Task { await loadFiles(rel: entry.relativePath) }
                            } else {
                                viewingFile = entry
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.iconName)
                                    .foregroundStyle(entry.isDir ? AgyTheme.accent : .secondary)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if !entry.isDir {
                                        Text(formatByteCount(entry.sizeBytes))
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            dismiss()
                            onInsertMention("@\(entry.relativePath)")
                        } label: {
                            Text("@")
                                .font(.caption.monospaced().weight(.bold))
                                .foregroundStyle(AgyTheme.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(AgyTheme.accentSoft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func loadFiles(rel: String) async {
        let root = effectiveWorkspaceRoot
        guard !root.isEmpty else { return }
        filesLoading = true
        filesError = nil
        do {
            let res = try await apiClient.listWorkspaceFiles(root: root, rel: rel)
            currentRel = (res.rel == "." ? "" : res.rel)
            fileEntries = res.entries
        } catch {
            filesError = error.localizedDescription
        }
        filesLoading = false
    }
}
