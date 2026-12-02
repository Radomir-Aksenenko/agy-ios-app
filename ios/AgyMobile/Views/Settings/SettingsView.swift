import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showAddServer = false
    @State private var cacheSizeBytes: Int64 = 0
    @State private var defaultCwdDraft = ""

    private let efforts = ["", "low", "medium", "high", "xhigh", "max"]
    private let modes = ["auto", "accept-edits", "plan"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Connected Servers") {
                    ForEach(appState.profiles) { profile in
                        Button {
                            Task { await appState.selectProfile(profile.id) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(profile.baseURL)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if profile.id == appState.activeProfile?.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(AgyTheme.accent)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                appState.removeProfile(profile.id)
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }

                    Button {
                        showAddServer = true
                    } label: {
                        Label("Add / Pair Server", systemImage: "plus.circle")
                    }
                }

                if let profile = appState.activeProfile {
                    Section("Connection") {
                        HStack {
                            Text("Status")
                            Spacer()
                            connectionStatusText
                        }
                        Button("Test Connection") {
                            Task {
                                let ok = await appState.verifyConnection()
                                appState.showToast(ok ? "Bridge reachable" : "Connection failed")
                            }
                        }
                    }

                    Section("Agent Defaults") {
                        if !appState.models.isEmpty {
                            Picker("Default Model", selection: Binding(
                                get: { profile.defaultModel },
                                set: { val in appState.updateActiveProfile { $0.defaultModel = val } }
                            )) {
                                Text("CLI Default").tag("")
                                ForEach(appState.models) { m in
                                    Text(m.name).tag(m.id)
                                }
                            }
                        }

                        Picker("Reasoning Effort", selection: Binding(
                            get: { profile.defaultEffort },
                            set: { val in appState.updateActiveProfile { $0.defaultEffort = val } }
                        )) {
                            ForEach(efforts, id: \.self) { e in
                                Text(e.isEmpty ? "CLI Default" : e.capitalized).tag(e)
                            }
                        }

                        Picker("Execution Mode", selection: Binding(
                            get: { profile.defaultMode },
                            set: { val in appState.updateActiveProfile { $0.defaultMode = val } }
                        )) {
                            ForEach(modes, id: \.self) { m in
                                Text(m).tag(m)
                            }
                        }

                        Toggle("Auto-Approve Tool Permissions", isOn: Binding(
                            get: { profile.skipPermissions },
                            set: { val in appState.updateActiveProfile { $0.skipPermissions = val } }
                        ))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Default Workspace Path")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("e.g. E:\\Projects", text: $defaultCwdDraft)
                                .font(.callout.monospaced())
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onSubmit {
                                    appState.updateActiveProfile { $0.defaultCwd = defaultCwdDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
                                }
                                .onChange(of: defaultCwdDraft) { _, newVal in
                                    appState.updateActiveProfile { $0.defaultCwd = newVal.trimmingCharacters(in: .whitespacesAndNewlines) }
                                }
                        }
                    }
                }

                Section("Appearance") {
                    Picker("Theme", selection: Binding(
                        get: { appState.appearance },
                        set: { appState.setAppearance($0) }
                    )) {
                        ForEach(AppAppearance.allCases) { a in
                            Text(a.rawValue).tag(a)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Storage") {
                    HStack {
                        Text("Cached Media")
                        Spacer()
                        Text(formatByteCount(cacheSizeBytes))
                            .foregroundStyle(.secondary)
                    }
                    Button("Clear Media Cache", role: .destructive) {
                        MediaCache.shared.clearCache()
                        cacheSizeBytes = MediaCache.shared.cacheSizeBytes()
                        appState.showToast("Media cache cleared")
                    }
                }

                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("1.0.0")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showAddServer) {
                ServerSetupView(isModal: true)
            }
            .onAppear {
                cacheSizeBytes = MediaCache.shared.cacheSizeBytes()
                defaultCwdDraft = appState.activeProfile?.defaultCwd ?? ""
            }
            .onChange(of: appState.activeProfileID) { _, _ in
                defaultCwdDraft = appState.activeProfile?.defaultCwd ?? ""
            }
        }
    }

    @ViewBuilder
    private var connectionStatusText: some View {
        switch appState.connectionState {
        case .connected(let host, let ms):
            Text("\(host) (\(ms)ms)")
                .foregroundStyle(AgyTheme.success)
        case .connecting:
            Text("Connecting...")
                .foregroundStyle(AgyTheme.warning)
        case .failed(let msg):
            Text(msg)
                .font(.caption)
                .foregroundStyle(AgyTheme.danger)
                .lineLimit(1)
        case .disconnected:
            Text("Disconnected")
                .foregroundStyle(.secondary)
        }
    }
}
