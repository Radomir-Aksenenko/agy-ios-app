import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ChatComposerView: View {
    @Binding var text: String
    @ObservedObject var viewModel: ChatViewModel
    let models: [ModelInfo]
    let slashCommands: [SlashCommandInfo]
    let agents: [AgentInfo]
    let apiClient: AgyAPIClient?
    let onOpenFilesPicker: () -> Void
    let onSend: () -> Void
    let onStop: () -> Void

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var showSlashSheet = false
    @FocusState private var isFocused: Bool

    private let efforts = ["", "low", "medium", "high", "xhigh", "max"]
    private let modes = ["auto", "accept-edits", "plan"]

    private var orchestratorModels: [ModelInfo] {
        models.filter(\.isOrchestrator)
    }

    private var standardModels: [ModelInfo] {
        models.filter { !$0.isOrchestrator }
    }

    // Inline slash suggestions when user starts typing "/"
    private var matchingSlashSuggestions: [SlashCommandInfo] {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/"), !trimmed.contains(" ") else { return [] }
        let q = trimmed.lowercased()
        return Array(
            slashCommands.filter {
                $0.command.lowercased().hasPrefix(q) || $0.title.lowercased().contains(q.dropFirst())
            }.prefix(6)
        )
    }

    var body: some View {
        VStack(spacing: 8) {
            if !matchingSlashSuggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(matchingSlashSuggestions) { cmd in
                        Button {
                            text = cmd.command + " "
                            AgyTheme.hapticLight()
                        } label: {
                            HStack(spacing: 10) {
                                Text(cmd.command)
                                    .font(.caption.monospaced().weight(.bold))
                                    .foregroundStyle(AgyTheme.accent)
                                Text(cmd.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 14)
                    }
                }
                .background(AgyTheme.bgSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(AgyTheme.border, lineWidth: 0.75)
                )
                .padding(.horizontal, 12)
            }

            if !viewModel.pendingAttachments.isEmpty || viewModel.isUploading {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.pendingAttachments) { item in
                            HStack(spacing: 6) {
                                Image(systemName: item.kind == "image" ? "photo.fill" : "doc.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AgyTheme.accent)
                                Text(item.name)
                                    .font(.caption)
                                    .lineLimit(1)
                                Button {
                                    viewModel.removePendingAttachment(item)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AgyTheme.bgSecondary, in: Capsule())
                        }
                        if viewModel.isUploading {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("Uploading...")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AgyTheme.bgSecondary, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }

            // Compact Orchestrator / Model / Effort / Mode / Slash / @ bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    Menu {
                        Button {
                            viewModel.selectedModel = ""
                        } label: {
                            if viewModel.selectedModel.isEmpty {
                                Label("CLI Default", systemImage: "checkmark")
                            } else {
                                Text("CLI Default")
                            }
                        }
                        if !orchestratorModels.isEmpty {
                            Section("Orchestrator") {
                                ForEach(orchestratorModels) { model in
                                    Button {
                                        viewModel.selectedModel = model.id
                                        AgyTheme.hapticLight()
                                    } label: {
                                        if viewModel.selectedModel == model.id {
                                            Label(model.name, systemImage: "checkmark")
                                        } else {
                                            Text(model.name)
                                        }
                                    }
                                }
                            }
                        }
                        Section("Models") {
                            ForEach(standardModels) { model in
                                Button {
                                    viewModel.selectedModel = model.id
                                    AgyTheme.hapticLight()
                                } label: {
                                    if viewModel.selectedModel == model.id {
                                        Label(model.name, systemImage: "checkmark")
                                    } else {
                                        Text(model.name)
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: viewModel.isOrchestratorModel ? "cpu.fill" : "sparkles")
                                .font(.caption2)
                            Text(selectedModelName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9))
                        }
                        .foregroundStyle(viewModel.isOrchestratorModel ? .white : .primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            viewModel.isOrchestratorModel ? Color.indigo : AgyTheme.bgSecondary,
                            in: Capsule()
                        )
                    }

                    Menu {
                        ForEach(efforts, id: \.self) { effort in
                            Button {
                                viewModel.selectedEffort = effort
                            } label: {
                                let label = effort.isEmpty ? "Default" : effort.capitalized
                                if viewModel.selectedEffort == effort {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                                .font(.caption2)
                            Text(viewModel.selectedEffort.isEmpty ? "Default" : viewModel.selectedEffort.capitalized)
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(AgyTheme.bgSecondary, in: Capsule())
                    }

                    Menu {
                        ForEach(modes, id: \.self) { mode in
                            Button {
                                viewModel.selectedMode = mode
                            } label: {
                                if viewModel.selectedMode == mode {
                                    Label(mode, systemImage: "checkmark")
                                } else {
                                    Text(mode)
                                }
                            }
                        }
                    } label: {
                        Text(viewModel.selectedMode)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AgyTheme.bgSecondary, in: Capsule())
                    }

                    if !viewModel.selectedAgent.isEmpty && viewModel.selectedAgent != "default" {
                        PillBadge(text: viewModel.selectedAgent, color: .indigo, icon: "person.fill")
                    }

                    if viewModel.sandbox {
                        PillBadge(text: "Sandbox", color: .teal, icon: "lock.shield")
                    }

                    Button {
                        showSlashSheet = true
                    } label: {
                        Text("/")
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(AgyTheme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AgyTheme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button(action: onOpenFilesPicker) {
                        Text("@")
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(AgyTheme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(AgyTheme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
            }

            // Main input bar
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .any(of: [.images, .videos])) {
                        Label("Photo or Video", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Choose File", systemImage: "folder")
                    }
                    Divider()
                    Button {
                        showSlashSheet = true
                    } label: {
                        Label("Slash Commands (/)", systemImage: "command")
                    }
                    Button(action: onOpenFilesPicker) {
                        Label("Mention Workspace File (@)", systemImage: "at")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 4)

                TextField("Message or /command...", text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($isFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(AgyTheme.bgSecondary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(AgyTheme.border, lineWidth: 0.75)
                    )

                if viewModel.isStreaming {
                    Button(action: onStop) {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(AgyTheme.danger)
                    }
                    .padding(.bottom, 3)
                } else {
                    Button {
                        isFocused = false
                        onSend()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(canSend ? AgyTheme.accent : Color.secondary.opacity(0.35))
                    }
                    .disabled(!canSend)
                    .padding(.bottom, 3)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .padding(.top, 8)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
        .sheet(isPresented: $showSlashSheet) {
            SlashCommandPickerSheet(commands: slashCommands) { cmd in
                if text.isEmpty {
                    text = cmd.command + " "
                } else {
                    text = cmd.command + " " + text
                }
                AgyTheme.hapticLight()
            }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    let ext = newItem.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    let mime = newItem.supportedContentTypes.first?.preferredMIMEType ?? "image/jpeg"
                    await viewModel.uploadAttachment(
                        data: data,
                        filename: "photo.\(ext)",
                        mimeType: mime,
                        client: apiClient
                    )
                }
                selectedPhotoItem = nil
            }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            Task {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    await viewModel.uploadAttachment(
                        data: data,
                        filename: url.lastPathComponent,
                        mimeType: mime,
                        client: apiClient
                    )
                }
            }
        }
    }

    private var canSend: Bool {
        !viewModel.isUploading &&
        (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !viewModel.pendingAttachments.isEmpty)
    }

    private var selectedModelName: String {
        if let m = models.first(where: { $0.id == viewModel.selectedModel }) {
            return m.name
        }
        return viewModel.selectedModel.isEmpty ? "Default Model" : viewModel.selectedModel
    }
}

private struct SlashCommandPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let commands: [SlashCommandInfo]
    let onPick: (SlashCommandInfo) -> Void

    @State private var search = ""

    private var filtered: [SlashCommandInfo] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return commands }
        return commands.filter {
            $0.command.lowercased().contains(q)
                || $0.title.lowercased().contains(q)
                || $0.description.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let builtins = filtered.filter { $0.category == "builtin" }
                let skills = filtered.filter { $0.category != "builtin" }

                if !builtins.isEmpty {
                    Section("Antigravity Commands") {
                        ForEach(builtins) { cmd in
                            row(cmd)
                        }
                    }
                }
                if !skills.isEmpty {
                    Section("Installed Skills") {
                        ForEach(skills) { cmd in
                            row(cmd)
                        }
                    }
                }
            }
            .navigationTitle("Slash Commands")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search commands & skills")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func row(_ cmd: SlashCommandInfo) -> some View {
        Button {
            dismiss()
            onPick(cmd)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(cmd.command)
                    .font(.subheadline.monospaced().weight(.bold))
                    .foregroundStyle(AgyTheme.accent)
                if !cmd.description.isEmpty {
                    Text(cmd.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }
}
