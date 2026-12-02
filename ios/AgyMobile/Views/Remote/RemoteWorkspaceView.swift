import SwiftUI
import UIKit

struct RemoteWorkspaceView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var notificationManager: NotificationManager

    @StateObject private var controller = RemoteWebController()

    @AppStorage("agymobile.remote.url") private var savedRemoteURL: String = "https://antigravity.google.com/"
    @AppStorage("agymobile.remote.performanceMode") private var performanceMode: Bool = true
    @AppStorage("agymobile.remote.compactMobile") private var compactMobile: Bool = true
    @AppStorage("agymobile.remote.zoomPercent.v2") private var zoomPercent: Int = 100
    @AppStorage("agymobile.remote.desktopUA") private var desktopUserAgent: Bool = false

    // Hidden by default for 100% clean edge-to-edge UI; shake the phone to toggle!
    @State private var showTopBar = false
    @State private var showRemoteSettings = false
    @State private var showBridgeMode = false

    private let charcoalBg = Color(red: 28.0/255.0, green: 29.0/255.0, blue: 31.0/255.0)

    var body: some View {
        ZStack(alignment: .top) {
            charcoalBg.ignoresSafeArea()

            VStack(spacing: 0) {
                if controller.isLoading && controller.estimatedProgress < 1.0 {
                    ProgressView(value: controller.estimatedProgress)
                        .tint(AgyTheme.accent)
                        .frame(height: 2)
                }

                RemoteWebView(
                    controller: controller,
                    initialURL: savedRemoteURL.isEmpty ? "https://antigravity.google.com/" : savedRemoteURL,
                    performanceMode: performanceMode,
                    compactMobile: compactMobile,
                    zoomPercent: zoomPercent,
                    desktopUserAgent: desktopUserAgent
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(edges: .bottom)
            }

            if showTopBar {
                topControlBar
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if let dl = controller.downloadStatus {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(.white)
                        Text(dl)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.84), in: Capsule())
                    .padding(.bottom, 24)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .agyDeviceDidShake)) { _ in
            withAnimation(.snappy(duration: 0.22)) {
                showTopBar.toggle()
            }
            AgyTheme.hapticMedium()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                controller.setSuspendedForBackground(true)
            case .active:
                controller.setSuspendedForBackground(false)
            default:
                break
            }
        }
        .sheet(isPresented: $controller.showMediaGallery) {
            RemoteMediaSheet(items: controller.extractedMedia)
        }
        .sheet(isPresented: Binding(
            get: { controller.downloadedFileURL != nil },
            set: { if !$0 { controller.downloadedFileURL = nil } }
        )) {
            if let url = controller.downloadedFileURL {
                ShareSheet(items: [url])
            }
        }
        .sheet(isPresented: $showRemoteSettings) {
            RemoteSettingsSheet(
                savedURL: $savedRemoteURL,
                performanceMode: $performanceMode,
                compactMobile: $compactMobile,
                zoomPercent: $zoomPercent,
                desktopUserAgent: $desktopUserAgent,
                currentURL: controller.currentURL,
                onLoadURL: { url in
                    savedRemoteURL = url
                    controller.load(url)
                },
                onOpenBridge: {
                    showRemoteSettings = false
                    showTopBar = false
                    showBridgeMode = true
                }
            )
        }
        .fullScreenCover(isPresented: $showBridgeMode) {
            BridgeCompanionShell(onClose: { showBridgeMode = false })
                .environmentObject(appState)
                .environmentObject(notificationManager)
        }
        .task {
            _ = await notificationManager.requestPermissionIfNeeded()
        }
    }

    private var topControlBar: some View {
        HStack(spacing: 8) {
            Button {
                controller.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(controller.canGoBack ? .primary : .tertiary)
                    .frame(width: 30, height: 30)
            }
            .disabled(!controller.canGoBack)

            Button {
                controller.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(controller.canGoForward ? .primary : .tertiary)
                    .frame(width: 30, height: 30)
            }
            .disabled(!controller.canGoForward)

            Button {
                showRemoteSettings = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(AgyTheme.success)
                        .frame(width: 7, height: 7)
                    Text(controller.pageTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(AgyTheme.bgSecondary, in: Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                controller.extractChatMedia()
                AgyTheme.hapticLight()
            } label: {
                if controller.isExtractingMedia {
                    ProgressView().controlSize(.small)
                        .frame(width: 30, height: 30)
                } else {
                    Image(systemName: "photo.stack")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 30, height: 30)
                }
            }

            Button {
                controller.reload()
                AgyTheme.hapticLight()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 30, height: 30)
            }

            Menu {
                Button {
                    controller.load(savedRemoteURL)
                } label: {
                    Label("Go to Saved Instance", systemImage: "house")
                }

                Button {
                    showTopBar = false
                    showBridgeMode = true
                } label: {
                    Label("Native Bridge & Quotas", systemImage: "cpu")
                }

                Divider()

                Button {
                    showRemoteSettings = true
                } label: {
                    Label("Settings & Instance URL", systemImage: "slider.horizontal.3")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 30, height: 30)
            }

            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    showTopBar = false
                }
                AgyTheme.hapticLight()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AgyTheme.border, lineWidth: 0.7)
        )
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .padding(.horizontal, 10)
        .padding(.top, 4)
    }
}

private struct RemoteSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var notificationManager: NotificationManager

    @Binding var savedURL: String
    @Binding var performanceMode: Bool
    @Binding var compactMobile: Bool
    @Binding var zoomPercent: Int
    @Binding var desktopUserAgent: Bool

    let currentURL: String
    let onLoadURL: (String) -> Void
    let onOpenBridge: () -> Void

    @State private var urlDraft: String = ""
    @State private var clearingCache = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://antigravity.google.com/r/...", text: $urlDraft)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.callout.monospaced())

                    Button("Save & Open Instance URL") {
                        let clean = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty {
                            onLoadURL(clean)
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)

                    if !currentURL.isEmpty && currentURL != savedURL {
                        Button("Use Current Page as Home URL") {
                            urlDraft = currentURL
                            savedURL = currentURL
                            appState.showToast("Saved home URL")
                        }
                    }

                    Button("Paste URL from Clipboard") {
                        if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !clip.isEmpty {
                            urlDraft = clip
                        }
                    }
                } header: {
                    Text("Desktop Remote Control URL")
                } footer: {
                    Text("Shake your iPhone anytime to show or hide the top control bar.")
                }

                Section {
                    Toggle("Battery & Performance Mode", isOn: $performanceMode)
                    Toggle("Compact Scrollbars", isOn: $compactMobile)
                    Stepper("Native Page Scale: \(zoomPercent)%", value: $zoomPercent, in: 75...120, step: 5)
                    Toggle("Desktop User-Agent (iPad/Mac View)", isOn: $desktopUserAgent)
                } header: {
                    Text("Speed, Battery & Scale")
                } footer: {
                    Text("Uses native WebKit pageZoom (no white borders), disables heavy backdrop-blurs and data-detector scans, and suspends background media to save battery.")
                }

                Section("Notifications") {
                    Toggle("Notify When Desktop Finishes", isOn: $notificationManager.notificationsEnabled)
                    Button("Send Test Notification") {
                        Task { await notificationManager.sendTestNotification() }
                    }
                }

                Section("Optional Local Bridge") {
                    Button {
                        onOpenBridge()
                    } label: {
                        Label("Open Native Bridge (Quotas, MCP, Plugins, Files)", systemImage: "cpu.fill")
                    }
                }

                Section("Session & Cache") {
                    Button(role: .destructive) {
                        Task {
                            clearingCache = true
                            await RemoteWebController.clearWebData()
                            clearingCache = false
                            onLoadURL(savedURL)
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Text("Clear Web Cache & Sign Out of Google")
                            Spacer()
                            if clearingCache { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(clearingCache)
                }
            }
            .navigationTitle("Desktop Remote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                urlDraft = savedURL
            }
        }
    }
}

private struct BridgeCompanionShell: View {
    @EnvironmentObject private var appState: AppState
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onClose) {
                    Label("Back to Desktop Remote", systemImage: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
                Text("Local Bridge")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }

            if appState.profiles.isEmpty {
                ServerSetupView(isModal: false)
            } else {
                TabView(selection: $appState.selectedTab) {
                    ConversationsListView()
                        .tabItem {
                            Label("Chats", systemImage: "bubble.left.and.bubble.right.fill")
                        }
                        .tag(0)

                    OrchestratorView()
                        .tabItem {
                            Label("Orchestrator", systemImage: "cpu.fill")
                        }
                        .tag(1)

                    CustomizationsView()
                        .tabItem {
                            Label("Custom", systemImage: "puzzlepiece.extension.fill")
                        }
                        .tag(2)

                    SettingsView()
                        .tabItem {
                            Label("Settings", systemImage: "slider.horizontal.3")
                        }
                        .tag(3)
                }
                .tint(AgyTheme.accent)
            }
        }
        .task {
            if !appState.profiles.isEmpty {
                _ = await appState.verifyConnection()
            }
        }
    }
}
