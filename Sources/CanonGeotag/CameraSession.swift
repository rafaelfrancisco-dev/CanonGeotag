import Foundation
import CanonProtocol
import GeotagPolicy

/// One connection's lifetime: the handshake, then a serial loop that answers
/// camera indications, forwards location fixes and runs GPS as
/// `GPSScheduler` decides. Cancel the task running `run()` to end it.
final class CameraSession {
    /// Milestones the coordinator reflects in its state.
    enum Event {
        case handshakeComplete
        case geotaggingStarted
        case sent(Date)
    }

    private nonisolated enum Input: Sendable {
        case indication(Data)
        case fix(GeoFix)
        case modeChanged(LocationMode)
        case gpsFinished(run: Int)
    }

    /// Name the camera shows for this phone.
    private static let deviceName = "CanonGeotag"

    private let link: PeripheralLink
    private let location: LocationProvider
    private let log: ActivityLog
    private let appID: UUID
    private let report: (Event) -> Void
    private var mode: LocationMode

    private let inputs: AsyncStream<Input>
    private let input: AsyncStream<Input>.Continuation
    private var gps = GPSScheduler()
    private var gpsTasks: [Int: Task<Void, Never>] = [:]
    private var lastSent: GeoFix?
    private var lastSentDate: Date?

    init(link: PeripheralLink, location: LocationProvider, log: ActivityLog, appID: UUID, mode: LocationMode,
         report: @escaping (Event) -> Void) {
        self.link = link
        self.location = location
        self.log = log
        self.appID = appID
        self.mode = mode
        self.report = report
        (inputs, input) = AsyncStream.makeStream(of: Input.self, bufferingPolicy: .bufferingNewest(32))
    }

    func receive(_ fix: GeoFix) { input.yield(.fix(fix)) }
    func modeChanged(to mode: LocationMode) { input.yield(.modeChanged(mode)) }

    /// Returns when the camera disconnects; throws if the session fails.
    func run() async throws {
        defer {
            input.finish()
            gpsTasks.values.forEach { $0.cancel() }
        }
        try await handshake()
        let geo = try await link.indications(from: CanonUUID.geoIndication)
        for write in Handshake.finish { try await link.write(write) }
        report(.handshakeComplete)

        await withTaskGroup { group in
            group.addTask { [input] in
                for await data in geo { input.yield(.indication(data)) }
                input.finish() // link invalidated
            }
            for await event in inputs { await handle(event) }
            group.cancelAll()
        }
        // The indications ended. A disconnect is handled by its own event;
        // anything else (a timed-out write) left the camera connected.
        if let failure = link.failure, !failure.isDisconnect { throw failure }
    }

    /// The camera is assumed to be paired already (for example through
    /// Canon Camera Connect's Bluetooth bond). Such a camera accepts the
    /// phone without asking and usually sends no result, so only a
    /// rejection stops the session.
    private func handshake() async throws {
        try await link.discover()
        let pairing = try await link.indications(from: CanonUUID.pairing)
        for write in Handshake.identify(deviceName: Self.deviceName, appID: appID) {
            try await link.write(write)
        }
        let result: PairResult?
        do { result = try await firstPairResult(in: pairing, within: .seconds(3)) }
        catch is PairingStreamEnded { throw link.failure ?? BLEError.disconnected }
        if result == .rejected { throw BLEError.pairingRejected }
    }

    private func handle(_ event: Input) async {
        switch event {
        case .indication(let data):
            switch GeoIndication(indication: data) {
            case .request:
                log.record("Camera requested location")
                do { try await link.write(Handshake.enableGeo) } catch {
                    log.record("Enable failed: \(error.localizedDescription)")
                }
            case .enabled:
                log.record("Camera accepted location")
                report(.geotaggingStarted)
                if let fix = location.latest { await send(fix, force: true) }
                perform(gps.enable(mode: mode, latest: location.latest, now: .now))
            case .other(let byte):
                log.record("Camera indication 0x\(String(byte, radix: 16))")
            case nil:
                break
            }

        case .fix(let fix):
            guard gps.isEnabled else { break }
            await send(fix)
            perform(gps.received(fix, mode: mode, now: .now))

        case .modeChanged(let mode):
            self.mode = mode
            perform(gps.modeChanged(to: mode, latest: location.latest, now: .now))

        case .gpsFinished(let run):
            gpsTasks[run] = nil
            gps.finished(run: run)
        }
    }

    private func perform(_ commands: [GPSScheduler.Command]) {
        for command in commands {
            switch command {
            case .start(let run, let action):
                gpsTasks[run] = Task { [location, input] in
                    switch action {
                    case .preciseFix: await location.preciseFix()
                    case .continuous: await location.continuousUpdates()
                    }
                    input.yield(.gpsFinished(run: run))
                }
            case .stop(let run):
                gpsTasks.removeValue(forKey: run)?.cancel()
            }
        }
    }

    /// Writes a fix unless it adds nothing over the last one sent (see `FixPolicy.shouldSend`).
    private func send(_ fix: GeoFix, force: Bool = false) async {
        guard FixPolicy.shouldSend(fix, lastSent: lastSent, lastSentDate: lastSentDate, now: .now, force: force)
        else { return }
        do {
            try await link.write(GeoPacket.encode(fix, sentAt: .now), to: CanonUUID.geoData)
            lastSent = fix
            lastSentDate = .now
            report(.sent(.now))
            log.record("Sent \(fix.coordinateText) ±\(Int(fix.horizontalAccuracy)) m")
        } catch {
            log.record("Send failed: \(error.localizedDescription)")
        }
    }
}
