import AppKit
import ApplicationServices
import CoreServices
import StayPlayCore

enum AutomationStatus: Equatable {
    case granted
    /// The user answered "Don't Allow". macOS never asks again until the entry is reset.
    case denied
    /// macOS hasn't asked yet.
    case notDetermined
    /// The app isn't running, so macOS can't tell (and can't ask).
    case notRunning
    case unknown

    var isGranted: Bool { self == .granted }
}

/// Automation (Apple Events) permission, tracked per player.
///
/// StayPlay never triggers the system prompt on its own: every query here uses
/// `askUserIfNeeded: false`, and AppleScript is only sent to apps that are already authorized.
/// The prompt appears only for one app at a time, after the user presses "Allow" for that app.
final class AutomationPermissions: ObservableObject {
    static let shared = AutomationPermissions()

    /// Latest known status for each installed player, keyed by bundle id (main thread).
    @Published private(set) var statuses: [String: AutomationStatus] = [:]
    /// Bundle id of the app whose prompt is currently showing, if any.
    @Published private(set) var requesting: String?
    /// Installed players, looked up once per refresh (never in a SwiftUI body).
    @Published private(set) var installed: [PlayerInfo] = AutomationPermissions.installedPlayers

    private let queue = DispatchQueue(label: "com.overkloker.stayplay.automation", qos: .userInitiated)
    private let lock = NSLock()
    private var cache: [String: (status: AutomationStatus, date: Date)] = [:]
    private let cacheTTL: TimeInterval = 10
    private var refreshing = false

    private init() {}

    // MARK: - Non-prompting checks (any thread)

    /// Checks (or asks, with `ask: true`) whether StayPlay may send Apple Events to `bundleID`.
    /// With `ask: true` this blocks until the user answers the system prompt.
    static func query(bundleID: String, ask: Bool) -> AutomationStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let address = target.aeDesc else { return .unknown }
        // '****' wildcard: any event class and id.
        let wildcard: FourCharCode = 0x2A2A2A2A
        let result = AEDeterminePermissionToAutomateTarget(address, wildcard, wildcard, ask)
        switch result {
        case 0: return .granted
        case -1743: return .denied
        case -1744: return .notDetermined
        case -600: return .notRunning
        default: return .unknown
        }
    }

    /// True when AppleScript may be sent to `bundleID` without a prompt. Cached for a few seconds.
    func isAuthorized(_ bundleID: String) -> Bool {
        lock.lock()
        if let hit = cache[bundleID], Date().timeIntervalSince(hit.date) < cacheTTL {
            lock.unlock()
            return hit.status.isGranted
        }
        lock.unlock()
        // The system call can take a while: never make it on the main thread.
        if Thread.isMainThread {
            refresh()
            return false
        }
        let status = Self.query(bundleID: bundleID, ask: false)
        store(status, for: bundleID)
        return status.isGranted
    }

    private func store(_ status: AutomationStatus, for bundleID: String) {
        lock.lock()
        cache[bundleID] = (status, Date())
        lock.unlock()
    }

    // MARK: - UI actions (call from main)

    /// Players worth showing: installed ones.
    static var installedPlayers: [PlayerInfo] {
        PlayerCatalog.all.filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil
        }
    }

    /// Re-reads every installed player's status without prompting.
    func refresh() {
        lock.lock()
        if refreshing {
            lock.unlock()
            return
        }
        refreshing = true
        lock.unlock()
        queue.async {
            defer {
                self.lock.lock()
                self.refreshing = false
                self.lock.unlock()
            }
            var result: [String: AutomationStatus] = [:]
            let players = Self.installedPlayers
            for info in players {
                let status = Self.query(bundleID: info.bundleID, ask: false)
                self.store(status, for: info.bundleID)
                result[info.bundleID] = status
            }
            DispatchQueue.main.async {
                if self.statuses != result { self.statuses = result }
                if self.installed != players { self.installed = players }
            }
        }
    }

    /// Asks macOS for permission to control one app. Launches it first when needed
    /// (macOS can only ask about a running app). Shows one system prompt, nothing else.
    func request(bundleID: String) {
        guard requesting == nil else { return }
        requesting = bundleID
        queue.async {
            if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                configuration.addsToRecentItems = false
                NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
                let deadline = Date().addingTimeInterval(10)
                while Date() < deadline,
                      NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
                    Thread.sleep(forTimeInterval: 0.25)
                }
                Thread.sleep(forTimeInterval: 1.0)
            }
            // The prompt belongs to StayPlay; keep it in front so it can't slip behind other windows.
            DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
            let status = Self.query(bundleID: bundleID, ask: true)
            self.store(status, for: bundleID)
            DispatchQueue.main.async {
                self.statuses[bundleID] = status
                self.requesting = nil
            }
            self.refresh()
        }
    }

    /// A denial isn't final: this clears StayPlay's Automation entries (`tccutil reset`),
    /// then asks again for `bundleID`.
    func resetAndRequest(bundleID: String) {
        guard requesting == nil else { return }
        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "AppleEvents", Bundle.main.bundleIdentifier ?? "com.overkloker.stayplay"]
            try? process.run()
            process.waitUntilExit()
            self.lock.lock()
            self.cache.removeAll()
            self.lock.unlock()
            DispatchQueue.main.async { self.request(bundleID: bundleID) }
        }
    }
}
