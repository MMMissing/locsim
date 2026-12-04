import Foundation
import UIKit
@preconcurrency import UserNotifications

/// Notifications for what happens while the app under test is in front: the simulation ended,
/// or a route rests and may go on later. Made on the device; nothing is sent for them.
@MainActor
enum Notifier {
    private static let ended = "simulationEnded"
    private static let paused = "routePaused"
    private static let breakOver = "routeBreakOver"

    /// Asks once; iOS shows its question only while nothing was decided, or after quiet delivery.
    static func askOnce() {
        guard !Demo.isOn else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .notDetermined || status == .provisional else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    /// LocSim gave up in the background; the app under test sees the real location again.
    static func simulationEnded(code: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let body = String(localized: "LocSim could not reach this iPhone in the background, so the real location is back. Open LocSim to set it again.")
        post(ended, title: String(localized: "Simulated Location Ended"), body: "\(body) (\(code))")
    }

    /// The route rests after an hour of movement; another notification says when it may go on.
    static func routePaused(restLeft: TimeInterval) {
        if UIApplication.shared.applicationState != .active {
            post(paused, title: String(localized: "Route Paused"), body: RouteText.restHint(restLeft))
        }
        guard restLeft > 0 else { return }
        post(breakOver, title: String(localized: "Break Over"),
             body: String(localized: "Routes can move again. Open LocSim to go on."),
             after: restLeft)
    }

    /// A route moves again, or a new one started: the break is over already.
    static func cancelBreakOver() {
        let id = breakOver
        withCenter { $0.removePendingNotificationRequests(withIdentifiers: [id]) }
    }

    /// The app shows the state itself once it is in front.
    static func removeDelivered() {
        let ids = [ended, paused, breakOver]
        withCenter { $0.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    static func post(_ id: String, title: String, body: String, sound: Bool = true, after seconds: TimeInterval? = nil) {
        withCenter { center in
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if sound { content.sound = .default }
            let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0), repeats: false) }
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    // In order, on one queue.
    nonisolated private static let queue = DispatchQueue(label: "com.rockykln.locsim.notifications", qos: .utility)

    /// The notification center can wait a long time for its system service, e.g. right after a
    /// restart; on the main thread that kept the first frame of the app white.
    nonisolated static func withCenter(_ work: @escaping @Sendable (UNUserNotificationCenter) -> Void) {
        queue.async { work(UNUserNotificationCenter.current()) }
    }
}
