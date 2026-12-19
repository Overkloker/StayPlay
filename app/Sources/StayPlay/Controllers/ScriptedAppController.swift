import AppKit
import StayPlayCore

/// Controls a scriptable native player (Spotify, Music, VLC) with small cached AppleScripts.
final class ScriptedAppController: PlayerController {
    struct Scripts {
        var playPause: String
        var play: String
        var pause: String
        var next: String
        var previous: String
        /// Must return "playing", "paused" or "stopped" (or true/false).
        var state: String

        func source(for command: PlayerCommand) -> String {
            switch command {
            case .playPause: return playPause
            case .play: return play
            case .pause: return pause
            case .next: return next
            case .previous: return previous
            }
        }
    }

    let info: PlayerInfo
    private let scripts: Scripts
    private let runner: AppleScriptRunner

    init(info: PlayerInfo, scripts: Scripts, runner: AppleScriptRunner = .shared) {
        self.info = info
        self.scripts = scripts
        self.runner = runner
    }

    func currentSource() -> MediaSource {
        guard isRunning else {
            return .notRunning(bundleID: info.bundleID, name: info.name, kind: info.kind)
        }
        // Never trigger a system prompt from a background refresh.
        guard AutomationPermissions.shared.isAuthorized(info.bundleID) else {
            return MediaSource(bundleID: info.bundleID, name: info.name, kind: info.kind,
                               isRunning: true, state: .unknown, hasVideo: false,
                               detail: "Not allowed yet — open Check Permissions")
        }
        let state: PlaybackState
        switch runner.runString(scripts.state) {
        case .success(let value):
            state = PlaybackState(scriptValue: value)
        case .failure(let error):
            Log.controller.debug("\(self.info.name, privacy: .public) state query failed: \(error.description, privacy: .public)")
            state = .unknown
        }
        return MediaSource(bundleID: info.bundleID,
                           name: info.name,
                           kind: info.kind,
                           isRunning: true,
                           state: state,
                           hasVideo: info.kind == .videoApp)
    }

    func perform(_ command: PlayerCommand) -> ControllerResult {
        if !isRunning {
            // Starting playback may launch the app; anything else needs it running.
            guard command == .play || command == .playPause else {
                return .failure(.notRunning(app: info.name))
            }
            guard isInstalled else { return .failure(.notInstalled(app: info.name)) }
            guard launchAndWait() else { return .failure(.launchFailed(app: info.name)) }
            // Give the player a moment to finish starting before it accepts "play".
            Thread.sleep(forTimeInterval: 1.0)
            return run(scripts.play, label: "launched + play")
        }
        return run(scripts.source(for: command), label: command.displayName)
    }

    private func run(_ source: String, label: String) -> ControllerResult {
        guard AutomationPermissions.shared.isAuthorized(info.bundleID) else {
            return .failure(.automationDenied(app: info.name))
        }
        switch runner.run(source) {
        case .success:
            return .success(label)
        case .failure(let error):
            return .failure(ControllerError.from(error, app: info.name))
        }
    }
}

// MARK: - Built-in players

extension ScriptedAppController {
    static func spotify() -> ScriptedAppController {
        let id = PlayerCatalog.spotify.bundleID
        return ScriptedAppController(info: PlayerCatalog.spotify, scripts: Scripts(
            playPause: AppleScriptRunner.tell(id, "playpause"),
            play: AppleScriptRunner.tell(id, "play"),
            pause: AppleScriptRunner.tell(id, "pause"),
            next: AppleScriptRunner.tell(id, "next track"),
            previous: AppleScriptRunner.tell(id, "previous track"),
            state: AppleScriptRunner.tell(id, timeout: 2, "return (player state as string)")
        ))
    }

    static func appleMusic() -> ScriptedAppController {
        let id = PlayerCatalog.appleMusic.bundleID
        return ScriptedAppController(info: PlayerCatalog.appleMusic, scripts: Scripts(
            playPause: AppleScriptRunner.tell(id, "playpause"),
            play: AppleScriptRunner.tell(id, "play"),
            pause: AppleScriptRunner.tell(id, "pause"),
            next: AppleScriptRunner.tell(id, "next track"),
            previous: AppleScriptRunner.tell(id, "previous track"),
            state: AppleScriptRunner.tell(id, timeout: 2, "return (player state as string)")
        ))
    }

    static func vlc() -> ScriptedAppController {
        let id = PlayerCatalog.vlc.bundleID
        return ScriptedAppController(info: PlayerCatalog.vlc, scripts: Scripts(
            playPause: AppleScriptRunner.tell(id, "play"),
            play: AppleScriptRunner.tell(id, "if not playing then play"),
            pause: AppleScriptRunner.tell(id, "if playing then play"),
            next: AppleScriptRunner.tell(id, "next"),
            previous: AppleScriptRunner.tell(id, "previous"),
            state: AppleScriptRunner.tell(id, timeout: 2, "if playing then\nreturn \"playing\"\nelse\nreturn \"paused\"\nend if")
        ))
    }
}
