import Foundation
import GeotagPolicy

/// The camera this phone geotags for.
nonisolated struct PairedCamera: Equatable, Sendable {
    let id: UUID
    let name: String
}

/// Settings kept across launches, in `UserDefaults`.
struct AppSettings {
    private let defaults: UserDefaults

    private enum Keys {
        static let mode = "locationMode"
        static let cameraID = "cameraID"
        static let cameraName = "cameraName"
        static let appID = "appIdentity"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var mode: LocationMode {
        get { defaults.string(forKey: Keys.mode).flatMap(LocationMode.init) ?? .hybrid }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Keys.mode) }
    }

    var camera: PairedCamera? {
        get {
            guard let id = defaults.string(forKey: Keys.cameraID).flatMap(UUID.init) else { return nil }
            return PairedCamera(id: id, name: defaults.string(forKey: Keys.cameraName) ?? "Camera")
        }
        nonmutating set {
            defaults.set(newValue?.id.uuidString, forKey: Keys.cameraID)
            defaults.set(newValue?.name, forKey: Keys.cameraName)
        }
    }

    /// Persistent 16-byte identity the camera uses to recognise this phone.
    var appID: UUID {
        if let id = defaults.string(forKey: Keys.appID).flatMap(UUID.init) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: Keys.appID)
        return id
    }
}
