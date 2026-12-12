import CoreLocation
import Foundation
import CanonProtocol

/// GPS work to start while the camera is accepting location.
public enum GPSAction: Sendable, Equatable {
    /// Run GPS until one good fix arrives or a time limit passes.
    case preciseFix
    /// Stream GPS fixes until the session ends.
    case continuous
}

/// Which fixes are worth sending to the camera, and when to turn on GPS.
public enum FixPolicy {
    /// Fixes at least this accurate (metres) count as good.
    public static let goodAccuracy = 100.0
    /// Fixes older than this aren't fresh.
    public static let staleFix: TimeInterval = 5 * 60
    /// Smaller moves than this (metres) aren't worth a new packet.
    public static let minimumMove = 15.0
    /// Resend the position at least this often, even when it hasn't changed.
    public static let resendInterval: TimeInterval = 60

    /// Good enough that a connecting camera doesn't need a new GPS fix.
    public static func isFresh(_ fix: GeoFix, now: Date) -> Bool {
        fix.horizontalAccuracy <= goodAccuracy && now.timeIntervalSince(fix.timestamp) < staleFix
    }

    /// Whether to write `fix`. A fix is skipped only if it adds nothing over
    /// the last one sent (continuous GPS produces about one fix per second):
    /// it's close by, no more accurate, and the last send was recent.
    public static func shouldSend(_ fix: GeoFix, lastSent: GeoFix?, lastSentDate: Date?, now: Date,
                                  force: Bool = false) -> Bool {
        guard !force, let lastSent, let lastSentDate else { return true }
        return fix.distance(to: lastSent) >= minimumMove
            || fix.horizontalAccuracy < lastSent.horizontalAccuracy
            || now.timeIntervalSince(lastSentDate) >= resendInterval
    }

    /// A coarse fix in Balanced mode is a significant change: refine it with GPS.
    public static func needsRefinement(_ fix: GeoFix, mode: LocationMode) -> Bool {
        mode == .hybrid && fix.horizontalAccuracy > goodAccuracy
    }

    /// The GPS work `mode` calls for, or `nil` for none. In Balanced mode a
    /// fresh fix is enough unless `force` is set.
    public static func gpsAction(mode: LocationMode, latest: GeoFix?, force: Bool = false,
                                 now: Date) -> GPSAction? {
        switch mode {
        case .significantOnly:
            nil
        case .hybrid where !force && latest.map({ isFresh($0, now: now) }) == true:
            nil
        case .hybrid:
            .preciseFix
        case .continuous:
            .continuous
        }
    }
}

extension GeoFix {
    /// Metres between the two positions, ignoring altitude.
    public func distance(to other: GeoFix) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}
