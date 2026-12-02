import SwiftUI

struct NewChatDraft: Identifiable, Hashable {
    let id = UUID()
    let project: ProjectSummary?
    let prompt: String
    let model: String
    let effort: String
    let cwd: String
}

struct NewChatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    let projects: [ProjectSummary]
    @State private var selectedProjectID: String
    @State private var prompt = ""
    @State private var model: String
    @State private var effort: String
    @State private var cwd: String

    let onStart: (NewChatDraft) -> Void

    private let efforts = ["", "low", "medium", "high", "xhigh", "max"]

    init(
        projects: [ProjectSummary],
        preselectedProject: ProjectSummary? = nil,
        profile: ServerProfile?,
        onStart: @escaping (NewChatDraft) -> Void
    ) {
        self.projects = projects
        _selectedProjectID = State(initialValue: preselectedProject?.id ?? "")
        _model = State(initialValue: profile?.defaultModel ?? "")
        _effort = State(initialValue: profile?.defaultEffort ?? "")
        _cwd = State(initialValue: preselectedProject?.primaryWorkspace ?? profile?.defaultCwd ?? "")
        self.onStart = onStart
    }

    private var selectedProject: ProjectSummary? {
        projects.first(where: { $0.id == selectedProjectID })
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
                    TextField("What would you like Antigravity to do?", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                }

                Section("Model & Workspace") {
                    if !appState.models.isEmpty {
                        Picker("Model", selection: $model) {
                            Text("CLI Default").tag("")
                            ForEach(appState.models) { m in
                                Text(m.name).tag(m.id)
                            }
                        }
                    }

                    Picker("Reasoning Effort", selection: $effort) {
                        ForEach(efforts, id: \.self) { e in
                            Text(e.isEmpty ? "CLI Default" : e.capitalized).tag(e)
                        }
                    }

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
                            effort: effort,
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
