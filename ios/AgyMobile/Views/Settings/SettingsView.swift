import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var notificationManager: NotificationManager
    @AppStorage("agymobile.primaryMode") private var primaryMode: String = "native"
    @AppStorage("agymobile.remote.url") private var savedRemoteURL: String = "https://antigravity.google.com/"
    @State private var showAddServer = false
    @State private var cacheSizeBytes: Int64 = 0
    @State private var defaultCwdDraft = ""

    // Real Antigravity CLI/App settings draft (~/.gemini/antigravity-cli/settings.json)
    @State private var agyDraft = AntigravitySettings()
    @State private var agyLoaded = false
    @State private var isSavingAgy = false
    @State private var newAllowRule = ""
    @State private var newDenyRule = ""

    private let efforts = ["", "low", "medium", "high", "xhigh", "max"]
    private let modes = ["auto", "accept-edits", "plan"]
    private let toolPermissions = ["request-review", "proceed-in-sandbox", "always-proceed", "strict"]
    private let artifactPolicies = ["asks-for-review", "agent-decides", "always-proceed"]
    private let queuedOptions = ["queue", "send-immediately"]
    private let pickerOptions = ["none", "grouped"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("App Mode", selection: $primaryMode) {
                        Text("Native SwiftUI (Fast, Low Battery)").tag("native")
                        Text("Desktop Remote (WebView)").tag("remote")
                    }
                } header: {
                    Text("Interface Mode")
                } footer: {
                    Text("Native SwiftUI uses zero WebKit memory/battery. Switch to Desktop Remote whenever you want the exact web session.")
                }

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
                        Button("Test Connection & Sync Metadata") {
                            Task {
                                let ok = await appState.verifyConnection()
                                await appState.refreshAntigravityMetadata()
                                syncAgyDraft()
                                appState.showToast(ok ? "Synced with bridge" : "Connection failed")
                            }
                        }
                    }

                    // Live Model Quotas & Limits
                    Section {
                        QuotaSectionContent()
                        Button {
                            Task { await appState.refreshQuota(force: true) }
                        } label: {
                            HStack {
                                Label("Refresh Quotas", systemImage: "arrow.clockwise")
                                Spacer()
                                if appState.isLoadingQuota {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                        .disabled(appState.isLoadingQuota)
                    } header: {
                        Text("Model Quotas & Limits")
                    }

                    // Real Antigravity PC Settings (~/.gemini/antigravity-cli/settings.json)
                    Section {
                        Picker("Tool Permission Policy", selection: $agyDraft.toolPermission) {
                            ForEach(toolPermissions, id: \.self) { p in
                                Text(p).tag(p)
                            }
                        }

                        Picker("Artifact Review Policy", selection: $agyDraft.artifactReviewPolicy) {
                            ForEach(artifactPolicies, id: \.self) { p in
                                Text(p).tag(p)
                            }
                        }

                        Picker("Queued Messages", selection: $agyDraft.queuedMessages) {
                            ForEach(queuedOptions, id: \.self) { q in
                                Text(q).tag(q)
                            }
                        }

                        Picker("CLI Picker Grouping", selection: $agyDraft.pickerGrouping) {
                            ForEach(pickerOptions, id: \.self) { g in
                                Text(g).tag(g)
                            }
                        }

                        Toggle("Global Terminal Sandbox", isOn: $agyDraft.sandbox)
                        Toggle("Use AI Credits on Overage", isOn: $agyDraft.useG1Credits)
                        Toggle("Desktop Notifications", isOn: $agyDraft.notifications)
                        Toggle("Disable Slash in Headless", isOn: $agyDraft.disableSlashCommands)

                        Stepper("Prompt History: \(agyDraft.historySize)", value: $agyDraft.historySize, in: 100...10000, step: 500)

                        Button {
                            Task { await saveAntigravitySettings() }
                        } label: {
                            HStack {
                                Spacer()
                                if isSavingAgy {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Save to Antigravity PC Settings")
                                        .fontWeight(.semibold)
                                }
                                Spacer()
                            }
                        }
                        .disabled(isSavingAgy)
                    } header: {
                        Text("Antigravity PC Settings")
                    } footer: {
                        Text("Writes directly to ~/.gemini/antigravity-cli/settings.json on your computer.")
                    }

                    // Permission Allow / Deny Rules
                    Section("Permission Allowlist") {
                        ForEach(agyDraft.permissionAllow, id: \.self) { rule in
                            Text(rule).font(.caption.monospaced())
                        }
                        .onDelete { idxs in
                            agyDraft.permissionAllow.remove(atOffsets: idxs)
                        }
                        HStack {
                            TextField("e.g. command(git)", text: $newAllowRule)
                                .font(.caption.monospaced())
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Add") {
                                let clean = newAllowRule.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !clean.isEmpty {
                                    agyDraft.permissionAllow.append(clean)
                                    newAllowRule = ""
                                }
                            }
                            .disabled(newAllowRule.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }

                    Section("Permission Denylist") {
                        ForEach(agyDraft.permissionDeny, id: \.self) { rule in
                            Text(rule).font(.caption.monospaced())
                        }
                        .onDelete { idxs in
                            agyDraft.permissionDeny.remove(atOffsets: idxs)
                        }
                        HStack {
                            TextField("e.g. command(rm -rf)", text: $newDenyRule)
                                .font(.caption.monospaced())
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Add") {
                                let clean = newDenyRule.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !clean.isEmpty {
                                    agyDraft.permissionDeny.append(clean)
                                    newDenyRule = ""
                                }
                            }
                            .disabled(newDenyRule.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }

                    Section("Mobile Session Defaults") {
                        if !appState.models.isEmpty {
                            Picker("Default Model / Orchestrator", selection: Binding(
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

                        Toggle("Sandbox New Sessions", isOn: Binding(
                            get: { profile.defaultSandbox },
                            set: { val in appState.updateActiveProfile { $0.defaultSandbox = val } }
                        ))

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
                                .onChange(of: defaultCwdDraft) { _, newVal in
                                    appState.updateActiveProfile { $0.defaultCwd = newVal.trimmingCharacters(in: .whitespacesAndNewlines) }
                                }
                        }
                    }
                }

                Section("Notifications") {
                    Toggle("Notify When Chat Finishes", isOn: $notificationManager.notificationsEnabled)
                        .onChange(of: notificationManager.notificationsEnabled) { _, on in
                            if on {
                                Task { _ = await notificationManager.requestPermissionIfNeeded() }
                            }
                        }

                    Button("Send Test Notification") {
                        Task {
                            await notificationManager.sendTestNotification()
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
                        Text("2.0.0")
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
                syncAgyDraft()
            }
            .onChange(of: appState.agySettings) { _, _ in
                syncAgyDraft()
            }
            .onChange(of: appState.activeProfileID) { _, _ in
                defaultCwdDraft = appState.activeProfile?.defaultCwd ?? ""
            }
            .task {
                if appState.agySettings == nil {
                    await appState.refreshAntigravityMetadata()
                    syncAgyDraft()
                }
            }
        }
    }

    private func syncAgyDraft() {
        if let s = appState.agySettings {
            agyDraft = s
            agyLoaded = true
        }
    }

    private func saveAntigravitySettings() async {
        guard let client = appState.apiClient else { return }
        isSavingAgy = true
        do {
            let saved = try await client.updateAntigravitySettings(agyDraft)
            appState.agySettings = saved
            agyDraft = saved
            AgyTheme.hapticSuccess()
            appState.showToast("Antigravity PC settings saved")
        } catch {
            appState.showToast(error.localizedDescription)
        }
        isSavingAgy = false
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
