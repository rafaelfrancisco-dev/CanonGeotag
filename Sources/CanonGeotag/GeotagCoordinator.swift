import Foundation
import Observation
import CanonProtocol
import GeotagPolicy

enum ConnectionState: Equatable {
    case noCamera
    case waiting
    case connecting
    case connected(geotagging: Bool)
    case failed(String)

    var title: String {
        switch self {
        case .noCamera: "No camera paired"
        case .waiting: "Waiting for camera"
        case .connecting: "Connecting…"
        case .connected(true): "Geotagging"
        case .connected(false): "Connected, waiting for the camera"
        case .failed(let reason): reason
        }
    }

    var symbol: String {
        switch self {
        case .noCamera: "camera"
        case .waiting: "camera.badge.clock"
        case .connecting: "antenna.radiowaves.left.and.right"
        case .connected(true): "location.circle.fill"
        case .connected(false): "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        }
    }
}

/// Pairs the camera, keeps it connected and runs a `CameraSession` per
/// connection. Owns every long-lived task in the app.
@Observable
final class GeotagCoordinator {
    static let shared = GeotagCoordinator()

    let ble = CameraBLEManager()
    let location = LocationProvider()
    let activity = ActivityLog()
    let timeZone: TimeZoneMonitor

    private(set) var state: ConnectionState
    private(set) var lastSentDate: Date?

    var mode: LocationMode {
        didSet {
            settings.mode = mode
            current?.session.modeChanged(to: mode)
        }
    }

    private(set) var camera: PairedCamera? {
        didSet {
            settings.camera = camera
            location.setTracking(camera != nil)
        }
    }

    @ObservationIgnored private let settings = AppSettings()
    @ObservationIgnored private let notifier = Notifier()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var listeners: [Task<Void, Never>] = []
    /// The connected camera's session and the task running it.
    @ObservationIgnored private var current: (session: CameraSession, task: Task<Void, Never>)?
    /// Connections in a row that failed before the handshake completed (see `RetryPolicy`).
    @ObservationIgnored private var failures = 0

    private init() {
        timeZone = TimeZoneMonitor(notifier: notifier)
        mode = settings.mode
        camera = settings.camera
        state = settings.camera == nil ? .noCamera : .waiting
    }

    // MARK: Lifecycle

    func start(launchReason: String) {
        guard !started else { return }
        started = true

        listeners.append(Task {
            await activity.load()
            activity.record("Launched (\(launchReason))")
        })
        listeners.append(Task {
            for await event in ble.events { handle(event) }
        })
        listeners.append(Task {
            for await fix in location.fixes { current?.session.receive(fix) }
        })
        listeners.append(Task { await timeZone.monitor() })

        location.setTracking(camera != nil)
        ble.activate()
    }

    // MARK: Pairing

    func beginPairing() {
        location.requestAuthorization()
        Task { await notifier.requestPermission() }
        ble.startScan()
    }

    func pair(with discovered: DiscoveredCamera) {
        ble.stopScan()
        if let camera, camera.id != discovered.id { forgetCamera() }
        camera = PairedCamera(id: discovered.id, name: discovered.name)
        failures = 0
        state = .connecting
        timeZone.markCameraMatchesPhone()
        activity.record("Pairing with \(discovered.name)")
        ble.connect(to: discovered.id)
    }

    func forgetCamera() {
        guard let camera else { return }
        endSession()
        ble.cancelConnection(to: camera.id)
        timeZone.forgetCamera()
        self.camera = nil
        failures = 0
        state = .noCamera
        activity.record("Forgot camera")
    }

    // MARK: Bluetooth events

    private func handle(_ event: CameraBLEManager.Event) {
        switch event {
        case .power(let power):
            activity.record("Bluetooth \(power)")
            if power == .poweredOn, let camera {
                rewatch(camera.id)
            } else if power != .poweredOn {
                endSession()
                if camera != nil { state = .waiting }
            }

        case .connected(let id):
            guard id == camera?.id, current == nil, let link = ble.link(for: id) else { return }
            activity.record("Camera connected")
            state = .connecting
            startSession(over: link)

        case .disconnected(let id, let reason):
            guard id == camera?.id else { return }
            activity.record("Camera disconnected" + (reason.map { ": \($0)" } ?? ""))
            endSession()
            rewatch(id)

        case .failedToConnect(let id, let reason):
            guard id == camera?.id else { return }
            activity.record("Connection failed" + (reason.map { ": \($0)" } ?? ""))
            failures += 1
            rewatch(id)

        case .status(let id, let status):
            guard id == camera?.id else { return }
            switch status {
            case .off:
                failures = 0
                activity.record("Camera is off, waiting for it to turn on")
            case .on: activity.record("Camera turned on")
            case .other(let byte): activity.record("Camera status 0x\(String(byte, radix: 16)), connecting")
            }
        }
    }

    /// Waits for the camera to turn on again or, after repeated failures, to
    /// be switched off and on.
    private func rewatch(_ id: UUID) {
        if RetryPolicy.waitsForPowerCycle(afterFailures: failures) {
            state = .failed("Couldn't connect. Turn the camera off and on to try again.")
            activity.record("Waiting for the camera to be switched off and on")
            ble.watch(for: id, afterPowerCycle: true)
        } else {
            state = .waiting
            ble.watch(for: id)
        }
    }

    // MARK: Sessions

    private func startSession(over link: PeripheralLink) {
        let session = CameraSession(link: link, location: location, log: activity, appID: settings.appID,
                                    mode: mode) { [weak self] event in self?.handle(event) }
        current = (session, Task { await run(session) })
    }

    private func handle(_ event: CameraSession.Event) {
        switch event {
        case .handshakeComplete:
            state = .connected(geotagging: false)
            failures = 0
            activity.record("Handshake complete")
        case .geotaggingStarted:
            state = .connected(geotagging: true)
            notifier.showConnected(cameraName: camera?.name ?? "Camera")
        case .sent(let date):
            lastSentDate = date
        }
    }

    private func run(_ session: CameraSession) async {
        // A cancelled session was already cleared by `endSession`, and may
        // have been replaced since.
        defer { if !Task.isCancelled { current = nil } }
        do {
            try await session.run()
        } catch {
            // Cancelled sessions were ended on purpose; whoever ended them set the state.
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            activity.record("Session failed: \(error.localizedDescription)")
            if case BLEError.pairingRejected = error {
                forgetCamera()
            } else {
                failures += 1
                // Still connected unless the failure was the disconnect itself. Drop
                // the connection; its `.disconnected` event starts the retry.
                if !error.isDisconnect, let camera { ble.cancelConnection(to: camera.id) }
            }
            state = .failed(error.localizedDescription)
        }
    }

    private func endSession() {
        current?.task.cancel()
        current = nil
        notifier.clearConnected()
    }
}
