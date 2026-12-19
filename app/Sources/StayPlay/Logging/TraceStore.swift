import Foundation
import os

/// One line in the Diagnostics window.
struct TraceEntry: Identifiable, Equatable {
    enum Level: String {
        case debug, info, warning, error

        var osLogType: OSLogType {
            switch self {
            case .debug: return .debug
            case .info: return .info
            case .warning: return .default
            case .error: return .error
            }
        }

        var badge: String {
            switch self {
            case .debug: return "DBG"
            case .info: return "INF"
            case .warning: return "WRN"
            case .error: return "ERR"
            }
        }
    }

    let id = UUID()
    let date: Date
    let level: Level
    let category: String
    let message: String

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var timeString: String { Self.formatter.string(from: date) }

    var line: String { "\(timeString) \(level.badge) [\(category)] \(message)" }
}

/// In-memory ring buffer of trace entries, mirrored to os_log.
///
/// A key press is logged as a single line:
/// `⏯ Play/Pause → sources[Spotify ⏸, Chrome ▶︎ [media tab]] → rule: Active video → action: Chrome.playPause → ok (paused)`
final class TraceStore: ObservableObject {
    static let shared = TraceStore()

    @Published private(set) var entries: [TraceEntry] = []

    let capacity = 500

    private let lock = NSLock()
    private var debugEnabled = false

    var isDebugEnabled: Bool {
        lock.lock(); defer { lock.unlock() }
        return debugEnabled
    }

    func setDebug(_ enabled: Bool) {
        lock.lock()
        debugEnabled = enabled
        lock.unlock()
    }

    /// Thread-safe. Debug entries are dropped unless debug logging is on.
    func record(_ level: TraceEntry.Level, _ category: String, _ message: String) {
        if level == .debug && !isDebugEnabled { return }

        let logger = Logger(subsystem: Log.subsystem, category: category)
        logger.log(level: level.osLogType, "\(message, privacy: .public)")

        let entry = TraceEntry(date: Date(), level: level, category: category, message: message)
        DispatchQueue.main.async {
            self.entries.append(entry)
            if self.entries.count > self.capacity {
                self.entries.removeFirst(self.entries.count - self.capacity)
            }
        }
    }

    func debug(_ category: String, _ message: @autoclosure () -> String) {
        guard isDebugEnabled else { return }
        record(.debug, category, message())
    }

    func info(_ category: String, _ message: String) { record(.info, category, message) }
    func warning(_ category: String, _ message: String) { record(.warning, category, message) }
    func error(_ category: String, _ message: String) { record(.error, category, message) }

    func clear() {
        DispatchQueue.main.async { self.entries.removeAll() }
    }

    /// Plain text export for the Copy button.
    func exportText() -> String {
        entries.map(\.line).joined(separator: "\n")
    }
}
