/// When to remind the user to update the camera's Date/Time/Zone setting.
/// Offsets are seconds from UTC.
public enum TimeZonePolicy {
    /// The camera's assumed zone differs from the phone's. `cameraOffset` is
    /// `nil` when no camera is paired.
    public static func needsCameraUpdate(cameraOffset: Int?, phoneOffset: Int) -> Bool {
        cameraOffset.map { $0 != phoneOffset } ?? false
    }

    /// Remind once per new offset: not again for the offset already notified.
    public static func shouldNotify(cameraOffset: Int?, phoneOffset: Int, notifiedOffset: Int?) -> Bool {
        needsCameraUpdate(cameraOffset: cameraOffset, phoneOffset: phoneOffset) && notifiedOffset != phoneOffset
    }

    /// "UTC+5:30", matching the camera's Date/Time/Zone menu (Foundation would say "GMT").
    public static func offsetText(_ seconds: Int) -> String {
        let minutes = abs(seconds) / 60
        let text = "UTC\(seconds < 0 ? "−" : "+")\(minutes / 60)"
        guard minutes % 60 != 0 else { return text }
        let rest = minutes % 60
        return text + ":" + (rest < 10 ? "0" : "") + String(rest)
    }
}
