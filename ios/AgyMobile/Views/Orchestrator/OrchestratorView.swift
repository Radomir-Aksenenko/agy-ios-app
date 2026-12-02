import SwiftUI

struct OrchestratorView: View {
    @EnvironmentObject private var appState: AppState

    @State private var selectedProjectID: String = ""
    @State private var selectedModel: String = ""
    @State private var selectedAgent: String = ""
    @State private var selectedEffort: String = ""
    @State private var selectedMode: String = "auto"
    @State private var sandbox: Bool = false
    @State private var skipPermissions: Bool = false
    @State private var disableSlash: Bool = false
    @State private var timeout: String = "0s"
    @State private var customPrompt: String = ""

    private let efforts = ["", "low", "medium", "high", "xhigh", "max"]
    private let modes = ["auto", "accept-edits", "plan"]
    private let timeouts = ["0s", "5m", "15m", "30m", "60m"]

    private var orchestratorModels: [ModelInfo] {
        appState.models.filter(\.isOrchestrator)
    }

    private var standardModels: [ModelInfo] {
        appState.models.filter { !$0.isOrchestrator }
    }

    private var selectedProject: ProjectSummary? {
        appState.projects.first(where: { $0.id == selectedProjectID })
    }

    private var builtinCommands: [SlashCommandInfo] {
        (appState.customizations?.slashCommands ?? []).filter { $0.category == "builtin" }
    }

    var body: some View {
        NavigationStack {
            List {
                // Live Quotas & Limits
                Section {
                    QuotaSectionContent()
                } header: {
                    HStack {
                        Text("Quotas & Limits")
                        Spacer()
                        Button {
                            Task { await appState.refreshQuota(force: true) }
                        } label: {
                            if appState.isLoadingQuota {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Orchestrator Engine Selector
                Section {
                    if orchestratorModels.isEmpty {
                        Text("Connect to your bridge to load Orchestrator models.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(orchestratorModels) { model in
                                    let active = selectedModel == model.id
                                    Button {
                                        selectedModel = model.id
                                        appState.updateActiveProfile { $0.defaultModel = model.id }
                                        AgyTheme.hapticLight()
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                Image(systemName: "cpu.fill")
                                                    .foregroundStyle(active ? .white : AgyTheme.accent)
                                                Spacer()
                                                if active {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(.white)
                                                }
                                            }
                                            Text(model.name)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(active ? .white : .primary)
                                                .lineLimit(1)
                                            Text(model.id)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(active ? .white.opacity(0.8) : .secondary)
                                                .lineLimit(1)
                                        }
                                        .padding(12)
                                        .frame(width: 175, alignment: .leading)
                                        .background(
                                            active ? AgyTheme.accent : AgyTheme.bgSecondary,
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                    }

                    if !standardModels.isEmpty {
                        Picker("Active Model / Engine", selection: $selectedModel) {
                            Text("CLI Default").tag("")
                            if !orchestratorModels.isEmpty {
                                Section("Orchestrator") {
                                    ForEach(orchestratorModels) { m in
                                        Text(m.name).tag(m.id)
                                    }
                                }
                            }
                            Section("Standard Models") {
                                ForEach(standardModels) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                        }
                        .onChange(of: selectedModel) { _, val in
                            appState.updateActiveProfile { $0.defaultModel = val }
                        }
                    }
                } header: {
                    Text("Orchestrator Engine")
                } footer: {
                    Text("Select an Orchestrator variant (Neon / Carbon / Argon) or any standard Gemini model. Saved automatically as your active default.")
                }

                // Reasoning Effort & Execution Parameters
                Section("Effort & Execution Tuning") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Reasoning Effort")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(efforts, id: \.self) { eff in
                                    let active = selectedEffort == eff
                                    Button {
                                        selectedEffort = eff
                                        appState.updateActiveProfile { $0.defaultEffort = eff }
                                        AgyTheme.hapticLight()
                                    } label: {
                                        Text(eff.isEmpty ? "Default" : eff.capitalized)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(active ? .white : .primary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(active ? AgyTheme.accent : AgyTheme.bgSecondary, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    Picker("Execution Mode", selection: $selectedMode) {
                        ForEach(modes, id: \.self) { m in
                            Text(m).tag(m)
                        }
                    }
                    .onChange(of: selectedMode) { _, val in
                        appState.updateActiveProfile { $0.defaultMode = val }
                    }

                    if let agents = appState.customizations?.agents, agents.count > 1 {
                        Picker("Active Agent (--agent)", selection: $selectedAgent) {
                            Text("Default").tag("")
                            ForEach(agents.filter { !$0.isBuiltIn }) { ag in
                                Text(ag.name).tag(ag.name)
                            }
                        }
                        .onChange(of: selectedAgent) { _, val in
                            appState.updateActiveProfile { $0.defaultAgent = val }
                        }
                    }

                    Picker("Turn Timeout", selection: $timeout) {
                        ForEach(timeouts, id: \.self) { t in
                            Text(t == "0s" ? "No Limit" : t).tag(t)
                        }
                    }
                    .onChange(of: timeout) { _, val in
                        appState.updateActiveProfile { $0.printTimeout = val }
                    }

                    Toggle("Terminal Sandbox (--sandbox)", isOn: $sandbox)
                        .onChange(of: sandbox) { _, val in
                            appState.updateActiveProfile { $0.defaultSandbox = val }
                        }

                    Toggle("Auto-Approve Tools", isOn: $skipPermissions)
                        .onChange(of: skipPermissions) { _, val in
                            appState.updateActiveProfile { $0.skipPermissions = val }
                        }

                    Toggle("Disable Slash Expansion", isOn: $disableSlash)
                        .onChange(of: disableSlash) { _, val in
                            appState.updateActiveProfile { $0.disableSlashCommands = val }
                        }
                }

                // Target Project & Quick Launch
                Section("Quick Launch Session") {
                    Picker("Target Project", selection: $selectedProjectID) {
                        Text("General / Default").tag("")
                        ForEach(appState.projects) { proj in
                            Text(proj.name).tag(proj.id)
                        }
                    }

                    TextField("Optional task prompt...", text: $customPrompt, axis: .vertical)
                        .lineLimit(2...4)

                    Button {
                        launchSession(prompt: customPrompt.trimmingCharacters(in: .whitespacesAndNewlines))
                        customPrompt = ""
                    } label: {
                        HStack {
                            Spacer()
                            Label("Launch Session", systemImage: "play.fill")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                }

                // Built-in Slash Commands Launcher
                if !builtinCommands.isEmpty {
                    Section("Slash Commands") {
                        ForEach(builtinCommands) { cmd in
                            Button {
                                launchSession(prompt: "\(cmd.command) ")
                            } label: {
                                HStack(spacing: 12) {
                                    Text(cmd.command)
                                        .font(.caption.monospaced().weight(.bold))
                                        .foregroundStyle(AgyTheme.accent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(AgyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 7))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cmd.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(cmd.description)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Installed Agents
                if let agents = appState.customizations?.agents, agents.count > 1 {
                    Section("Installed Agents") {
                        ForEach(agents.filter { !$0.isBuiltIn }) { ag in
                            Button {
                                launchSession(prompt: "", overrideAgent: ag.name)
                            } label: {
                                HStack {
                                    Image(systemName: "person.crop.rectangle.stack.fill")
                                        .foregroundStyle(.indigo)
                                    Text(ag.name)
                                        .font(.subheadline.monospaced().weight(.medium))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text("Launch")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(AgyTheme.accent)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Orchestrator")
            .refreshable {
                await appState.refreshAntigravityMetadata()
            }
            .onAppear {
                syncFromProfile()
            }
            .task {
                if appState.customizations == nil {
                    await appState.refreshAntigravityMetadata()
                }
            }
        }
    }

    private func syncFromProfile() {
        guard let p = appState.activeProfile else { return }
        selectedModel = p.defaultModel
        selectedAgent = p.defaultAgent
        selectedEffort = p.defaultEffort
        selectedMode = p.defaultMode
        sandbox = p.defaultSandbox
        skipPermissions = p.skipPermissions
        disableSlash = p.disableSlashCommands
        timeout = p.printTimeout
    }

    private func launchSession(prompt: String, overrideAgent: String? = nil) {
        let draft = NewChatDraft(
            project: selectedProject,
            prompt: prompt,
            model: selectedModel,
            agent: overrideAgent ?? selectedAgent,
            effort: selectedEffort,
            mode: selectedMode,
            sandbox: sandbox,
            skipPermissions: skipPermissions,
            cwd: selectedProject?.primaryWorkspace ?? appState.activeProfile?.defaultCwd ?? ""
        )
        AgyTheme.hapticMedium()
        appState.launchChat(draft: draft)
    }
}
