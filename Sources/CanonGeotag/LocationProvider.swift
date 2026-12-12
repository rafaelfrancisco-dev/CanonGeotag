import CoreLocation
import Observation
import CanonProtocol
import GeotagPolicy

/// Supplies `GeoFix`es from significant-location-change monitoring (on while
/// a camera is paired; it also relaunches the app in the background) and from
/// on-demand GPS via `CLLocationUpdate.liveUpdates`.
@Observable
final class LocationProvider: NSObject {
    private(set) var authorization: CLAuthorizationStatus
    private(set) var isPrecise = true
    private(set) var latest: GeoFix?
    /// GPS runs in progress. A cancelled run can still be winding down when
    /// its replacement starts, so this counts rather than flags.
    private var gpsRuns = 0
    var isUsingGPS: Bool { gpsRuns > 0 }

    /// Every fix from every source, in order. Single consumer.
    @ObservationIgnored let fixes: AsyncStream<GeoFix>
    @ObservationIgnored private let fixContinuation: AsyncStream<GeoFix>.Continuation
    @ObservationIgnored private let manager = CLLocationManager()
    /// Held while tracking: declares that we need Always authorization and
    /// keeps background `liveUpdates` working (iOS 18+).
    @ObservationIgnored private var serviceSession: CLServiceSession?
    /// A camera is paired, so its position matters even in the background.
    @ObservationIgnored private var isTracking = false

    override init() {
        (fixes, fixContinuation) = AsyncStream.makeStream(of: GeoFix.self, bufferingPolicy: .bufferingNewest(16))
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        isPrecise = manager.accuracyAuthorization == .fullAccuracy
    }

    var isAuthorizedAlways: Bool { authorization == .authorizedAlways }

    /// Runs significant-change monitoring while a camera is paired, and stops
    /// it otherwise. Call on every launch, including background relaunches for
    /// a queued location event, and whenever the paired camera changes.
    func setTracking(_ tracking: Bool) {
        isTracking = tracking
        if tracking {
            manager.allowsBackgroundLocationUpdates = true
            manager.pausesLocationUpdatesAutomatically = false
            if authorization != .notDetermined { requestAuthorization() }
            if let location = manager.location { publish(location) }
        } else {
            serviceSession?.invalidate()
            serviceSession = nil
        }
        updateSignificantChanges()
    }

    /// Declares the Always requirement. Core Location shows When In Use first
    /// and the Always upgrade afterwards; call from a user action.
    func requestAuthorization() {
        if serviceSession == nil {
            serviceSession = CLServiceSession(authorization: .always)
        }
    }

    /// Runs GPS until a fix within `accuracy` metres arrives or `limit` passes.
    func preciseFix(accuracy: CLLocationAccuracy = 30, limit: Duration = .seconds(20)) async {
        gpsRuns += 1
        defer { gpsRuns -= 1 }
        let updates = Task {
            do {
                for try await update in CLLocationUpdate.liveUpdates(.otherNavigation) {
                    guard let location = update.location else { continue }
                    publish(location)
                    // Negative accuracy marks an invalid location.
                    if (0...accuracy).contains(location.horizontalAccuracy) { return }
                }
            } catch {}
        }
        let deadline = Task {
            try? await Task.sleep(for: limit)
            updates.cancel()
        }
        await withTaskCancellationHandler {
            await updates.value
        } onCancel: {
            updates.cancel()
        }
        deadline.cancel()
    }

    /// Streams GPS fixes until the calling task is cancelled. GPS reports
    /// about once a second; only fixes that tell the camera something new
    /// (see `FixPolicy.addsInformation`) are published.
    func continuousUpdates() async {
        gpsRuns += 1
        defer { gpsRuns -= 1 }
        do {
            for try await update in CLLocationUpdate.liveUpdates(.otherNavigation) {
                if let location = update.location { publish(location, onlyIfNew: true) }
            }
        } catch {}
    }

    private func updateSignificantChanges() {
        guard CLLocationManager.significantLocationChangeMonitoringAvailable() else { return }
        let authorized = authorization == .authorizedAlways || authorization == .authorizedWhenInUse
        if isTracking, authorized {
            manager.startMonitoringSignificantLocationChanges()
        } else {
            manager.stopMonitoringSignificantLocationChanges()
        }
    }

    private func authorizationChanged(_ status: CLAuthorizationStatus, precise: Bool) {
        authorization = status
        isPrecise = precise
        updateSignificantChanges()
    }

    /// Makes `location` the latest fix unless it's invalid or older than the
    /// latest, or, with `onlyIfNew`, adds nothing to it.
    private func publish(_ location: CLLocation, onlyIfNew: Bool = false) {
        let fix = GeoFix(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
            horizontalAccuracy: location.horizontalAccuracy,
            timestamp: location.timestamp
        )
        guard fix.isValid else { return }
        if let latest {
            let elapsed = fix.timestamp.timeIntervalSince(latest.timestamp)
            if elapsed < 0 { return }
            if onlyIfNew, !FixPolicy.addsInformation(fix, over: latest, elapsed: elapsed) { return }
        }
        latest = fix
        fixContinuation.yield(fix)
    }
}

// CLLocationManagerDelegate is nonisolated, so its witnesses must be too.
// Values are extracted synchronously, then handed to the main actor.
extension LocationProvider: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        let precise = manager.accuracyAuthorization == .fullAccuracy
        Task { @MainActor in self.authorizationChanged(status, precise: precise) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in for location in locations { self.publish(location) } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}
}

extension GeoFix {
    private static let coordinateFormat = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(5))

    /// "38.72230, -9.13930"
    var coordinateText: String {
        "\(latitude.formatted(Self.coordinateFormat)), \(longitude.formatted(Self.coordinateFormat))"
    }
}
