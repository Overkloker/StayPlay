import Foundation
import StayPlayCore

/// Owns the user's configuration.
///
/// - `config` is `@Published` for SwiftUI and may only be changed on the main thread.
/// - `snapshot` is a lock-protected copy that background queues (key handling) can read.
/// - Saving is debounced, and the file is written atomically.
final class ConfigStore: ObservableObject {
    @Published var config: StayPlayConfig {
        didSet {
            guard config != oldValue else { return }
            storeSnapshot(config)
            scheduleSave()
        }
    }

    let fileURL: URL

    private let lock = NSLock()
    private var _snapshot: StayPlayConfig
    private let ioQueue = DispatchQueue(label: "com.overkloker.stayplay.config-io", qos: .utility)
    private var pendingSave: DispatchWorkItem?

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("StayPlay", isDirectory: true)
    }

    static var defaultURL: URL {
        defaultDirectory.appendingPathComponent("config.json")
    }

    init(fileURL: URL = ConfigStore.defaultURL) {
        self.fileURL = fileURL
        let loaded = ConfigStore.load(from: fileURL)
        self._snapshot = loaded
        self._config = Published(initialValue: loaded)
    }

    /// Thread-safe copy of the current configuration.
    var snapshot: StayPlayConfig {
        lock.lock(); defer { lock.unlock() }
        return _snapshot
    }

    /// Mutates the config. Safe from any thread; it hops to main when needed.
    func update(_ mutate: @escaping (inout StayPlayConfig) -> Void) {
        let apply = {
            var copy = self.config
            mutate(&copy)
            self.config = copy
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    func resetToDefaults() {
        update { config in
            let onboarding = config.hasCompletedOnboarding
            config = StayPlayConfig()
            config.hasCompletedOnboarding = onboarding
        }
    }

    /// Writes immediately (used on quit).
    func saveNow() {
        pendingSave?.cancel()
        let value = snapshot
        ioQueue.sync { ConfigStore.write(value, to: self.fileURL) }
    }

    // MARK: - Private

    private func storeSnapshot(_ value: StayPlayConfig) {
        lock.lock()
        _snapshot = value
        lock.unlock()
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let value = config
        let url = fileURL
        let item = DispatchWorkItem { ConfigStore.write(value, to: url) }
        pendingSave = item
        ioQueue.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private static func load(from url: URL) -> StayPlayConfig {
        guard FileManager.default.fileExists(atPath: url.path) else {
            Log.config.info("No config file yet; using defaults.")
            return StayPlayConfig()
        }
        do {
            let data = try Data(contentsOf: url)
            return try StayPlayConfig.makeDecoder().decode(StayPlayConfig.self, from: data)
        } catch {
            // Keep the unreadable file for inspection, and start fresh.
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = url.deletingLastPathComponent().appendingPathComponent("config.corrupt-\(stamp).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            Log.config.error("Config unreadable (\(error.localizedDescription, privacy: .public)). Moved to \(backup.lastPathComponent, privacy: .public).")
            return StayPlayConfig()
        }
    }

    private static func write(_ config: StayPlayConfig, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try StayPlayConfig.makeEncoder().encode(config)
            try data.write(to: url, options: [.atomic])
        } catch {
            Log.config.error("Failed to save config: \(error.localizedDescription, privacy: .public)")
        }
    }
}
