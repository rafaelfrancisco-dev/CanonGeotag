import Foundation
import Observation
import UIKit
import GeotagPolicy

/// Tracks whether the paired camera's time zone setting still matches the phone.
///
/// Location packets carry absolute UTC time, so geotags are always correct.
/// The camera's own clock and time zone (EXIF `DateTimeOriginal`/`OffsetTime`)
/// can't be set over Bluetooth, though, so after travelling or a daylight
/// saving change the user has to update *Date/Time/Zone* on the camera. This
/// detects that and reminds them.
@Observable
final class TimeZoneMonitor {
    /// UTC offset the camera is assumed to be set to; `nil` when no camera is paired.
    private(set) var cameraOffset: Int?
    private(set) var phoneZone = TimeZone.current
    /// Stored, not derived from `phoneZone`: a daylight saving change keeps the
    /// zone but changes the offset, and views must still update.
    private(set) var phoneOffset = TimeZone.current.secondsFromGMT()

    var needsCameraUpdate: Bool {
        TimeZonePolicy.needsCameraUpdate(cameraOffset: cameraOffset, phoneOffset: phoneOffset)
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let notifier: Notifier

    private enum Keys {
        static let cameraOffset = "cameraTimeZoneOffset"
        static let notifiedOffset = "notifiedTimeZoneOffset"
    }

    init(notifier: Notifier) {
        self.notifier = notifier
        cameraOffset = defaults.object(forKey: Keys.cameraOffset) as? Int
    }

    /// The camera is set to the phone's zone: at pairing, or after the user updates it.
    func markCameraMatchesPhone() {
        refreshPhoneZone()
        setCameraOffset(phoneOffset)
    }

    func forgetCamera() {
        setCameraOffset(nil)
    }

    /// Checks at launch (including background relaunches) and whenever the
    /// time zone changes. `significantTimeChangeNotification` is also delivered
    /// on resume if the change happened while the app was suspended, e.g. when
    /// a significant location change wakes it after a flight.
    func monitor() async {
        await check()
        async let zoneChanges: Void = checkOnEach(.NSSystemTimeZoneDidChange)
        async let timeChanges: Void = checkOnEach(UIApplication.significantTimeChangeNotification)
        _ = await (zoneChanges, timeChanges)
    }

    private func checkOnEach(_ name: Notification.Name) async {
        for await _ in NotificationCenter.default.notifications(named: name) {
            await check()
        }
    }

    /// Notifies once per new offset. The offset counts as notified only once
    /// the notification is added, so a reminder isn't lost while notifications
    /// aren't allowed yet.
    private func check() async {
        refreshPhoneZone()
        let offset = phoneOffset
        let notified = defaults.object(forKey: Keys.notifiedOffset) as? Int
        guard TimeZonePolicy.shouldNotify(cameraOffset: cameraOffset, phoneOffset: offset, notifiedOffset: notified)
        else { return }
        let body = "Your phone is now on \(Self.city(phoneZone)) time (\(TimeZonePolicy.offsetText(offset))). "
            + "On the camera, open Date/Time/Zone so photo times stay correct. Locations are unaffected."
        if await notifier.showTimeZoneReminder(body: body) {
            defaults.set(offset, forKey: Keys.notifiedOffset)
        }
    }

    private func refreshPhoneZone() {
        let current = TimeZone.current
        if current != phoneZone { phoneZone = current }
        let offset = current.secondsFromGMT()
        if offset != phoneOffset { phoneOffset = offset }
    }

    private func setCameraOffset(_ offset: Int?) {
        cameraOffset = offset
        defaults.set(offset, forKey: Keys.cameraOffset)
        defaults.removeObject(forKey: Keys.notifiedOffset)
    }

    // MARK: Formatting

    /// Localized city for a zone, e.g. "Lisbon".
    static func city(_ zone: TimeZone) -> String {
        Date.now.formatted(Date.FormatStyle(timeZone: zone).timeZone(.exemplarLocation))
    }
}
