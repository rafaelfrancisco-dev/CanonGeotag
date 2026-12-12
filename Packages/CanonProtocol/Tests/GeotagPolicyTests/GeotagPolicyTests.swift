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

    @Test func streamEndingThrows() async {
        let (stream, input) = AsyncStream.makeStream(of: Data.self)
        input.finish()
        await #expect(throws: PairingStreamEnded()) {
            try await firstPairResult(in: stream, within: .seconds(5))
        }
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
    ])
    func offsetText(seconds: Int, text: String) {
        #expect(TimeZonePolicy.offsetText(seconds) == text)
    }
}
