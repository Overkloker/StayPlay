import Foundation

/// What kind of media a source produces. The priority engine uses it to decide eligibility.
public enum SourceKind: String, Codable, CaseIterable, Hashable, Identifiable {
    case music
    case videoApp
    case browser

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .music: return "Music"
        case .videoApp: return "Video app"
        case .browser: return "Browser"
        }
    }

    public var symbolName: String {
        switch self {
        case .music: return "music.note"
        case .videoApp: return "film"
        case .browser: return "globe"
        }
    }
}

public enum PlaybackState: String, Codable, Hashable {
    case playing
    case paused
    case stopped
    case unknown
    case notRunning

    public var displayName: String {
        switch self {
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .stopped: return "Stopped"
        case .unknown: return "Unknown"
        case .notRunning: return "Not running"
        }
    }

    public var glyph: String {
        switch self {
        case .playing: return "▶︎"
        case .paused: return "⏸"
        case .stopped: return "■"
        case .unknown: return "?"
        case .notRunning: return "○"
        }
    }

    /// Parses the strings returned by AppleScript (`player state as string`)
    /// and by StayPlay's browser probe JavaScript.
    public init(scriptValue: String?) {
        switch scriptValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "playing", "true": self = .playing
        case "paused", "false": self = .paused
        case "stopped", "none": self = .stopped
        default: self = .unknown
        }
    }
}

/// A point-in-time view of one media source (one app).
public struct MediaSource: Equatable, Hashable, Identifiable {
    public var bundleID: String
    public var name: String
    public var kind: SourceKind
    public var isRunning: Bool
    public var state: PlaybackState
    /// For browsers: at least one tab with a known video/audio site was found.
    /// Video apps always report `true` while running.
    public var hasVideo: Bool
    /// Human readable detail, e.g. "YouTube — Lo-fi beats".
    public var detail: String?
    /// StayPlay can see the source (e.g. it is audible) but can't send it commands, because
    /// Automation or "Allow JavaScript from Apple Events" is off. It still counts as playing,
    /// so a lower source never gets the key in its place, but it is never picked otherwise.
    public var isBlocked: Bool

    public var id: String { bundleID }

    public init(bundleID: String,
                name: String,
                kind: SourceKind,
                isRunning: Bool,
                state: PlaybackState,
                hasVideo: Bool = false,
                detail: String? = nil,
                isBlocked: Bool = false) {
        self.bundleID = bundleID
        self.name = name
        self.kind = kind
        self.isRunning = isRunning
        self.state = isRunning ? state : .notRunning
        self.hasVideo = hasVideo
        self.detail = detail
        self.isBlocked = isBlocked
    }

    public var isPlaying: Bool { isRunning && state == .playing }

    /// A running source StayPlay can send commands to. Browsers count only when a media tab exists.
    public var isControllable: Bool {
        isRunning && !isBlocked && (kind != .browser || hasVideo)
    }

    public static func notRunning(bundleID: String, name: String, kind: SourceKind) -> MediaSource {
        MediaSource(bundleID: bundleID, name: name, kind: kind, isRunning: false, state: .notRunning)
    }

    /// Compact summary for trace lines, e.g. "Spotify ▶︎".
    public var traceSummary: String {
        var s = "\(name) \(state.glyph)"
        if kind == .browser && isRunning {
            s += hasVideo ? " [media tab]" : " [no media tab]"
        }
        if isBlocked { s += " [can't control]" }
        return s
    }
}

/// Static description of a player StayPlay knows how to control.
public struct PlayerInfo: Equatable, Hashable, Identifiable {
    public let bundleID: String
    public let name: String
    public let kind: SourceKind

    public var id: String { bundleID }

    public init(bundleID: String, name: String, kind: SourceKind) {
        self.bundleID = bundleID
        self.name = name
        self.kind = kind
    }
}

/// All players StayPlay ships controllers for.
public enum PlayerCatalog {
    public static let spotify = PlayerInfo(bundleID: "com.spotify.client", name: "Spotify", kind: .music)
    public static let appleMusic = PlayerInfo(bundleID: "com.apple.Music", name: "Music", kind: .music)
    public static let vlc = PlayerInfo(bundleID: "org.videolan.vlc", name: "VLC", kind: .videoApp)
    public static let safari = PlayerInfo(bundleID: "com.apple.Safari", name: "Safari", kind: .browser)
    public static let chrome = PlayerInfo(bundleID: "com.google.Chrome", name: "Google Chrome", kind: .browser)
    public static let arc = PlayerInfo(bundleID: "company.thebrowser.Browser", name: "Arc", kind: .browser)
    public static let edge = PlayerInfo(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", kind: .browser)
    public static let brave = PlayerInfo(bundleID: "com.brave.Browser", name: "Brave", kind: .browser)

    public static let all: [PlayerInfo] = [spotify, appleMusic, vlc, safari, chrome, arc, edge, brave]

    /// Browsers that understand Chrome's `execute javascript` AppleScript command.
    public static let chromiumBrowserIDs: Set<String> = [chrome.bundleID, arc.bundleID, edge.bundleID, brave.bundleID]

    public static func info(for bundleID: String) -> PlayerInfo? {
        all.first { $0.bundleID == bundleID }
    }
}

/// One row of the user's ordered priority list.
public struct PriorityEntry: Codable, Hashable, Identifiable {
    public var bundleID: String
    public var name: String
    public var kind: SourceKind
    public var enabled: Bool

    public var id: String { bundleID }

    public init(bundleID: String, name: String, kind: SourceKind, enabled: Bool = true) {
        self.bundleID = bundleID
        self.name = name
        self.kind = kind
        self.enabled = enabled
    }

    public init(_ info: PlayerInfo, enabled: Bool = true) {
        self.init(bundleID: info.bundleID, name: info.name, kind: info.kind, enabled: enabled)
    }
}

/// The non-pinned modes. Also used as the fallback when a pin cannot be honoured.
///
/// `videoFirstIfActive` keeps its raw value so saved configs still load; it now means "All Sources":
/// every enabled source takes part and the list order alone decides between them.
public enum BaseMode: String, Codable, CaseIterable, Hashable, Identifiable {
    case musicOnly
    case videoFirstIfActive

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .musicOnly: return "Music Only"
        case .videoFirstIfActive: return "All Sources"
        }
    }

    public var explanation: String {
        switch self {
        case .musicOnly:
            return "Only music apps get the keys. Browsers and video apps are ignored."
        case .videoFirstIfActive:
            return "Keys go to whatever is playing. When several play, or none, your list order decides."
        }
    }

    public var mode: Mode {
        switch self {
        case .musicOnly: return .musicOnly
        case .videoFirstIfActive: return .videoFirstIfActive
        }
    }
}

/// A manual pin to one app, optionally ending at a set time.
public struct Pin: Codable, Equatable, Hashable {
    public var bundleID: String
    public var until: Date?

    public init(bundleID: String, until: Date? = nil) {
        self.bundleID = bundleID
        self.until = until
    }

    public func isExpired(at now: Date) -> Bool {
        guard let until = until else { return false }
        return until <= now
    }
}

/// The effective routing mode.
public enum Mode: Equatable, Hashable {
    case musicOnly
    case videoFirstIfActive
    case manualPin(bundleID: String, until: Date?)

    public var displayName: String {
        switch self {
        case .musicOnly: return "Music Only"
        case .videoFirstIfActive: return "All Sources"
        case .manualPin: return "Pinned"
        }
    }
}
