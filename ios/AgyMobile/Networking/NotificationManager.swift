import Foundation
import UIKit
import UserNotifications

@MainActor
final class NotificationManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    @Published var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: enabledKey)
        }
    }
    @Published var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published var armedConversationIDs: Set<String> = []

    private let enabledKey = "agymobile.notifications.enabled.v1"
    private var backgroundWatchers: [String: Task<Void, Never>] = [:]
    private var bgTaskID: UIBackgroundTaskIdentifier = .invalid

    private override init() {
        if UserDefaults.standard.object(forKey: enabledKey) == nil {
            self.notificationsEnabled = true
        } else {
            self.notificationsEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        }
        super.init()
        UNUserNotificationCenter.current().delegate = self
        Task { await refreshAuthorizationStatus() }
    }

    func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    @discardableResult
    func requestPermissionIfNeeded() async -> Bool {
        await refreshAuthorizationStatus()
        if authorizationStatus == .authorized || authorizationStatus == .provisional {
            return true
        }
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorizationStatus()
            return granted
        } catch {
            return false
        }
    }

    func beginBackgroundGracePeriod() {
        guard bgTaskID == .invalid else { return }
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "AgyMobileChatWatch") { [weak self] in
            Task { @MainActor in
                self?.endBackgroundGracePeriod()
            }
        }
    }

    func endBackgroundGracePeriod() {
        guard bgTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(bgTaskID)
        bgTaskID = .invalid
    }

    func isArmed(_ conversationID: String) -> Bool {
        armedConversationIDs.contains(conversationID)
    }

    func toggleArmed(conversationID: String, title: String, client: AgyAPIClient?) async -> Bool {
        if armedConversationIDs.contains(conversationID) {
            disarm(conversationID: conversationID)
            return false
        } else {
            let granted = await requestPermissionIfNeeded()
            if !granted { return false }
            arm(conversationID: conversationID, title: title, client: client)
            return true
        }
    }

    func arm(conversationID: String, title: String, client: AgyAPIClient?) {
        guard notificationsEnabled else { return }
        armedConversationIDs.insert(conversationID)
        startBackgroundWatcher(conversationID: conversationID, title: title, client: client)
    }

    func disarm(conversationID: String) {
        armedConversationIDs.remove(conversationID)
        backgroundWatchers[conversationID]?.cancel()
        backgroundWatchers[conversationID] = nil
        if armedConversationIDs.isEmpty {
            endBackgroundGracePeriod()
        }
    }

    private func startBackgroundWatcher(conversationID: String, title: String, client: AgyAPIClient?) {
        backgroundWatchers[conversationID]?.cancel()
        guard let client else { return }
        beginBackgroundGracePeriod()

        backgroundWatchers[conversationID] = Task { [weak self] in
            guard let self else { return }
            var sawRunning = false
            // Poll lightweight transcript status while armed so completion alerts fire even if user leaves the chat screen.
            for _ in 0..<1800 {
                if Task.isCancelled { break }
                if let tr = try? await client.fetchTranscript(conversationID: conversationID) {
                    let running = tr.isRunning == true
                    if running {
                        sawRunning = true
                    } else if sawRunning {
                        let lastReply = tr.messages.last(where: { !$0.isUser })?.content ?? "Task completed."
                        await self.notifyCompletion(
                            conversationID: conversationID,
                            title: title,
                            preview: lastReply,
                            isError: false
                        )
                        self.disarm(conversationID: conversationID)
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
    }

    func notifyCompletion(conversationID: String?, title: String, preview: String, isError: Bool) async {
        guard notificationsEnabled else { return }
        let granted = await requestPermissionIfNeeded()
        guard granted else { return }

        let content = UNMutableNotificationContent()
        content.title = isError ? "Antigravity · Error" : "Antigravity · Done"
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPreview = preview
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shortPreview = cleanPreview.count > 140 ? String(cleanPreview.prefix(140)) + "…" : cleanPreview

        if !cleanTitle.isEmpty {
            content.subtitle = cleanTitle
        }
        content.body = shortPreview.isEmpty ? "Finished working in this chat." : shortPreview
        content.sound = .default
        if let conversationID {
            content.userInfo = ["conversation_id": conversationID]
        }

        let id = "agy-done-\(conversationID ?? UUID().uuidString)-\(Int(Date().timeIntervalSince1970))"
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(req)
        AgyTheme.hapticSuccess()
    }

    func sendTestNotification() async {
        let granted = await requestPermissionIfNeeded()
        guard granted else { return }
        await notifyCompletion(
            conversationID: nil,
            title: "AgyMobile Test",
            preview: "Notifications are active. You will be alerted when Antigravity finishes working.",
            isError: false
        )
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}
