import Foundation
import Observation

/// The activity list shown in the app, persisted by `EventLog` so background
/// launches and connections can be inspected later.
@Observable
final class ActivityLog {
    private(set) var entries: [LogEntry] = []
    @ObservationIgnored private let store = EventLog()

    /// Puts the saved entries before any recorded since launch.
    func load() async {
        let saved = await store.load()
        entries = EventLog.newest(saved + entries)
    }

    func record(_ message: String) {
        let entry = LogEntry(date: .now, message: message)
        entries.append(entry)
        EventLog.trim(&entries)
        Task { await store.append(entry) }
    }

    func clear() {
        entries.removeAll()
        Task { await store.clear() }
    }
}
