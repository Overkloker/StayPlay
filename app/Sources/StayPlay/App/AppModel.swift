import AppKit
import Combine
import StayPlayCore

/// Where a command came from.
enum CommandOrigin: String {
    case keyboard = "Keyboard"
    case nowPlaying = "Now Playing"
    case menu = "Menu"
    case shortcut = "Shortcut"
}

/// A problem the user can fix, shown in the menu.
struct Issue: Identifiable, Hashable {
    enum Action: Hashable {
        case openAccessibility
        case openAutomation
        case javaScriptHelp
        case enableCapture
        case none
    }

    let id: String
    let title: String
    let detail: String
    let action: Action
}

/// The app coordinator: wires the event tap, source resolver, priority engine and controllers
/// together, and publishes state for the UI.
///
/// Threading:
/// - `@Published` properties change on the main thread only.
/// - Key handling, source resolution and AppleScript run on `workQueue` (serial), so commands
///   are executed in the order the keys were pressed.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let configStore: ConfigStore
    let permissions = PermissionsManager.shared
    let trace = TraceStore.shared
    let chromiumFlags = ChromiumFlagChecker()

    @Published private(set) var tapStatus: MediaKeyTap.Status = .stopped
    /// Why media key capture is off on purpose (safe mode, paused by the user, or a watchdog trip).
    @Published private(set) var safetyNotice: String?
    @Published private(set) var sources: [MediaSource] = []
    @Published private(set) var preview: Decision?
    @Published private(set) var lastAction: String?
    @Published private(set) var issues: [Issue] = []
    @Published private(set) var systemNowPlaying: String?
    @Published private(set) var nowPlayingProxyRunning = false
    @Published private(set) var launchAtLoginEnabled = LaunchAtLogin.isEnabled
    @Published private(set) var launchAtLoginMessage: String?

    var isTapActive: Bool { tapStatus.isActive }

    var currentTarget: MediaSource? { preview?.target }

    var sourcesByID: [String: MediaSource] {
        var map: [String: MediaSource] = [:]
        for source in sources { map[source.bundleID] = source }
        return map
    }

    private let registry: ControllerRegistry
    private let resolver: SourceResolver
    private let tap: MediaKeyTap
    private let nowPlaying = NowPlayingProxy()
    private let workQueue = DispatchQueue(label: "com.overkloker.stayplay.work", qos: .userInitiated)

    // workQueue only
    private var lastTarget: LastTarget?
    private var refreshPending = false

    // main thread only
    private var cancellables = Set<AnyCancellable>()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var healthTimer: Timer?
    private var pinTimer: Timer?
    private var refreshTimer: Timer?
    private var started = false

    private init() {
        let store = ConfigStore()
        let controllers = ControllerRegistry(matcherProvider: {
            VideoSiteMatcher(extraDomains: store.snapshot.extraVideoDomains)
        })
        configStore = store
        registry = controllers
        resolver = SourceResolver(registry: controllers)
        tap = MediaKeyTap(settings: AppModel.tapSettings(from: store.config))
    }

    private static func tapSettings(from config: StayPlayConfig) -> MediaKeyTap.Settings {
        MediaKeyTap.Settings(interceptedKeys: config.interceptedKeys,
                             pinShortcutEnabled: config.pinShortcutEnabled,
                             enabled: true)
    }

    // MARK: - Lifecycle

    /// Call once on the main thread at launch.
    func start() {
        guard !started else { return }
        started = true

        let config = configStore.config
        trace.setDebug(config.debugLogging)
        trace.info("App", "StayPlay started. Mode: \(config.mode.displayName).")

        // Safe mode: if the last session didn't end with a normal quit (crash, freeze, force quit),
        // media key capture stays off until the user turns it on.
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Self.sessionActiveKey) {
            safetyNotice = "StayPlay didn't quit cleanly last time, so media key capture is off until you turn it on."
            trace.warning("App", "Previous session ended abnormally. Starting in safe mode (event tap off).")
        } else if !config.captureEnabled {
            safetyNotice = "Media keys are paused. Turn them on when you're ready."
        }
        defaults.set(true, forKey: Self.sessionActiveKey)
        tap.onTripped = { [weak self] reason in
            guard let self = self else { return }
            self.safetyNotice = "Media keys were switched off for safety: \(reason). They stay off until you turn them on."
            self.configStore.update { $0.captureEnabled = false }
            self.trace.error("EventTap", "Watchdog switched the tap off: \(reason).")
            self.updatePermissionIssue()
        }

        tap.onMediaKey = { [weak self] key in
            self?.workQueue.async { self?.process(key: key, origin: .keyboard) }
        }
        tap.onPinShortcut = { [weak self] in
            DispatchQueue.main.async { self?.togglePinOnCurrent() }
        }
        tap.onStatusChange = { [weak self] status in
            self?.tapStatus = status
            self?.updatePermissionIssue()
        }
        tap.onTapReenabled = { [weak self] reason in
            self?.trace.warning("EventTap", "macOS disabled the tap (\(reason)); re-enabled.")
        }

        nowPlaying.onCommand = { [weak self] key in
            guard let self = self else { return }
            self.workQueue.async { self.process(key: key, origin: .nowPlaying) }
        }
        nowPlaying.titleProvider = { [weak self] in
            if let name = self?.preview?.target?.name { return "StayPlay → \(name)" }
            return "StayPlay"
        }

        permissions.onAccessibilityChange = { [weak self] granted in
            guard let self = self else { return }
            self.trace.info("Permissions", granted ? "Accessibility granted." : "Accessibility revoked.")
            if granted { self.startTap() } else { self.updatePermissionIssue() }
        }
        permissions.startPolling()

        // Views observing the model also re-render when the config changes (e.g. menu bar icon).
        configStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        configStore.$config
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newConfig in self?.apply(config: newConfig) }
            .store(in: &cancellables)

        observeWorkspace()
        observePlayerNotifications()

        // Start capturing only after the UI has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.startTap(quiet: true) }
        schedulePinTimer(for: config.pin)
        if config.nowPlayingProxyEnabled { startNowPlayingProxy(config) }

        let health = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.healthCheck() }
        health.tolerance = 1
        RunLoop.main.add(health, forMode: .common)
        healthTimer = health

        chromiumFlags.refresh()
        refresh()
    }

    static let sessionActiveKey = "StayPlay.sessionActive"

    func shutdown() {
        UserDefaults.standard.set(false, forKey: Self.sessionActiveKey)
        tap.stop()
        nowPlaying.stop()
        configStore.saveNow()
    }

    // MARK: - Event tap

    /// Creates the tap. `quiet` suppresses repeated failure logs from the health check.
    func startTap(quiet: Bool = false) {
        // Never start while capture is deliberately off (safe mode, paused, watchdog trip).
        guard safetyNotice == nil, configStore.config.captureEnabled, !tap.isTripped else {
            updatePermissionIssue()
            return
        }
        // Every permission the tap needs must be confirmed first.
        if configStore.config.pinShortcutEnabled && !permissions.inputMonitoringGranted {
            tapStatus = .failed("Input Monitoring access is needed for the ⌥⌘P shortcut.")
            updatePermissionIssue()
            return
        }
        guard permissions.accessibilityGranted || AXIsProcessTrusted() else {
            tapStatus = .failed("Accessibility access is needed to capture media keys.")
            updatePermissionIssue()
            return
        }
        if tap.start() {
            trace.info("EventTap", "Media keys are captured. Status: \(tapStatus).")
        } else if !quiet {
            trace.error("EventTap", "Couldn't create the event tap. Check Accessibility permission.")
        }
        updatePermissionIssue()
    }

    /// Emergency stop: switches media key capture off right now, and keeps it off across launches.
    func suspendCapture() {
        tap.stop()
        configStore.update { $0.captureEnabled = false }
        safetyNotice = "Media keys are paused. Turn them on when you're ready."
        trace.warning("EventTap", "Media keys paused by the user.")
        updatePermissionIssue()
    }

    /// Turns capture back on after safe mode, a pause or a watchdog trip.
    func enableCapture() {
        safetyNotice = nil
        tap.resetSafety()
        configStore.update { $0.captureEnabled = true }
        trace.info("EventTap", "Media keys turned on by the user.")
        // `update` applies synchronously on main, so the guard in startTap sees the new value.
        startTap()
    }

    func restartTap() {
        trace.info("EventTap", "Restarting the event tap.")
        startTap()
    }

    private func healthCheck() {
        if tap.isRunning {
            tap.ensureEnabled()
        } else if safetyNotice == nil, configStore.config.captureEnabled, !tap.isTripped, AXIsProcessTrusted() {
            let wasActive = tapStatus.isActive
            if wasActive {
                trace.warning("EventTap", "Tap missing while Accessibility is granted; recreating it.")
            }
            startTap(quiet: !wasActive)
        }
        if let pin = configStore.config.pin, pin.isExpired(at: Date()) {
            expirePin()
        }
    }

    private func updatePermissionIssue() {
        var list = issues.filter { $0.id != "accessibility" && $0.id != "safety" }
        if let notice = safetyNotice {
            list.insert(Issue(id: "safety", title: "Media keys are off", detail: notice,
                              action: .enableCapture), at: 0)
        } else if !isTapActive {
            list.insert(Issue(id: "accessibility",
                              title: "Media keys aren't captured",
                              detail: "Grant Accessibility access so StayPlay can capture media keys.",
                              action: .openAccessibility), at: 0)
        }
        issues = list
    }

    // MARK: - Config side effects

    private func apply(config: StayPlayConfig) {
        trace.setDebug(config.debugLogging)
        tap.updateSettings(Self.tapSettings(from: config))
        schedulePinTimer(for: config.pin)
        if config.nowPlayingProxyEnabled {
            startNowPlayingProxy(config)
        } else if nowPlaying.isRunning {
            nowPlaying.stop()
            nowPlayingProxyRunning = false
            trace.info("Hybrid", "Now Playing proxy stopped.")
        }
        scheduleRefresh()
    }

    private func startNowPlayingProxy(_ config: StayPlayConfig) {
        let wasRunning = nowPlaying.isRunning
        nowPlaying.start(reclaimInterval: config.nowPlayingReclaimSeconds)
        nowPlayingProxyRunning = nowPlaying.isRunning
        if !wasRunning {
            trace.info("Hybrid", "Now Playing proxy started (re-claims every \(Int(config.nowPlayingReclaimSeconds)) s).")
        }
    }

    // MARK: - Modes and pins (main thread)

    func setBaseMode(_ mode: BaseMode) {
        configStore.update { config in
            config.baseMode = mode
            config.pin = nil
        }
        trace.info("Mode", "Mode set to \(mode.displayName).")
    }

    /// Pins `bundleID`, or the current target when nil. `duration == nil` means until unpinned.
    func pin(bundleID: String? = nil, duration: TimeInterval?) {
        guard let id = bundleID ?? pinCandidate() else {
            trace.warning("Mode", "Nothing to pin: no source is running.")
            return
        }
        let until = duration.map { Date().addingTimeInterval($0) }
        configStore.update { $0.pin = Pin(bundleID: id, until: until) }
        let name = displayName(for: id)
        trace.info("Mode", until == nil ? "Pinned to \(name) until unpinned." : "Pinned to \(name) for \(Int((duration ?? 0) / 60)) min.")
    }

    /// Keeps the pinned app, changes only how long the pin lasts.
    func setPinDuration(_ duration: TimeInterval?) {
        guard let current = configStore.config.pin else { return }
        pin(bundleID: current.bundleID, duration: duration)
    }

    func unpin() {
        guard configStore.config.pin != nil else { return }
        configStore.update { $0.pin = nil }
        trace.info("Mode", "Unpinned.")
    }

    func togglePinOnCurrent() {
        if configStore.config.pin != nil {
            unpin()
        } else {
            pin(duration: nil)
        }
    }

    private func pinCandidate() -> String? {
        if let target = preview?.target, target.isRunning { return target.bundleID }
        let byID = sourcesByID
        let enabled = configStore.config.priorities.filter { $0.enabled }
        if let playing = enabled.first(where: { byID[$0.bundleID]?.isPlaying == true }) { return playing.bundleID }
        if let running = enabled.first(where: { byID[$0.bundleID]?.isRunning == true }) { return running.bundleID }
        return preview?.target?.bundleID ?? enabled.first?.bundleID
    }

    func displayName(for bundleID: String) -> String {
        if let entry = configStore.config.priorities.first(where: { $0.bundleID == bundleID }) { return entry.name }
        if let info = PlayerCatalog.info(for: bundleID) { return info.name }
        return bundleID
    }

    private func schedulePinTimer(for pin: Pin?) {
        pinTimer?.invalidate()
        pinTimer = nil
        guard let until = pin?.until else { return }
        let interval = until.timeIntervalSinceNow
        if interval <= 0 {
            expirePin()
            return
        }
        let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in
            self?.expirePin()
        }
        RunLoop.main.add(timer, forMode: .common)
        pinTimer = timer
    }

    private func expirePin() {
        guard let pin = configStore.config.pin, pin.isExpired(at: Date()) else { return }
        configStore.update { $0.pin = nil }
        trace.info("Mode", "Pin on \(displayName(for: pin.bundleID)) expired. Back to \(configStore.config.baseMode.displayName).")
    }

    // MARK: - Commands

    /// Sends a command from the menu's transport buttons through the same pipeline as the keys.
    func send(_ key: MediaKey, origin: CommandOrigin = .menu) {
        workQueue.async { self.process(key: key, origin: origin) }
    }

    /// The core pipeline: key → sources → rule → action → result. Runs on `workQueue`.
    private func process(key: MediaKey, origin: CommandOrigin) {
        let started = Date()
        let config = configStore.snapshot
        let sources = resolveSources(config)
        let engine = PriorityEngine(stickiness: config.stickiness)
        let decision = engine.decide(mode: config.mode,
                                     fallback: config.baseMode,
                                     priorities: config.priorities,
                                     sources: sources,
                                     lastTarget: lastTarget,
                                     now: started)
        if decision.pinExpired {
            DispatchQueue.main.async { self.expirePin() }
        }

        let command = PlayerCommand(key)
        var action = "none"
        var outcome: String?
        var level: TraceEntry.Level = .info
        var failure: ControllerError?

        if let target = decision.target, let controller = registry.controller(for: target.bundleID) {
            action = "\(target.name).\(command.displayName)"
            if !target.isRunning && !config.launchTopPriorityWhenIdle {
                failure = .notRunning(app: target.name)
            } else if !target.isRunning && command != .playPause {
                failure = .notRunning(app: target.name)
            } else {
                if config.pauseOtherOnSwitch && command == .playPause && target.isRunning && !target.isPlaying {
                    pauseOthers(except: target, in: sources)
                }
                if command == .playPause && config.pauseAllWhenSeveralPlay && decision.activeSources.count > 1 {
                    // Several sources are playing: stop all of them, so the sound really stops.
                    var paused: [String] = []
                    for source in decision.activeSources {
                        guard let other = registry.controller(for: source.bundleID) else { continue }
                        switch other.perform(.pause) {
                        case .success:
                            paused.append(source.name)
                        case .failure(let error):
                            if source.bundleID == target.bundleID { failure = error }
                            trace.warning("Key", "Couldn't pause \(source.name): \(error.message)")
                        }
                    }
                    if failure == nil {
                        outcome = "ok (paused \(paused.joined(separator: " + ")))"
                        lastTarget = LastTarget(bundleID: target.bundleID, at: Date())
                    }
                } else {
                    switch controller.perform(command) {
                    case .success(let message):
                        outcome = "ok (\(message))"
                        lastTarget = LastTarget(bundleID: target.bundleID, at: Date())
                    case .failure(let error):
                        failure = error
                    }
                }
            }
        } else if decision.target != nil {
            failure = .script(app: decision.target?.name ?? "?", AppleScriptError(code: -1, message: "No controller for this app."))
        }

        if let failure = failure {
            outcome = "failed: \(failure.message)"
            level = .error
        } else if decision.target == nil {
            if config.systemFallbackWhenNoTarget {
                SystemMediaKeyPoster.post(key)
                action = "system fallback"
                outcome = "posted to macOS"
            } else {
                outcome = "consumed (no target)"
                level = .warning
            }
        }

        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        let sourceList = sources.filter { $0.isRunning }.map(\.traceSummary).joined(separator: ", ")
        let line = "\(key.glyph) \(key.displayName) [\(origin.rawValue)] → sources[\(sourceList.isEmpty ? "none running" : sourceList)] → rule: \(decision.rule.title) (\(decision.reason)) → action: \(action) → \(outcome ?? "ok") · \(elapsed) ms"
        trace.record(level, "Key", line)

        let summary: String
        if let failure = failure {
            summary = failure.message
        } else if let target = decision.target {
            summary = "\(key.displayName) → \(target.name)"
        } else {
            summary = "\(key.displayName): no target"
        }

        DispatchQueue.main.async {
            self.lastAction = summary
            self.updateIssues(after: failure, target: decision.target)
        }

        // Refresh the snapshot shortly after, so the menu shows the new state.
        workQueue.asyncAfter(deadline: .now() + 0.35) { self.refreshNowOnQueue() }
    }

    private func pauseOthers(except target: MediaSource, in sources: [MediaSource]) {
        for other in sources where other.bundleID != target.bundleID && other.isPlaying {
            guard let controller = registry.controller(for: other.bundleID) else { continue }
            switch controller.perform(.pause) {
            case .success:
                trace.info("Key", "Paused \(other.name) before switching to \(target.name).")
            case .failure(let error):
                trace.warning("Key", "Couldn't pause \(other.name): \(error.message)")
            }
        }
    }

    private func updateIssues(after failure: ControllerError?, target: MediaSource?) {
        var list = issues
        guard let target = target else { return }
        let automationID = "automation-\(target.bundleID)"
        let javaScriptID = "javascript-\(target.bundleID)"
        switch failure {
        case .some(.automationDenied(let app)):
            if !list.contains(where: { $0.id == automationID }) {
                list.append(Issue(id: automationID, title: "Allow StayPlay to control \(app)",
                                  detail: ControllerError.automationDenied(app: app).message,
                                  action: .openAutomation))
            }
        case .some(.javaScriptDisabled(let app)):
            if !list.contains(where: { $0.id == javaScriptID }) {
                list.append(Issue(id: javaScriptID, title: "Allow JavaScript in \(app)",
                                  detail: ControllerError.javaScriptHelp(for: app),
                                  action: .javaScriptHelp))
            }
        case .none:
            list.removeAll { $0.id == automationID || $0.id == javaScriptID }
        default:
            break
        }
        issues = list
    }

    func dismissIssue(_ issue: Issue) {
        issues.removeAll { $0.id == issue.id }
    }

    // MARK: - Sources

    private func needsBrowsers(_ config: StayPlayConfig) -> Bool {
        if config.baseMode == .videoFirstIfActive || config.pauseOtherOnSwitch { return true }
        if let pin = config.pin, PlayerCatalog.info(for: pin.bundleID)?.kind == .browser { return true }
        if config.priorities.contains(where: { $0.enabled && $0.kind != .browser && PlayerCatalog.info(for: $0.bundleID)?.kind == .browser }) {
            // A browser the user reclassified as music/video must be scanned in every mode.
            return true
        }
        return false
    }

    private func relevantBundleIDs(_ config: StayPlayConfig) -> [String] {
        var ids = config.priorities.filter { $0.enabled }.map(\.bundleID)
        if let pin = config.pin, !ids.contains(pin.bundleID) { ids.append(pin.bundleID) }
        return ids
    }

    private func resolveSources(_ config: StayPlayConfig) -> [MediaSource] {
        resolver.resolve(bundleIDs: relevantBundleIDs(config), includeBrowsers: needsBrowsers(config))
    }

    /// Refreshes the published snapshot and the "what would happen" preview.
    func refresh() {
        workQueue.async { self.refreshNowOnQueue() }
    }

    /// Coalesces bursts of refresh requests (app launches, notifications).
    func scheduleRefresh(after delay: TimeInterval = 0.3) {
        workQueue.async {
            guard !self.refreshPending else { return }
            self.refreshPending = true
            self.workQueue.asyncAfter(deadline: .now() + delay) {
                self.refreshPending = false
                self.refreshNowOnQueue()
            }
        }
    }

    private func refreshNowOnQueue() {
        let config = configStore.snapshot
        let sources = resolveSources(config)
        let decision = PriorityEngine(stickiness: config.stickiness).decide(mode: config.mode,
                                                                           fallback: config.baseMode,
                                                                           priorities: config.priorities,
                                                                           sources: sources,
                                                                           lastTarget: lastTarget,
                                                                           now: Date())
        let problems = sourceProblems(for: config)
        trace.debug("Resolver", "Snapshot: \(sources.map(\.traceSummary).joined(separator: ", ")) → preview: \(decision.target?.name ?? "none") (\(decision.rule.title))")
        DispatchQueue.main.async {
            self.sources = sources
            self.preview = decision
            self.syncSourceIssues(problems)
            if decision.pinExpired { self.expirePin() }
        }
        if trace.isDebugEnabled {
            SystemNowPlayingProbe.currentApp { [weak self] name in
                self?.systemNowPlaying = name
            }
        }
    }

    /// Browsers the user relies on that StayPlay can't read yet: (bundle id, name, kind of problem).
    private func sourceProblems(for config: StayPlayConfig) -> [(id: String, name: String, javaScript: Bool)] {
        var result: [(id: String, name: String, javaScript: Bool)] = []
        for entry in config.priorities where entry.enabled {
            guard let info = PlayerCatalog.info(for: entry.bundleID), info.kind == .browser,
                  !NSRunningApplication.runningApplications(withBundleIdentifier: info.bundleID).isEmpty else { continue }
            if !AutomationPermissions.shared.isAuthorized(info.bundleID) {
                result.append((info.bundleID, info.name, false))
            } else if (registry.controller(for: info.bundleID) as? BrowserVideoController)?.javaScriptBlocked == true {
                result.append((info.bundleID, info.name, true))
            }
        }
        return result
    }

    private func syncSourceIssues(_ problems: [(id: String, name: String, javaScript: Bool)]) {
        let browserIDs = Set(PlayerCatalog.all.filter { $0.kind == .browser }.map(\.bundleID))
        // Replace issues for browsers with the live state; keep every other issue as it is.
        var list = issues.filter { issue in
            guard let dash = issue.id.firstIndex(of: "-") else { return true }
            let prefix = issue.id[..<dash]
            guard prefix == "automation" || prefix == "javascript" else { return true }
            let bundleID = String(issue.id[issue.id.index(after: dash)...])
            return !browserIDs.contains(bundleID)
        }
        for problem in problems {
            if problem.javaScript {
                list.append(Issue(id: "javascript-\(problem.id)", title: "Allow JavaScript in \(problem.name)",
                                  detail: ControllerError.javaScriptHelp(for: problem.name), action: .javaScriptHelp))
            } else {
                list.append(Issue(id: "automation-\(problem.id)", title: "Allow StayPlay to control \(problem.name)",
                                  detail: ControllerError.automationDenied(app: problem.name).message, action: .openAutomation))
            }
        }
        if list != issues { issues = list }
    }

    /// The menu is open: refresh now and every few seconds while visible.
    func menuDidOpen() {
        refresh()
        if trace.isDebugEnabled == false {
            SystemNowPlayingProbe.currentApp { [weak self] name in self?.systemNowPlaying = name }
        }
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in self?.scheduleRefresh(after: 0) }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    func menuDidClose() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func probeSystemNowPlaying() {
        SystemNowPlayingProbe.currentApp { [weak self] name in self?.systemNowPlaying = name }
    }

    // MARK: - Launch at login

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchAtLoginMessage = LaunchAtLogin.requiresApproval
                ? "Approve StayPlay in System Settings › General › Login Items."
                : nil
        } catch {
            launchAtLoginMessage = "Couldn't change the login item: \(error.localizedDescription)"
            trace.error("App", launchAtLoginMessage ?? "")
        }
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
    }

    // MARK: - System notifications

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        let supported = Set(PlayerCatalog.all.map(\.bundleID))

        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.trace.info("System", "Woke from sleep; recreating the event tap.")
            // Give the HID system a moment after wake.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.startTap() }
            self.scheduleRefresh(after: 1.5)
            if self.nowPlaying.isRunning { self.nowPlaying.claim() }
        })

        workspaceObservers.append(center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.trace.info("System", "Session became active; recreating the event tap.")
            self.startTap()
        })

        workspaceObservers.append(center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.healthCheck()
        })

        let appChange: (Notification) -> Void = { [weak self] note in
            guard let self = self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier, supported.contains(id) else { return }
            let launched = note.name == NSWorkspace.didLaunchApplicationNotification
            self.trace.debug("System", "\(app.localizedName ?? id) \(launched ? "launched" : "quit").")
            self.scheduleRefresh(after: launched ? 1.5 : 0.2)
            if self.chromiumFlagsRelevant(id) { self.chromiumFlags.refresh() }
        }
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: appChange))
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: appChange))
    }

    private func chromiumFlagsRelevant(_ bundleID: String) -> Bool {
        ChromiumBrowser.all.contains { $0.bundleID == bundleID }
    }

    /// Spotify and Music broadcast state changes; use them to keep the menu current without polling.
    private func observePlayerNotifications() {
        let center = DistributedNotificationCenter.default()
        let names = ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"]
        for name in names {
            let observer = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
                let state = note.userInfo?["Player State"] as? String ?? "?"
                self?.trace.debug("System", "\(name): \(state)")
                self?.scheduleRefresh(after: 0.2)
            }
            distributedObservers.append(observer)
        }
    }
}
