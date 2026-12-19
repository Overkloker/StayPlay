import AppKit
import StayPlayCore

/// A command StayPlay can send to a player.
enum PlayerCommand: String {
    case playPause, play, pause, next, previous

    init(_ key: MediaKey) {
        switch key {
        case .playPause: self = .playPause
        case .next, .fastForward: self = .next
        case .previous, .rewind: self = .previous
        }
    }

    var displayName: String { rawValue }
}

enum ControllerError: Error, Equatable {
    case notRunning(app: String)
    case notInstalled(app: String)
    case automationDenied(app: String)
    case javaScriptDisabled(app: String)
    case noMediaFound(app: String)
    case launchFailed(app: String)
    case script(app: String, AppleScriptError)

    var message: String {
        switch self {
        case .notRunning(let app):
            return "\(app) isn't running."
        case .notInstalled(let app):
            return "\(app) isn't installed."
        case .automationDenied(let app):
            return "StayPlay isn't allowed to control \(app) yet. Open StayPlay › Check Permissions… and press Allow next to \(app)."
        case .javaScriptDisabled(let app):
            return Self.javaScriptHelp(for: app)
        case .noMediaFound(let app):
            return "No video or audio tab found in \(app)."
        case .launchFailed(let app):
            return "Couldn't launch \(app)."
        case .script(let app, let error):
            return "\(app): \(error.message) (\(error.code))"
        }
    }

    static func javaScriptHelp(for app: String) -> String {
        if app == PlayerCatalog.safari.name {
            return "Safari blocks StayPlay. In Safari, turn on Develop › Allow JavaScript from Apple Events (enable the Develop menu in Settings › Advanced first)."
        }
        return "\(app) blocks StayPlay. In \(app), turn on View › Developer › Allow JavaScript from Apple Events."
    }

    /// Maps an AppleScript error to a controller error for `app`.
    static func from(_ error: AppleScriptError, app: String) -> ControllerError {
        if error.isAutomationDenied || error.needsUserConsent { return .automationDenied(app: app) }
        if error.isJavaScriptDisabled { return .javaScriptDisabled(app: app) }
        if error.isAppNotRunning { return .notRunning(app: app) }
        return .script(app: app, error)
    }
}

typealias ControllerResult = Result<String, ControllerError>

/// Sends commands directly to one app, never through system Now Playing.
///
/// All methods are synchronous and may block (Apple Events); call them off the main thread.
protocol PlayerController: AnyObject {
    var info: PlayerInfo { get }
    var isRunning: Bool { get }

    /// Fresh state of this source (queries the app).
    func currentSource() -> MediaSource

    func perform(_ command: PlayerCommand) -> ControllerResult
}

extension PlayerController {
    var bundleID: String { info.bundleID }
    var name: String { info.name }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: info.bundleID).isEmpty
    }

    var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: info.bundleID) != nil
    }

    func playbackState() -> PlaybackState { currentSource().state }
    func playPause() -> ControllerResult { perform(.playPause) }
    func next() -> ControllerResult { perform(.next) }
    func previous() -> ControllerResult { perform(.previous) }

    /// Launches the app in the background and waits (up to `timeout`) until it is running.
    func launchAndWait(timeout: TimeInterval = 8) -> Bool {
        if isRunning { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: info.bundleID) else {
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error = error {
                Log.controller.error("Launch of \(url.lastPathComponent, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isRunning { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return isRunning
    }
}
