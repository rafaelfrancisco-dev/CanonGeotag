import Foundation
import Testing
import CanonProtocol
@testable import GeotagPolicy

private let now = Date(timeIntervalSince1970: 1_760_000_000)

/// A fix in Lisbon, `latOffset` degrees north (0.0001° ≈ 11 m).
private func fix(latOffset: Double = 0, accuracy: Double = 10, age: TimeInterval = 0) -> GeoFix {
    GeoFix(latitude: 38.7223 + latOffset, longitude: -9.1393, altitude: 50,
           horizontalAccuracy: accuracy, timestamp: now.addingTimeInterval(-age))
}

@Suite struct SendingTests {
    let last = fix()

    @Test func firstFixIsSent() {
        #expect(FixPolicy.shouldSend(fix(), lastSent: nil, lastSentDate: nil, now: now))
        #expect(FixPolicy.shouldSend(fix(), lastSent: last, lastSentDate: nil, now: now))
    }

    @Test(arguments: [(0.000130, false), (0.000140, true)]) // ~14.4 m, ~15.6 m
    func minimumMoveBoundary(latOffset: Double, sends: Bool) {
        let next = fix(latOffset: latOffset)
        #expect(FixPolicy.shouldSend(next, lastSent: last, lastSentDate: now, now: now) == sends)
    }

    @Test func addsInformationMatchesSendRule() {
        #expect(!FixPolicy.addsInformation(fix(accuracy: 9), over: last, elapsed: 1))
        #expect(FixPolicy.addsInformation(fix(latOffset: 0.0002), over: last, elapsed: 1))
        #expect(FixPolicy.addsInformation(last, over: last, elapsed: 60))
    }

    @Test func forceAlwaysSends() {
        #expect(FixPolicy.shouldSend(last, lastSent: last, lastSentDate: now, now: now, force: true))
    }

    @Test func closeNoBetterRecentFixIsSkipped() {
        let next = fix(latOffset: 0.0001, accuracy: 10) // ~11 m
        #expect(!FixPolicy.shouldSend(next, lastSent: last, lastSentDate: now.addingTimeInterval(-30), now: now))
    }

    @Test func movingFarEnoughSends() {
        let next = fix(latOffset: 0.0002) // ~22 m
        #expect(FixPolicy.shouldSend(next, lastSent: last, lastSentDate: now, now: now))
    }

    @Test func betterAccuracySends() {
        #expect(FixPolicy.shouldSend(fix(accuracy: 5), lastSent: last, lastSentDate: now, now: now))
    }

    @Test func accuracyJitterIsSkipped() {
        // GPS accuracy wobbles a little between fixes while standing still.
        #expect(!FixPolicy.shouldSend(fix(accuracy: 9), lastSent: last, lastSentDate: now, now: now))
    }

    @Test(arguments: [(59.0, false), (60.0, true), (300.0, true)])
    func resendsAfterInterval(elapsed: TimeInterval, sends: Bool) {
        #expect(FixPolicy.shouldSend(last, lastSent: last, lastSentDate: now.addingTimeInterval(-elapsed),
                                     now: now) == sends)
    }
}

@Suite struct LocationTests {
    @Test(arguments: [
        (100.0, 0.0, true),
        (100.1, 0.0, false),
        (10.0, 299.0, true),
        (10.0, 300.0, false),
    ])
    func freshness(accuracy: Double, age: TimeInterval, fresh: Bool) {
        #expect(FixPolicy.isFresh(fix(accuracy: accuracy, age: age), now: now) == fresh)
    }

    @Test func invalidAccuracyIsNotFresh() {
        #expect(!FixPolicy.isFresh(fix(accuracy: -1), now: now))
    }

    @Test func batterySaverNeverUsesGPS() {
        #expect(FixPolicy.gpsAction(mode: .significantOnly, latest: nil, now: now) == nil)
        #expect(FixPolicy.gpsAction(mode: .significantOnly, latest: fix(accuracy: 500), force: true, now: now) == nil)
    }

    @Test func balancedSkipsGPSWithFreshFixUnlessForced() {
        #expect(FixPolicy.gpsAction(mode: .hybrid, latest: fix(), now: now) == nil)
        #expect(FixPolicy.gpsAction(mode: .hybrid, latest: fix(), force: true, now: now) == .preciseFix)
    }

    @Test(arguments: [nil, fix(age: 600), fix(accuracy: 500)])
    func balancedGetsGPSFixWithoutGoodFix(latest: GeoFix?) {
        #expect(FixPolicy.gpsAction(mode: .hybrid, latest: latest, now: now) == .preciseFix)
    }

    @Test func preciseRunsContinuousGPS() {
        #expect(FixPolicy.gpsAction(mode: .continuous, latest: fix(), now: now) == .continuous)
    }

    @Test func onlyCoarseBalancedFixesNeedRefinement() {
        #expect(FixPolicy.needsRefinement(fix(accuracy: 500), mode: .hybrid))
        #expect(!FixPolicy.needsRefinement(fix(accuracy: 100), mode: .hybrid))
        #expect(!FixPolicy.needsRefinement(fix(accuracy: 500), mode: .significantOnly))
        #expect(!FixPolicy.needsRefinement(fix(accuracy: 500), mode: .continuous))
    }

    @Test func distance() {
        // 0.001° of latitude is about 111 m.
        let metres = fix(latOffset: 0.001).distance(to: fix())
        #expect(abs(metres - 111) < 1)
    }
}

@Suite struct PairResultTests {
    @Test(arguments: [(UInt8(0x02), PairResult.accepted), (0x03, .rejected)])
    func returnsResult(byte: UInt8, expected: PairResult) async throws {
        let (stream, input) = AsyncStream.makeStream(of: Data.self)
        input.yield(Data([0x07])) // not a pairing result: ignored
        input.yield(Data([byte]))
        let result = try await firstPairResult(in: stream, within: .seconds(5))
        #expect(result == expected)
        input.finish()
    }

    @Test func noResultTimesOut() async throws {
        let (stream, input) = AsyncStream.makeStream(of: Data.self)
        let result = try await firstPairResult(in: stream, within: .milliseconds(50))
        #expect(result == nil)
        input.finish()
    }

    @Test func cancellationThrowsInsteadOfReturningNoResult() async {
        let (stream, input) = AsyncStream.makeStream(of: Data.self)
        let wait = Task { try await firstPairResult(in: stream, within: .seconds(5)) }
        wait.cancel()
        await #expect(throws: CancellationError.self) { try await wait.value }
        input.finish()
    }

    @Test func streamEndingThrows() async {
        let (stream, input) = AsyncStream.makeStream(of: Data.self)
        input.finish()
        await #expect(throws: PairingStreamEnded()) {
            try await firstPairResult(in: stream, within: .seconds(5))
        }
    }
}

@Suite struct GPSSchedulerTests {
    @Test func nothingRunsUntilTheCameraAcceptsLocation() {
        var gps = GPSScheduler()
        #expect(gps.modeChanged(to: .continuous, latest: nil, now: now).isEmpty)
        #expect(gps.received(fix(accuracy: 500), mode: .hybrid, now: now).isEmpty)
        #expect(gps.enable(mode: .continuous, latest: nil, now: now) == [.start(run: 1, .continuous)])
    }

    @Test func balancedSkipsGPSWithFreshFix() {
        var gps = GPSScheduler()
        #expect(gps.enable(mode: .hybrid, latest: fix(), now: now).isEmpty)
        #expect(gps.currentRun == nil)
    }

    @Test func coarseFixIsRefinedOnce() {
        var gps = GPSScheduler()
        _ = gps.enable(mode: .hybrid, latest: fix(), now: now)
        #expect(gps.received(fix(accuracy: 500), mode: .hybrid, now: now) == [.start(run: 1, .preciseFix)])
        // Already running: no second run.
        #expect(gps.received(fix(accuracy: 500), mode: .hybrid, now: now).isEmpty)
        #expect(gps.received(fix(accuracy: 5), mode: .hybrid, now: now).isEmpty)
    }

    @Test func modeChangeStopsTheRunAndStartsTheNewMode() {
        var gps = GPSScheduler()
        _ = gps.enable(mode: .hybrid, latest: nil, now: now)
        #expect(gps.modeChanged(to: .continuous, latest: nil, now: now)
            == [.stop(run: 1), .start(run: 2, .continuous)])
        #expect(gps.modeChanged(to: .significantOnly, latest: nil, now: now) == [.stop(run: 2)])
        #expect(gps.currentRun == nil)
    }

    /// The stopped run reports finishing after its replacement started. That
    /// must not orphan the replacement, which would keep GPS on for good.
    @Test func lateFinishFromStoppedRunIsIgnored() {
        var gps = GPSScheduler()
        _ = gps.enable(mode: .hybrid, latest: nil, now: now)
        _ = gps.modeChanged(to: .continuous, latest: nil, now: now)
        gps.finished(run: 1)
        #expect(gps.currentRun == 2)
        #expect(gps.modeChanged(to: .significantOnly, latest: nil, now: now) == [.stop(run: 2)])
    }

    @Test func finishedRunAllowsANewOne() {
        var gps = GPSScheduler()
        _ = gps.enable(mode: .hybrid, latest: nil, now: now)
        gps.finished(run: 1)
        #expect(gps.currentRun == nil)
        #expect(gps.received(fix(accuracy: 500), mode: .hybrid, now: now) == [.start(run: 2, .preciseFix)])
    }
}

@Suite struct LocationModeTests {
    /// The raw values are stored in UserDefaults: renaming a case loses the setting.
    @Test func rawValuesAreStable() {
        #expect(LocationMode.allCases.map(\.rawValue) == ["hybrid", "significantOnly", "continuous"])
    }
}

@Suite struct RetryTests {
    @Test(arguments: [(0, false), (2, false), (3, true)])
    func waitsForPowerCycleAfterRepeatedFailures(failures: Int, waits: Bool) {
        #expect(RetryPolicy.waitsForPowerCycle(afterFailures: failures) == waits)
    }
}

@Suite struct TimeZoneTests {
    @Test func noReminderWithoutCameraOrWhenZonesMatch() {
        #expect(!TimeZonePolicy.needsCameraUpdate(cameraOffset: nil, phoneOffset: 3600))
        #expect(!TimeZonePolicy.needsCameraUpdate(cameraOffset: 3600, phoneOffset: 3600))
        #expect(!TimeZonePolicy.shouldNotify(cameraOffset: nil, phoneOffset: 3600, notifiedOffset: nil))
        #expect(!TimeZonePolicy.shouldNotify(cameraOffset: 3600, phoneOffset: 3600, notifiedOffset: nil))
    }

    @Test func remindsOncePerNewOffset() {
        #expect(TimeZonePolicy.needsCameraUpdate(cameraOffset: 0, phoneOffset: 3600))
        #expect(TimeZonePolicy.shouldNotify(cameraOffset: 0, phoneOffset: 3600, notifiedOffset: nil))
        #expect(!TimeZonePolicy.shouldNotify(cameraOffset: 0, phoneOffset: 3600, notifiedOffset: 3600))
        // Travelling on to another zone reminds again.
        #expect(TimeZonePolicy.shouldNotify(cameraOffset: 0, phoneOffset: 7200, notifiedOffset: 3600))
    }

    @Test(arguments: [
        (0, "UTC+0"),
        (19_800, "UTC+5:30"),
        (-18_000, "UTC−5"),
        (-12_600, "UTC−3:30"),
        (20_700, "UTC+5:45"),
        (11_100, "UTC+3:05"), // minutes are zero-padded
        (3_659, "UTC+1"), // seconds are dropped
    ])
    func offsetText(seconds: Int, text: String) {
        #expect(TimeZonePolicy.offsetText(seconds) == text)
    }
}
