import Foundation

nonisolated struct LogEntry: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    let date: Date
    let message: String
}

/// Persistent ring buffer of app events, so background launches and
/// connections can be inspected later (no debugger is attached then).
///
/// Stored as JSON Lines: each entry is appended to the file, which is
/// rewritten with only the newest `capacity` entries once it holds twice that.
/// Writing is cheap enough to keep up with a fix sent every second.
actor EventLog {
    static let capacity = 500

    private let url: URL
    /// The JSON array that earlier builds rewrote on every entry.
    private let legacyURL: URL
    private var entries: [LogEntry]?
    /// Lines in the file, including those older than `capacity`.
    private var lineCount = 0
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Drops all but the newest `capacity` entries.
    nonisolated static func trim(_ entries: inout [LogEntry]) {
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
    }

    nonisolated static func newest(_ entries: [LogEntry]) -> [LogEntry] {
        Array(entries.suffix(capacity))
    }

    init(fileName: String = "events.jsonl") {
        let directory = URL.applicationSupportDirectory
        url = directory.appending(path: fileName)
        legacyURL = directory.appending(path: "events.json")
    }

    func load() -> [LogEntry] {
        if let entries { return entries }
        if let legacy = try? Data(contentsOf: legacyURL) {
            let old = (try? decoder.decode([LogEntry].self, from: legacy)) ?? []
            rewrite(Self.newest(old))
            try? FileManager.default.removeItem(at: legacyURL)
        }
        let lines = (try? Data(contentsOf: url))?.split(separator: UInt8(ascii: "\n")) ?? []
        lineCount = lines.count
        let loaded = lines.suffix(Self.capacity).compactMap { try? decoder.decode(LogEntry.self, from: $0) }
        entries = loaded
        return loaded
    }

    func append(_ entry: LogEntry) {
        var all = load()
        entries = nil // sole owner now, so appending doesn't copy the array
        all.append(entry)
        Self.trim(&all)
        entries = all

        if lineCount >= 2 * Self.capacity {
            rewrite(all)
        } else if let line = encodeLine(entry) {
            append(line: line)
        }
    }

    func clear() {
        entries = []
        rewrite([])
    }

    /// One JSON Lines record, newline included.
    private func encodeLine(_ entry: LogEntry) -> Data? {
        guard var line = try? encoder.encode(entry) else { return nil }
        line.append(UInt8(ascii: "\n"))
        return line
    }

    private func append(line data: Data) {
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            lineCount += 1
        } catch {
            // No file yet (or it's unreadable): start a new one.
            rewrite(entries ?? [])
        }
    }

    private func rewrite(_ entries: [LogEntry]) {
        let data = Data(entries.compactMap(encodeLine).joined())
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            lineCount = entries.count
        } catch {}
    }
}
