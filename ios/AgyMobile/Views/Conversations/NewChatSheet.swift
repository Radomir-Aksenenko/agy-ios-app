import SwiftUI

struct NewChatDraft: Identifiable, Hashable {
    let id = UUID()
    let prompt: String
    let model: String
    let effort: String
    let cwd: String
}

struct NewChatSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    @State private var prompt = ""
    @State private var model: String
    @State private var effort: String
    @State private var cwd: String

    let onStart: (NewChatDraft) -> Void

    private let efforts = ["low", "medium", "high", "xhigh", "max"]

    init(profile: ServerProfile?, onStart: @escaping (NewChatDraft) -> Void) {
        _model = State(initialValue: profile?.defaultModel ?? "")
        _effort = State(initialValue: profile?.defaultEffort ?? "high")
        _cwd = State(initialValue: profile?.defaultCwd ?? "")
        self.onStart = onStart
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Prompt") {
                    TextField("What would you like Antigravity to do?", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                }

                Section("Configuration") {
                    if !appState.models.isEmpty {
                        Picker("Model", selection: $model) {
                            Text("Default").tag("")
                            ForEach(appState.models) { m in
                                Text(m.name).tag(m.id)
                            }
                        }
                    }

                    Picker("Reasoning Effort", selection: $effort) {
                        ForEach(efforts, id: \.self) { e in
                            Text(e.capitalized).tag(e)
                        }
                    }

                    TextField("Workspace Directory (optional)", text: $cwd)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())
                }
            }
            .navigationTitle("New Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        let draft = NewChatDraft(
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
