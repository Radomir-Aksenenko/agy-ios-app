import SwiftUI

@main
struct AgyMobileApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .onOpenURL { url in
                    Task {
                        await appState.handleDeepLink(url)
                    }
                }
        }
    }
}
