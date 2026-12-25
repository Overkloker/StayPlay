import Foundation

/// Everything the user can configure. Saved as JSON at
/// `~/Library/Application Support/StayPlay/config.json`.
///
/// Decoding is lenient: a missing key falls back to its default, so older config files
/// keep working after new settings are added.
public struct StayPlayConfig: Codable, Equatable {
    /// 2: "remember last source" became seconds-scale (30 s) and Play/Pause-all became a setting.
    public static let currentVersion = 2

    public var version: Int
    /// Routing mode used when nothing is pinned, and as the pin's fallback.
    public var baseMode: BaseMode
    /// Active manual pin, if any.
    public var pin: Pin?
    /// Ordered priority list. Index 0 has the highest priority.
    public var priorities: [PriorityEntry]
    /// Keys StayPlay intercepts. Others pass through to macOS untouched.
    public var interceptedKeys: Set<MediaKey>
    /// When StayPlay starts a source with Play, pause any other source that's playing.
    public var pauseOtherOnSwitch: Bool
    /// When several sources play at once, Play/Pause pauses all of them, not only the first.
    public var pauseAllWhenSeveralPlay: Bool
    /// When nothing is running, Play launches the first app in the list.
    public var launchTopPriorityWhenIdle: Bool
    /// When no target exists, re-post the key to macOS (system Now Playing decides).
    /// Off by default: StayPlay's job is to keep keys away from whatever grabbed Now Playing.
    public var systemFallbackWhenNoTarget: Bool
    /// ⌥⌘P toggles a pin on the current source.
    public var pinShortcutEnabled: Bool
    /// Write debug-level entries to the trace log and os_log.
    public var debugLogging: Bool
    /// How long the last controlled source keeps priority while nothing is playing, in minutes.
    /// Short on purpose: it only has to bridge "Pause, then Play" on the same source.
    public var stickinessMinutes: Double
    /// Extra domains to treat as media sites in browsers (e.g. "example.tv").
    public var extraVideoDomains: [String]
    /// Experimental: claim system Now Playing so AirPods and Bluetooth buttons reach StayPlay.
    public var nowPlayingProxyEnabled: Bool
    /// How often the Now Playing proxy re-asserts itself, in seconds.
    public var nowPlayingReclaimSeconds: Double
    public var hasCompletedOnboarding: Bool
    /// False after the user pressed "Pause Media Keys" or a safety trip. The tap stays off until re-enabled.
    public var captureEnabled: Bool

    public init() {
        version = Self.currentVersion
        baseMode = .videoFirstIfActive
        pin = nil
        priorities = Self.defaultPriorities
        interceptedKeys = [.playPause, .next, .previous]
        pauseOtherOnSwitch = false
        pauseAllWhenSeveralPlay = true
        launchTopPriorityWhenIdle = true
        systemFallbackWhenNoTarget = false
        pinShortcutEnabled = false
        debugLogging = false
        stickinessMinutes = 0.5
        extraVideoDomains = []
        nowPlayingProxyEnabled = false
        nowPlayingReclaimSeconds = 10
        hasCompletedOnboarding = false
        captureEnabled = true
    }

    public static let `default` = StayPlayConfig()

    public static var defaultPriorities: [PriorityEntry] {
        PlayerCatalog.all.map { PriorityEntry($0) }
    }

    /// The mode the engine should use right now.
    public var mode: Mode {
        if let pin = pin {
            return .manualPin(bundleID: pin.bundleID, until: pin.until)
        }
        return baseMode.mode
    }

    public var stickiness: TimeInterval { max(0, stickinessMinutes) * 60 }

    // MARK: Codable

    enum CodingKeys: String, CodingKey {
        case version, baseMode, pin, priorities, interceptedKeys, pauseOtherOnSwitch, pauseAllWhenSeveralPlay
        case launchTopPriorityWhenIdle, systemFallbackWhenNoTarget, pinShortcutEnabled = "pinShortcutOptIn"
        case debugLogging, stickinessMinutes, extraVideoDomains, nowPlayingProxyEnabled
        case nowPlayingReclaimSeconds, hasCompletedOnboarding, captureEnabled
    }

    public init(from decoder: Decoder) throws {
        let d = StayPlayConfig()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? d.version
        baseMode = (try? c.decodeIfPresent(BaseMode.self, forKey: .baseMode)) ?? d.baseMode
        pin = (try? c.decodeIfPresent(Pin.self, forKey: .pin)) ?? nil
        priorities = (try? c.decodeIfPresent([PriorityEntry].self, forKey: .priorities)) ?? d.priorities
        interceptedKeys = (try? c.decodeIfPresent(Set<MediaKey>.self, forKey: .interceptedKeys)) ?? d.interceptedKeys
        pauseOtherOnSwitch = (try? c.decodeIfPresent(Bool.self, forKey: .pauseOtherOnSwitch)) ?? d.pauseOtherOnSwitch
        pauseAllWhenSeveralPlay = (try? c.decodeIfPresent(Bool.self, forKey: .pauseAllWhenSeveralPlay)) ?? d.pauseAllWhenSeveralPlay
        launchTopPriorityWhenIdle = (try? c.decodeIfPresent(Bool.self, forKey: .launchTopPriorityWhenIdle)) ?? d.launchTopPriorityWhenIdle
        systemFallbackWhenNoTarget = (try? c.decodeIfPresent(Bool.self, forKey: .systemFallbackWhenNoTarget)) ?? d.systemFallbackWhenNoTarget
        pinShortcutEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .pinShortcutEnabled)) ?? d.pinShortcutEnabled
        debugLogging = (try? c.decodeIfPresent(Bool.self, forKey: .debugLogging)) ?? d.debugLogging
        stickinessMinutes = (try? c.decodeIfPresent(Double.self, forKey: .stickinessMinutes)) ?? d.stickinessMinutes
        extraVideoDomains = (try? c.decodeIfPresent([String].self, forKey: .extraVideoDomains)) ?? d.extraVideoDomains
        nowPlayingProxyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .nowPlayingProxyEnabled)) ?? d.nowPlayingProxyEnabled
        nowPlayingReclaimSeconds = (try? c.decodeIfPresent(Double.self, forKey: .nowPlayingReclaimSeconds)) ?? d.nowPlayingReclaimSeconds
        hasCompletedOnboarding = (try? c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding)) ?? d.hasCompletedOnboarding
        captureEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .captureEnabled)) ?? d.captureEnabled
        migrate(from: (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0)
    }

    /// Brings settings saved by older versions in line with the current routing rules.
    private mutating func migrate(from savedVersion: Int) {
        guard savedVersion < Self.currentVersion else { return }
        if savedVersion < 2 {
            // The old 10-minute memory overrode the list order long after a pause.
            stickinessMinutes = min(stickinessMinutes, StayPlayConfig().stickinessMinutes)
        }
        version = Self.currentVersion
    }

    // MARK: JSON helpers

    public static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
