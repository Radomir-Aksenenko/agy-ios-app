import SwiftUI

struct ProjectEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let modeTitle: String
    let confirmLabel: String
    let sourceProject: ProjectSummary?
    let onSubmit: (_ name: String, _ workspacePaths: [String], _ createDir: Bool) -> Void

    @State private var name: String
    @State private var workspaceText: String
    @State private var createDir: Bool = false

    init(
        sourceProject: ProjectSummary? = nil,
        defaultCwd: String = "",
        onSubmit: @escaping (_ name: String, _ workspacePaths: [String], _ createDir: Bool) -> Void
    ) {
        self.sourceProject = sourceProject
        if let src = sourceProject {
            self.modeTitle = "Duplicate Project"
            self.confirmLabel = "Duplicate"
            _name = State(initialValue: "\(src.name) (Copy)")
            _workspaceText = State(initialValue: src.workspacePaths.joined(separator: "\n"))
        } else {
            self.modeTitle = "New Project"
            self.confirmLabel = "Create"
            _name = State(initialValue: "")
            _workspaceText = State(initialValue: defaultCwd)
        }
        self.onSubmit = onSubmit
    }

    private var parsedPaths: [String] {
        workspaceText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Project Name") {
                    TextField("e.g. kts-site v2", text: $name)
                }

                Section {
                    TextField("One folder path per line (e.g. E:\\Projects\\my-app)", text: $workspaceText, axis: .vertical)
                        .lineLimit(2...6)
                        .font(.callout.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Toggle("Create folder on PC if missing", isOn: $createDir)
                } header: {
                    Text("Workspace Folders")
                } footer: {
                    if let src = sourceProject {
                        Text("Duplicates \"\(src.name)\" as a separate project category using the folders above. Uses zero Gemini quota.")
                    } else {
                        Text("New chats created inside this project automatically run in these workspace folders. Uses zero Gemini quota.")
                    }
                }
            }
            .navigationTitle(modeTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmLabel) {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        dismiss()
                        onSubmit(cleanName, parsedPaths, createDir)
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
