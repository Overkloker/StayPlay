import AppKit
import AVFoundation
import MediaPlayer
import StayPlayCore

/// Experimental (off by default): makes StayPlay the system "Now Playing" app so that buttons
/// which don't produce keyboard events (AirPods, Bluetooth headsets, Control Center, Touch Bar)
/// reach StayPlay, which forwards them to the target picked by the priority engine.
///
/// How it claims Now Playing:
/// - registers `MPRemoteCommandCenter` handlers,
/// - publishes `MPNowPlayingInfoCenter` info with playback state `.playing`,
/// - keeps a silent `AVAudioEngine` stream running (macOS favours apps that output audio),
/// - re-asserts all of the above every `reclaimInterval` seconds and after audio route changes.
///
/// A browser that starts playing can still take Now Playing between two re-claims. That's why
/// this is a best-effort hybrid; the keyboard path (event tap) doesn't depend on it.
final class NowPlayingProxy {
    /// Called on the main thread with the key to forward.
    var onCommand: ((MediaKey) -> Void)?
    /// Returns the title shown in Control Center, e.g. "StayPlay → Spotify".
    var titleProvider: (() -> String)?

    private(set) var isRunning = false
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var timer: Timer?
    private var configObserver: NSObjectProtocol?
    private var reclaimInterval: TimeInterval = 10

    /// Must be called on the main thread.
    func start(reclaimInterval: TimeInterval) {
        self.reclaimInterval = max(2, reclaimInterval)
        if isRunning {
            scheduleTimer()
            return
        }
        isRunning = true
        registerCommands()
        startSilentAudio()
        claim()
        scheduleTimer()
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: nil, queue: .main) { [weak self] _ in
            // Output device changed (e.g. AirPods connected): rebuild the engine and re-claim.
            guard let self = self, self.isRunning else { return }
            self.stopSilentAudio()
            self.startSilentAudio()
            self.claim()
        }
        Log.hybrid.info("Now Playing proxy started.")
    }

    /// Must be called on the main thread.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.invalidate()
        timer = nil
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        let center = MPRemoteCommandCenter.shared()
        for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand,
                        center.nextTrackCommand, center.previousTrackCommand] {
            command.removeTarget(nil)
            command.isEnabled = false
        }
        stopSilentAudio()
        let info = MPNowPlayingInfoCenter.default()
        info.nowPlayingInfo = nil
        info.playbackState = .stopped
        Log.hybrid.info("Now Playing proxy stopped.")
    }

    /// Re-asserts StayPlay as the Now Playing app.
    func claim() {
        guard isRunning else { return }
        if let engine = engine, !engine.isRunning {
            stopSilentAudio()
            startSilentAudio()
        }
        let title = titleProvider?() ?? "StayPlay"
        let info = MPNowPlayingInfoCenter.default()
        info.nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "StayPlay",
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0
        ]
        info.playbackState = .playing
    }

    // MARK: - Private

    private func scheduleTimer() {
        timer?.invalidate()
        let newTimer = Timer(timeInterval: reclaimInterval, repeats: true) { [weak self] _ in
            self?.claim()
        }
        newTimer.tolerance = 1
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func registerCommands() {
        let center = MPRemoteCommandCenter.shared()
        let forward: (MediaKey) -> MPRemoteCommandHandlerStatus = { [weak self] key in
            guard let self = self else { return .commandFailed }
            DispatchQueue.main.async {
                self.onCommand?(key)
                self.claim()
            }
            return .success
        }
        // StayPlay always reports "playing", so headsets send pause/toggle; treat all as toggle
        // and let the target decide.
        _ = center.togglePlayPauseCommand.addTarget { _ in forward(.playPause) }
        _ = center.playCommand.addTarget { _ in forward(.playPause) }
        _ = center.pauseCommand.addTarget { _ in forward(.playPause) }
        _ = center.nextTrackCommand.addTarget { _ in forward(.next) }
        _ = center.previousTrackCommand.addTarget { _ in forward(.previous) }
        for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand,
                        center.nextTrackCommand, center.previousTrackCommand] {
            command.isEnabled = true
        }
    }

    private func startSilentAudio() {
        guard engine == nil else { return }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else {
            Log.hybrid.error("Could not create the silent audio buffer.")
            return
        }
        buffer.frameLength = buffer.frameCapacity
        if let channels = buffer.floatChannelData {
            let frames = Int(buffer.frameLength)
            for channel in 0..<Int(format.channelCount) {
                for frame in 0..<frames {
                    channels[channel][frame] = 0
                }
            }
        }

        let newEngine = AVAudioEngine()
        let newPlayer = AVAudioPlayerNode()
        newEngine.attach(newPlayer)
        newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: format)
        do {
            try newEngine.start()
        } catch {
            Log.hybrid.error("Silent audio engine failed to start: \(error.localizedDescription, privacy: .public)")
            return
        }
        newPlayer.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
        newPlayer.play()
        engine = newEngine
        player = newPlayer
    }

    private func stopSilentAudio() {
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
    }
}
