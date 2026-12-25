import AppKit
import StayPlayCore

/// Builds `MediaSource` snapshots for the apps the user cares about.
///
/// - Native players (Spotify, Music, VLC) are asked for their state with AppleScript; this is
///   fast (a few ms) and accurate.
/// - Browsers are scanned only when the current mode needs them (All Sources, a pinned browser,
///   or "pause other source"). This avoids needless Automation prompts and Apple Events.
/// - Apps that aren't running are never sent Apple Events (that would launch them).
///
/// Call from a background queue only.
final class SourceResolver {
    private let registry: ControllerRegistry

    init(registry: ControllerRegistry) {
        self.registry = registry
    }

    /// Bundle ids of supported players that are running now.
    func runningPlayerIDs() -> Set<String> {
        var ids = Set<String>()
        for info in PlayerCatalog.all where !NSRunningApplication.runningApplications(withBundleIdentifier: info.bundleID).isEmpty {
            ids.insert(info.bundleID)
        }
        return ids
    }

    /// Returns snapshots in the order of `bundleIDs`.
    func resolve(bundleIDs: [String], includeBrowsers: Bool) -> [MediaSource] {
        // Looked up only when a browser can't be read, and cached briefly (see AudioActivityProbe).
        var audibleCache: Set<String>??
        func audibleIDs() -> Set<String>? {
            if audibleCache == nil { audibleCache = .some(AudioActivityProbe.outputtingBundleIDs()) }
            return audibleCache!
        }
        var seen = Set<String>()
        var result: [MediaSource] = []
        for bundleID in bundleIDs where seen.insert(bundleID).inserted {
            guard let controller = registry.controller(for: bundleID) else { continue }
            let info = controller.info
            guard controller.isRunning else {
                result.append(.notRunning(bundleID: info.bundleID, name: info.name, kind: info.kind))
                continue
            }
            if info.kind == .browser && !includeBrowsers {
                result.append(MediaSource(bundleID: info.bundleID, name: info.name, kind: info.kind,
                                          isRunning: true, state: .unknown, hasVideo: false,
                                          detail: "Not scanned in this mode"))
                continue
            }
            var source = controller.currentSource()
            // The browser can't be asked (Automation or JavaScript from Apple Events is off). If it
            // is audibly playing, trust the system's audio activity instead of treating it as silent,
            // so it keeps its place in the list instead of handing the key to a lower source.
            if info.kind == .browser, source.isBlocked, source.state == .unknown,
               let audible = audibleIDs(), audible.contains(where: { $0 == info.bundleID || $0.hasPrefix(info.bundleID + ".") }) {
                source.state = .playing
                source.detail = (source.detail ?? "") + " (audible)"
            }
            result.append(source)
        }
        return result
    }
}

/// Asks the private MediaRemote framework which app macOS considers "Now Playing".
/// Used only for the Diagnostics view. It degrades to `nil` when the symbol is missing or
/// blocked (recent macOS versions restrict MediaRemote to entitled clients).
enum SystemNowPlayingProbe {
    private typealias GetPIDFunction = @convention(c) (DispatchQueue, @escaping @convention(block) (Int32) -> Void) -> Void

    private static let getPID: GetPIDFunction? = {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let handle = dlopen(path, RTLD_LAZY),
              let symbol = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationPID") else {
            return nil
        }
        return unsafeBitCast(symbol, to: GetPIDFunction.self)
    }()

    /// Calls `completion` on the main queue with the app name, or nil when unknown.
    static func currentApp(completion: @escaping (String?) -> Void) {
        guard let getPID = getPID else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        var finished = false
        let lock = NSLock()
        let finish: (String?) -> Void = { name in
            lock.lock()
            let alreadyDone = finished
            finished = true
            lock.unlock()
            guard !alreadyDone else { return }
            DispatchQueue.main.async { completion(name) }
        }
        getPID(DispatchQueue.global(qos: .utility)) { pid in
            guard pid > 0, let app = NSRunningApplication(processIdentifier: pid_t(pid)) else {
                finish(nil)
                return
            }
            finish(app.localizedName ?? app.bundleIdentifier)
        }
        // MediaRemote may never call back when access is denied.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) { finish(nil) }
    }
}
