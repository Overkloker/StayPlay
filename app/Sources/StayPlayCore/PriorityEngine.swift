import Foundation

/// Why the engine picked a target. Shown in the menu and in Diagnostics.
public enum DecisionRule: String, Codable, Equatable, CaseIterable {
    /// A pin is active and the pinned app is running.
    case pinned
    /// A pin is active but the pinned app isn't running, so the fallback mode decided.
    case pinnedNotRunning
    /// Video First: a video source is playing.
    case activeVideo
    /// An eligible source is playing right now.
    case playing
    /// Nothing is playing; the source that was controlled most recently is still eligible.
    case recent
    /// Nothing is playing; the highest-priority running source.
    case topRunning
    /// Nothing eligible is running; the first launchable app in the list.
    case topNotRunning
    /// Nothing can be controlled.
    case noCandidates

    public var title: String {
        switch self {
        case .pinned: return "Pinned"
        case .pinnedNotRunning: return "Pin fallback"
        case .activeVideo: return "Active video"
        case .playing: return "Currently playing"
        case .recent: return "Last controlled"
        case .topRunning: return "Top priority (running)"
        case .topNotRunning: return "Top priority (will launch)"
        case .noCandidates: return "No target"
        }
    }
}

/// The source StayPlay controlled most recently. Keeps "pause, then resume" on the same app.
public struct LastTarget: Equatable {
    public var bundleID: String
    public var at: Date

    public init(bundleID: String, at: Date) {
        self.bundleID = bundleID
        self.at = at
    }
}

/// The engine's output: which source to control, and why.
public struct Decision: Equatable {
    public var target: MediaSource?
    public var rule: DecisionRule
    public var reason: String
    /// True when the active pin has expired. The caller should clear it.
    public var pinExpired: Bool
    /// Every eligible source that is playing right now, best first (video before music in Video
    /// First, otherwise list order). Play/Pause pauses all of them, so the sound really stops.
    public var activeSources: [MediaSource]

    public init(target: MediaSource?, rule: DecisionRule, reason: String, pinExpired: Bool = false,
                activeSources: [MediaSource] = []) {
        self.target = target
        self.rule = rule
        self.reason = reason
        self.pinExpired = pinExpired
        self.activeSources = activeSources
    }
}

/// Pure, deterministic routing logic. It does no I/O, so it is fully unit-testable.
///
/// Order of evaluation for the base modes:
/// 1. *Video First only:* the first enabled video app or browser (in priority order) that is playing.
/// 2. The first enabled, eligible source that is playing.
/// 3. The most recently controlled source, if it is still controllable and within `stickiness`.
///    This lets you pause a video and resume the same video.
/// 4. The highest-priority running, controllable source.
/// 5. The highest-priority launchable app (not a browser), which StayPlay can launch on Play.
///
/// Music Only considers only entries of kind `.music`.
public struct PriorityEngine {
    /// How long the "last controlled" source keeps priority while nothing is playing.
    public var stickiness: TimeInterval

    public init(stickiness: TimeInterval = 10 * 60) {
        self.stickiness = stickiness
    }

    public func decide(mode: Mode,
                       fallback: BaseMode,
                       priorities: [PriorityEntry],
                       sources: [MediaSource],
                       lastTarget: LastTarget? = nil,
                       now: Date = Date()) -> Decision {
        let index = SourceIndex(priorities: priorities, sources: sources)

        switch mode {
        case .musicOnly:
            return evaluate(base: .musicOnly, index: index, lastTarget: lastTarget, now: now)

        case .videoFirstIfActive:
            return evaluate(base: .videoFirstIfActive, index: index, lastTarget: lastTarget, now: now)

        case let .manualPin(bundleID, until):
            if let until = until, until <= now {
                var decision = evaluate(base: fallback, index: index, lastTarget: lastTarget, now: now)
                decision.pinExpired = true
                decision.reason = "Pin expired. " + decision.reason
                return decision
            }

            let pinned = index.source(for: bundleID)
            let span = until == nil ? "until you unpin" : "for a limited time"
            if pinned.isControllable {
                return Decision(target: pinned, rule: .pinned, reason: "Pinned to \(pinned.name) \(span).")
            }

            let fallbackDecision = evaluate(base: fallback, index: index, lastTarget: lastTarget, now: now)
            if let target = fallbackDecision.target, target.isRunning {
                let why = pinned.isRunning ? "has nothing to control" : "isn't running"
                return Decision(target: target,
                                rule: .pinnedNotRunning,
                                reason: "\(pinned.name) is pinned but \(why). \(fallbackDecision.reason)")
            }
            // Nothing else is running: target the pinned app, so Play can launch it.
            return Decision(target: pinned,
                            rule: .pinned,
                            reason: "Pinned to \(pinned.name) \(span). It isn't running yet.")
        }
    }

    // MARK: - Base modes

    private func evaluate(base: BaseMode, index: SourceIndex, lastTarget: LastTarget?, now: Date) -> Decision {
        var decision = evaluateTarget(base: base, index: index, lastTarget: lastTarget, now: now)
        guard let target = decision.target, target.isPlaying else { return decision }
        var active = index.enabledEntries
            .filter { base == .videoFirstIfActive || $0.kind == .music }
            .map { index.source(for: $0) }
            .filter { $0.isPlaying && $0.isControllable }
        if base == .videoFirstIfActive {
            // Stable: video sources first, each group in list order.
            active = active.filter { $0.kind != .music } + active.filter { $0.kind == .music }
        }
        decision.activeSources = active
        return decision
    }

    private func evaluateTarget(base: BaseMode, index: SourceIndex, lastTarget: LastTarget?, now: Date) -> Decision {
        let eligible: [MediaSource] = index.enabledEntries
            .filter { base == .videoFirstIfActive || $0.kind == .music }
            .map { index.source(for: $0) }

        guard !eligible.isEmpty else {
            return Decision(target: nil, rule: .noCandidates,
                            reason: "No enabled sources for \(base.displayName).")
        }

        if base == .videoFirstIfActive,
           let video = eligible.first(where: { $0.kind != .music && $0.isPlaying && $0.isControllable }) {
            return Decision(target: video, rule: .activeVideo, reason: "\(video.name) is playing video.")
        }

        if let playing = eligible.first(where: { $0.isPlaying && $0.isControllable }) {
            return Decision(target: playing, rule: .playing, reason: "\(playing.name) is playing.")
        }

        if let last = lastTarget,
           now.timeIntervalSince(last.at) <= stickiness,
           let recent = eligible.first(where: { $0.bundleID == last.bundleID && $0.isControllable }) {
            return Decision(target: recent, rule: .recent,
                            reason: "Nothing is playing. \(recent.name) was controlled most recently.")
        }

        if let running = eligible.first(where: { $0.isControllable }) {
            return Decision(target: running, rule: .topRunning,
                            reason: "Nothing is playing. \(running.name) is your top running source.")
        }

        if let launchable = eligible.first(where: { $0.kind != .browser }) {
            return Decision(target: launchable, rule: .topNotRunning,
                            reason: "Nothing is running. \(launchable.name) is first in your list.")
        }

        return Decision(target: nil, rule: .noCandidates,
                        reason: "No running source can be controlled.")
    }
}

/// Joins the priority list with the latest source snapshots.
struct SourceIndex {
    let enabledEntries: [PriorityEntry]
    private let entriesByID: [String: PriorityEntry]
    private let sourcesByID: [String: MediaSource]

    init(priorities: [PriorityEntry], sources: [MediaSource]) {
        enabledEntries = priorities.filter { $0.enabled }
        var entries: [String: PriorityEntry] = [:]
        for entry in priorities where entries[entry.bundleID] == nil {
            entries[entry.bundleID] = entry
        }
        entriesByID = entries
        var map: [String: MediaSource] = [:]
        for source in sources where map[source.bundleID] == nil {
            map[source.bundleID] = source
        }
        sourcesByID = map
    }

    func source(for entry: PriorityEntry) -> MediaSource {
        if var source = sourcesByID[entry.bundleID] {
            // The user's kind classification wins over the resolver's guess.
            source.kind = entry.kind
            return source
        }
        return .notRunning(bundleID: entry.bundleID, name: entry.name, kind: entry.kind)
    }

    func source(for bundleID: String) -> MediaSource {
        if let entry = entriesByID[bundleID] {
            return source(for: entry)
        }
        if let source = sourcesByID[bundleID] {
            return source
        }
        if let info = PlayerCatalog.info(for: bundleID) {
            return .notRunning(bundleID: info.bundleID, name: info.name, kind: info.kind)
        }
        return .notRunning(bundleID: bundleID, name: bundleID, kind: .music)
    }
}
