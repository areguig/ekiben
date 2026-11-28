import EkibenCore
import Foundation
import UserNotifications

/// Permission is requested only when the user enables notifications in Settings.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private var edges = NotificationEdges()
    private let center: UNUserNotificationCenter?
    var reportProblem: ((String) -> Void)?
    var onOpen: ((String?) -> Void)?

    override init() {
        center = Bundle.main.bundleURL.pathExtension == "app" ? UNUserNotificationCenter.current() : nil
        super.init()
        center?.delegate = self
    }

    func requestPermission() async throws -> Bool {
        guard let center else { throw NotificationError.requiresApp }
        return try await center.requestAuthorization(options: [.alert])
    }

    func observe(_ state: Engine.State, enabled: Bool) {
        let events = edges.observe(state, enabled: enabled)
        guard let center else { return }
        for event in events {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.body
            content.userInfo = ["widget": event.widget]
            Task {
                do {
                    try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
                } catch { reportProblem?(error.localizedDescription) }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let widget = response.notification.request.content.userInfo["widget"] as? String
        Task { @MainActor [weak self] in self?.onOpen?(widget) }
        completionHandler()
    }

    enum NotificationError: Error, LocalizedError {
        case requiresApp
        var errorDescription: String? { "Run Ekiben.app from Applications to enable notifications." }
    }
}
