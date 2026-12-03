import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("agymobile.primaryMode") private var primaryMode: String = "remote"

    var body: some View {
        ZStack {
            if primaryMode == "native" {
                nativeShell
            } else {
                RemoteWorkspaceView(onSwitchToNative: {
                    primaryMode = "native"
                })
            }

            if let toast = appState.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .padding(.bottom, 70)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(.snappy, value: appState.toastMessage)
            }
        }
        .preferredColorScheme(appState.appearance.colorScheme)
        .task {
            if primaryMode == "native" && !appState.profiles.isEmpty {
                _ = await appState.verifyConnection()
            }
        }
    }

    @ViewBuilder
    private var nativeShell: some View {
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
}
