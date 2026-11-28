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
    var onOpenInbox: ((UUID) -> Void)?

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

    func inbox(_ item: InboxItem, enabled: Bool) {
        guard enabled, let center else { return }
        let content = UNMutableNotificationContent()
        content.title = item.report.title
        content.body = item.report.body.map { String($0.prefix(240)) } ?? item.report.source ?? "New inbox report"
        content.userInfo = ["inbox": item.id.uuidString]
        Task {
            do { try await center.add(UNNotificationRequest(identifier: "inbox-" + item.id.uuidString, content: content, trigger: nil)) }
            catch { reportProblem?(error.localizedDescription) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let widget = response.notification.request.content.userInfo["widget"] as? String
        let inbox = (response.notification.request.content.userInfo["inbox"] as? String).flatMap(UUID.init(uuidString:))
        Task { @MainActor [weak self] in
            if let inbox { self?.onOpenInbox?(inbox) } else { self?.onOpen?(widget) }
        }
        completionHandler()
    }

    enum NotificationError: Error, LocalizedError {
        case requiresApp
        var errorDescription: String? { "Run Ekiben.app from Applications to enable notifications." }
    }
}
