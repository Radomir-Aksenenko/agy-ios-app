import SwiftUI

@main
struct AgyMobileApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var notificationManager = NotificationManager.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environmentObject(notificationManager)
                .onOpenURL { url in
                    Task {
                        await appState.handleDeepLink(url)
                    }
                }
        }
    }
}
