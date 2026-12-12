import UserNotifications

/// Posts the app's local notifications. iOS shows them only while the app
/// isn't in the foreground, where the same information is on screen.
final class Notifier {
    private let center = UNUserNotificationCenter.current()
    /// Whether the connected notification should be showing. Adding is
    /// asynchronous, so the camera can disconnect before it lands.
    private var wantsConnected = false

    private enum ID {
        static let connected = "cameraConnected"
        static let timeZone = "timezone"
    }

    func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// Confirms the camera is connected and tagging photos. Replaces the
    /// previous connection's notification.
    func showConnected(cameraName: String) {
        wantsConnected = true
        Task {
            _ = await add(ID.connected, title: "\(cameraName) connected",
                          body: "Geotagging is on. Photos will be tagged with your location.")
            if !wantsConnected { clearConnected() }
        }
    }

    /// Removes the connected notification, so it never claims geotagging is
    /// on when it isn't.
    func clearConnected() {
        wantsConnected = false
        center.removeDeliveredNotifications(withIdentifiers: [ID.connected])
    }

    /// Returns whether the reminder was posted (notifications may not be allowed yet).
    func showTimeZoneReminder(body: String) async -> Bool {
        await add(ID.timeZone, title: "Update your camera's time zone", body: body)
    }

    private func add(_ id: String, title: String, body: String) async -> Bool {
        guard await center.notificationSettings().authorizationStatus == .authorized else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }
}
