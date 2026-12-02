import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ZStack {
            RemoteWorkspaceView()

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
    }
}
