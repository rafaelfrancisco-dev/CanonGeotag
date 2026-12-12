public enum LocationMode: String, CaseIterable, Identifiable, Sendable {
    /// Significant changes, plus a short GPS fix when the camera connects or asks.
    case hybrid
    /// Significant changes only: lowest battery, roughly 500 m accuracy.
    case significantOnly
    /// Full GPS while the camera is connected.
    case continuous

    public var id: Self { self }

    public var title: String {
        switch self {
        case .hybrid: "Balanced"
        case .significantOnly: "Battery saver"
        case .continuous: "Precise"
        }
    }

    public var summary: String {
        switch self {
        case .hybrid: "Low-power tracking, with a short GPS fix when the camera connects or you've moved."
        case .significantOnly: "Low-power tracking only. Accuracy is about 500 m."
        case .continuous: "GPS stays on while the camera is connected. Uses the most battery."
        }
    }
}
