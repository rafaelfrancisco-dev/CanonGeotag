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
    /// A fix must be this much more accurate than the last one sent (as a
    /// fraction of its accuracy) to count as better. GPS accuracy wobbles by
    /// a few metres between fixes, which shouldn't each cost a write.
    public static let accuracyGain = 0.75

    /// Good enough that a connecting camera doesn't need a new GPS fix.
    /// Negative accuracy marks an invalid fix.
    public static func isFresh(_ fix: GeoFix, now: Date) -> Bool {
        (0...goodAccuracy).contains(fix.horizontalAccuracy) && now.timeIntervalSince(fix.timestamp) < staleFix
    }

    /// Whether to write `fix`. A fix is skipped only if it adds nothing over
    /// the last one sent (see `addsInformation`).
    public static func shouldSend(_ fix: GeoFix, lastSent: GeoFix?, lastSentDate: Date?, now: Date,
                                  force: Bool = false) -> Bool {
        guard !force, let lastSent, let lastSentDate else { return true }
        return addsInformation(fix, over: lastSent, elapsed: now.timeIntervalSince(lastSentDate))
    }

    /// Whether `fix` tells the camera something `previous`, `elapsed` seconds
    /// older, didn't: it moved, it's clearly more accurate, or it's time to
    /// repeat the position anyway. Continuous GPS produces about one fix a
    /// second, and most add nothing.
    public static func addsInformation(_ fix: GeoFix, over previous: GeoFix, elapsed: TimeInterval) -> Bool {
        fix.distance(to: previous) >= minimumMove
            || fix.horizontalAccuracy < previous.horizontalAccuracy * accuracyGain
            || elapsed >= resendInterval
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
