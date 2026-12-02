import SwiftUI

struct NewChatDraft: Identifiable, Hashable {
    let id = UUID()
    let project: ProjectSummary?
    let prompt: String
    let model: String
    let agent: String
    let effort: String
    let mode: String
    let sandbox: Bool
    let skipPermissions: Bool
    let cwd: String

    init(
        project: ProjectSummary? = nil,
        prompt: String = "",
        model: String = "",
        agent: String = "",
        effort: String = "",
        mode: String = "auto",
        sandbox: Bool = false,
        skipPermissions: Bool = false,
        cwd: String = ""
    ) {
        self.project = project
        self.prompt = prompt
        self.model = model
        self.agent = agent
        self.effort = effort
        self.mode = mode
        self.sandbox = sandbox
        self.skipPermissions = skipPermissions
        self.cwd = cwd
    }
}

struct NewChatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    let projects: [ProjectSummary]
    @State private var selectedProjectID: String
    @State private var prompt = ""
    @State private var model: String
    @State private var agent: String
    @State private var effort: String
    @State private var mode: String
    @State private var sandbox: Bool
    @State private var skipPermissions: Bool
    @State private var cwd: String

    let onStart: (NewChatDraft) -> Void

    private let efforts = ["", "low", "medium", "high", "xhigh", "max"]
    private let modes = ["auto", "accept-edits", "plan"]

    init(
        projects: [ProjectSummary],
        preselectedProject: ProjectSummary? = nil,
        profile: ServerProfile?,
        onStart: @escaping (NewChatDraft) -> Void
    ) {
        self.projects = projects
        _selectedProjectID = State(initialValue: preselectedProject?.id ?? "")
        _model = State(initialValue: profile?.defaultModel ?? "")
        _agent = State(initialValue: profile?.defaultAgent ?? "")
        _effort = State(initialValue: profile?.defaultEffort ?? "")
        _mode = State(initialValue: profile?.defaultMode ?? "auto")
        _sandbox = State(initialValue: profile?.defaultSandbox ?? false)
        _skipPermissions = State(initialValue: profile?.skipPermissions ?? false)
        _cwd = State(initialValue: preselectedProject?.primaryWorkspace ?? profile?.defaultCwd ?? "")
        self.onStart = onStart
    }

    private var selectedProject: ProjectSummary? {
        projects.first(where: { $0.id == selectedProjectID })
    }

    private var orchestratorModels: [ModelInfo] {
        appState.models.filter(\.isOrchestrator)
    }

    private var standardModels: [ModelInfo] {
        appState.models.filter { !$0.isOrchestrator }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Project Category") {
                    Picker("Project", selection: $selectedProjectID) {
                        Text("General / No Project").tag("")
                        ForEach(projects) { proj in
                            Text(proj.name).tag(proj.id)
                        }
                    }
                    .onChange(of: selectedProjectID) { _, newID in
                        if let proj = projects.first(where: { $0.id == newID }),
                           let primary = proj.primaryWorkspace {
                            cwd = primary
                        }
                    }
                }

                Section("Prompt (optional)") {
                    TextField("Type a message or /command...", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                }

                Section("Model & Orchestrator") {
                    if !appState.models.isEmpty {
                        Picker("Model", selection: $model) {
                            Text("CLI Default").tag("")
                            if !orchestratorModels.isEmpty {
                                Section("Orchestrator") {
                                    ForEach(orchestratorModels) { m in
                                        Text(m.name).tag(m.id)
                                    }
                                }
                            }
                            Section("Models") {
                                ForEach(standardModels) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                        }
                    }

                    if let agents = appState.customizations?.agents, agents.count > 1 {
                        Picker("Agent (--agent)", selection: $agent) {
                            Text("Default").tag("")
                            ForEach(agents.filter { !$0.isBuiltIn }) { ag in
                                Text(ag.name).tag(ag.name)
                            }
                        }
                    }

                    Picker("Reasoning Effort", selection: $effort) {
                        ForEach(efforts, id: \.self) { e in
                            Text(e.isEmpty ? "CLI Default" : e.capitalized).tag(e)
                        }
                    }
                }

                Section("Execution") {
                    Picker("Mode", selection: $mode) {
                        ForEach(modes, id: \.self) { m in
                            Text(m).tag(m)
                        }
                    }
                    Toggle("Terminal Sandbox", isOn: $sandbox)
                    Toggle("Auto-Approve Tools", isOn: $skipPermissions)
                    TextField("Workspace Directory", text: $cwd)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                }
            }
            .navigationTitle(selectedProject.map { "New Chat · \($0.name)" } ?? "New Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        let draft = NewChatDraft(
                            project: selectedProject,
                            prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
                            model: model,
                            agent: agent,
                            effort: effort,
                            mode: mode,
                            sandbox: sandbox,
                            skipPermissions: skipPermissions,
                            cwd: cwd.trimmingCharacters(in: .whitespacesAndNewlines)
                        )
                        dismiss()
                        onStart(draft)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
