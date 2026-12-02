import SwiftUI

enum CustomizationsTab: String, CaseIterable, Identifiable {
    case plugins = "Plugins"
    case mcp = "MCP"
    case skills = "Skills"
    case rules = "Rules"

    var id: String { rawValue }
}

struct CustomizationsView: View {
    @EnvironmentObject private var appState: AppState

    @State private var tab: CustomizationsTab = .plugins
    @State private var searchText = ""
    @State private var busyIDs: Set<String> = []
    @State private var selectedSkill: SkillInfo?
    @State private var rulesDraft = ""
    @State private var rulesLoaded = false
    @State private var isSavingRules = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $tab) {
                    ForEach(CustomizationsTab.allCases) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if appState.customizations == nil {
                    ProgressView("Loading customizations...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    switch tab {
                    case .plugins:
                        pluginsList
                    case .mcp:
                        mcpList
                    case .skills:
                        skillsList
                    case .rules:
                        rulesEditor
                    }
                }
            }
            .navigationTitle("Customizations")
            .searchable(text: $searchText, prompt: "Filter \(tab.rawValue.lowercased())")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await appState.refreshAntigravityMetadata() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .sheet(item: $selectedSkill) { skill in
                if let client = appState.apiClient {
                    SkillDetailSheet(skill: skill, apiClient: client) {
                        let draft = NewChatDraft(
                            prompt: "/\(skill.name) ",
                            model: appState.activeProfile?.defaultModel ?? "",
                            effort: appState.activeProfile?.defaultEffort ?? "",
                            cwd: appState.activeProfile?.defaultCwd ?? ""
                        )
                        appState.launchChat(draft: draft)
                    }
                }
            }
            .task {
                if appState.customizations == nil {
                    await appState.refreshAntigravityMetadata()
                }
                if !rulesLoaded, let r = appState.customizations?.globalRules {
                    rulesDraft = r
                    rulesLoaded = true
                }
            }
            .onChange(of: appState.customizations?.globalRules) { _, newVal in
                if !rulesLoaded, let v = newVal {
                    rulesDraft = v
                    rulesLoaded = true
                }
            }
        }
    }

    private var pluginsList: some View {
        let all = appState.customizations?.plugins ?? []
        let filtered = searchText.isEmpty ? all : all.filter {
            $0.name.lowercased().contains(searchText.lowercased())
                || ($0.source?.lowercased().contains(searchText.lowercased()) ?? false)
        }
        return List(filtered) { plugin in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(plugin.name)
                            .font(.subheadline.weight(.semibold))
                        if let ver = plugin.version, !ver.isEmpty {
                            Text(ver)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Text(plugin.componentSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let src = plugin.source, !src.isEmpty {
                        Text(src)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                if busyIDs.contains("plugin-\(plugin.name)") {
                    ProgressView().controlSize(.small)
                } else {
                    Toggle("", isOn: Binding(
                        get: { plugin.enabled },
                        set: { newVal in
                            Task { await togglePlugin(plugin.name, enabled: newVal) }
                        }
                    ))
                    .labelsHidden()
                    .tint(AgyTheme.accent)
                }
            }
            .padding(.vertical, 2)
        }
        .listStyle(.plain)
        .refreshable { await appState.refreshAntigravityMetadata() }
    }

    private var mcpList: some View {
        let all = appState.customizations?.mcpServers ?? []
        let filtered = searchText.isEmpty ? all : all.filter {
            $0.name.lowercased().contains(searchText.lowercased())
                || $0.detail.lowercased().contains(searchText.lowercased())
        }
        return List(filtered) { srv in
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(srv.name)
                            .font(.subheadline.weight(.semibold))
                        PillBadge(text: srv.type, color: srv.type == "http" ? .teal : .indigo)
                    }
                    if !srv.detail.isEmpty {
                        Text(srv.detail)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                if busyIDs.contains("mcp-\(srv.name)") {
                    ProgressView().controlSize(.small)
                } else {
                    Toggle("", isOn: Binding(
                        get: { srv.enabled },
                        set: { newVal in
                            Task { await toggleMCP(srv.name, enabled: newVal) }
                        }
                    ))
                    .labelsHidden()
                    .tint(AgyTheme.accent)
                }
            }
            .padding(.vertical, 2)
        }
        .listStyle(.plain)
        .refreshable { await appState.refreshAntigravityMetadata() }
    }

    private var skillsList: some View {
        let all = appState.customizations?.skills ?? []
        let filtered = searchText.isEmpty ? all : all.filter {
            $0.name.lowercased().contains(searchText.lowercased())
                || $0.description.lowercased().contains(searchText.lowercased())
        }
        return List(filtered) { skill in
            Button {
                selectedSkill = skill
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("/\(skill.name)")
                            .font(.subheadline.monospaced().weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        PillBadge(text: skill.source, color: .secondary)
                    }
                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
        .refreshable { await appState.refreshAntigravityMetadata() }
    }

    private var rulesEditor: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Global Rules (~/.gemini/GEMINI.md)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await saveRules() }
                } label: {
                    if isSavingRules {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Save Rules")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isSavingRules)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            TextEditor(text: $rulesDraft)
                .font(.system(size: 13, design: .monospaced))
                .padding(8)
                .background(AgyTheme.bgSecondary, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
        }
    }

    private func togglePlugin(_ name: String, enabled: Bool) async {
        guard let client = appState.apiClient else { return }
        let key = "plugin-\(name)"
        busyIDs.insert(key)
        do {
            try await client.togglePlugin(name: name, enabled: enabled)
            await appState.refreshAntigravityMetadata()
            appState.showToast("\(name) \(enabled ? "enabled" : "disabled")")
        } catch {
            appState.showToast(error.localizedDescription)
        }
        busyIDs.remove(key)
    }

    private func toggleMCP(_ name: String, enabled: Bool) async {
        guard let client = appState.apiClient else { return }
        let key = "mcp-\(name)"
        busyIDs.insert(key)
        do {
            try await client.toggleMCP(name: name, enabled: enabled)
            await appState.refreshAntigravityMetadata()
            appState.showToast("MCP \(name) \(enabled ? "enabled" : "disabled")")
        } catch {
            appState.showToast(error.localizedDescription)
        }
        busyIDs.remove(key)
    }

    private func saveRules() async {
        guard let client = appState.apiClient else { return }
        isSavingRules = true
        do {
            try await client.saveGlobalRules(rulesDraft)
            AgyTheme.hapticSuccess()
            appState.showToast("Global rules saved")
        } catch {
            appState.showToast(error.localizedDescription)
        }
        isSavingRules = false
    }
}

private struct SkillDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let skill: SkillInfo
    let apiClient: AgyAPIClient
    let onUseInChat: () -> Void

    @State private var content: String = ""
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("Loading SKILL.md...")
                } else {
                    ScrollView {
                        MarkdownContentView(text: content)
                            .padding(16)
                    }
                }
            }
            .navigationTitle("/\(skill.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Use in Chat") {
                        dismiss()
                        onUseInChat()
                    }
                    .fontWeight(.semibold)
                }
            }
            .task {
                content = (try? await apiClient.fetchSkillContent(path: skill.path)) ?? skill.description
                isLoading = false
            }
        }
    }
}
