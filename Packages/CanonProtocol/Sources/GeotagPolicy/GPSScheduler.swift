import Foundation
import CanonProtocol

/// Decides when GPS runs during one camera session. The session carries out
/// the commands; the decisions live here so they can be tested.
///
/// Runs are numbered. A stopped run can still report finishing after its
/// replacement has started, and that report must not be mistaken for the
/// replacement's (which would leave the new run unstoppable).
public struct GPSScheduler: Sendable {
    public enum Command: Sendable, Equatable {
        case start(run: Int, GPSAction)
        case stop(run: Int)
    }

    /// The camera accepted location. GPS runs only after that.
    public private(set) var isEnabled = false
    /// The run in progress, if any.
    public private(set) var currentRun: Int?
    private var lastRun = 0

    public init() {}

    /// The camera accepted location: start GPS if `mode` calls for it.
    public mutating func enable(mode: LocationMode, latest: GeoFix?, now: Date) -> [Command] {
        isEnabled = true
        return refresh(mode: mode, latest: latest, force: false, now: now)
    }

    /// A fix arrived. A coarse one in Balanced mode is a significant change: refine it.
    public mutating func received(_ fix: GeoFix, mode: LocationMode, now: Date) -> [Command] {
        guard FixPolicy.needsRefinement(fix, mode: mode) else { return [] }
        return refresh(mode: mode, latest: fix, force: true, now: now)
    }

    /// Stops the current run and starts whatever the new mode calls for.
    public mutating func modeChanged(to mode: LocationMode, latest: GeoFix?, now: Date) -> [Command] {
        var commands: [Command] = []
        if let currentRun {
            commands.append(.stop(run: currentRun))
            self.currentRun = nil
        }
        return commands + refresh(mode: mode, latest: latest, force: false, now: now)
    }

    /// Run `run` ended on its own. Reports from stopped runs are ignored.
    public mutating func finished(run: Int) {
        if currentRun == run { currentRun = nil }
    }

    private mutating func refresh(mode: LocationMode, latest: GeoFix?, force: Bool, now: Date) -> [Command] {
        guard isEnabled, currentRun == nil,
              let action = FixPolicy.gpsAction(mode: mode, latest: latest, force: force, now: now)
        else { return [] }
        lastRun += 1
        currentRun = lastRun
        return [.start(run: lastRun, action)]
    }
}
