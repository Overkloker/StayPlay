import AppKit
import CoreGraphics
import StayPlayCore

/// An active `CGEventTap` that captures hardware media keys before macOS routes them to
/// system Now Playing (and so to whichever browser tab grabbed it).
///
/// How capture is guaranteed:
/// - The tap is created at the HID level (`.cghidEventTap`, falling back to the session level),
///   at the head of the tap list (`.headInsertEventTap`), as an active filter (`.defaultTap`).
/// - For keys StayPlay handles, the callback returns `nil` for both key-down and key-up, so the
///   event is consumed and never reaches the media control daemon or any other app.
/// - The tap runs on its own thread with its own run loop, so a busy main thread (SwiftUI
///   rendering, AppleScript) can never make macOS time the tap out.
/// - If macOS disables the tap anyway (`tapDisabledByTimeout` / `tapDisabledByUserInput`), the
///   callback re-enables it at once, and a health check re-enables or recreates it every few seconds.
/// - The callback does no work beyond decoding: commands are dispatched to a background queue.
/// - A watchdog switches the tap off for good (until the user turns it back on) when the callback
///   stalls, macOS keeps disabling the tap, or the main thread stops responding. See `TapSafetyBreaker`.
final class MediaKeyTap {
    struct Settings: Equatable {
        var interceptedKeys: Set<MediaKey>
        var pinShortcutEnabled: Bool
        var enabled: Bool
    }

    enum Status: Equatable {
        case stopped
        case active(location: String)
        case failed(String)

        var isActive: Bool {
            if case .active = self { return true }
            return false
        }
    }

    /// Value stored in `eventSourceUserData` on events StayPlay posts itself, so the tap lets them through.
    static let syntheticEventMarker: Int64 = 0x5354_4159 // "STAY"
    /// kVK_ANSI_P
    static let pinShortcutKeyCode: Int64 = 35

    /// Called on the tap thread for each key-down StayPlay consumes. Must return quickly.
    var onMediaKey: ((MediaKey) -> Void)?
    /// Called on the tap thread when ⌥⌘P is pressed (if enabled). Must return quickly.
    var onPinShortcut: (() -> Void)?
    /// Called on the main thread.
    var onStatusChange: ((Status) -> Void)?
    /// Called on a background queue when macOS disabled the tap and StayPlay re-enabled it.
    var onTapReenabled: ((String) -> Void)?

    /// Called on the main thread when the watchdog switched the tap off. It is not restarted automatically.
    var onTripped: ((String) -> Void)?

    private let lock = NSLock()
    private var breaker = TapSafetyBreaker()
    private var callbackStartedNanos: UInt64 = 0 // 0 = no callback running
    private var pendingTrip: String?
    private var tripped: String?
    private var pingSentAt: Date?
    private var watchdog: DispatchSourceTimer?
    private let watchdogQueue = DispatchQueue(label: "com.overkloker.stayplay.tap-watchdog", qos: .userInitiated)
    private var settings: Settings
    private var port: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private var listensForKeyDown = false
    private var _status: Status = .stopped

    init(settings: Settings) {
        self.settings = settings
    }

    var status: Status {
        lock.lock(); defer { lock.unlock() }
        return _status
    }

    /// True after the watchdog switched the tap off. `start()` refuses until `resetSafety()`.
    var isTripped: Bool {
        lock.lock(); defer { lock.unlock() }
        return tripped != nil
    }

    /// The user explicitly turned media keys back on.
    func resetSafety() {
        lock.lock()
        tripped = nil
        pendingTrip = nil
        breaker.reset()
        lock.unlock()
    }

    var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return port != nil
    }

    func updateSettings(_ newValue: Settings) {
        lock.lock()
        let needsRestart = port != nil && newValue.pinShortcutEnabled != listensForKeyDown
        settings = newValue
        lock.unlock()
        if needsRestart {
            // The event mask must change (keyDown is only observed when the shortcut is on).
            start()
        }
    }

    // MARK: - Lifecycle

    /// Creates (or recreates) the tap. Returns false when macOS refused, usually because
    /// Accessibility permission is missing.
    @discardableResult
    func start() -> Bool {
        stop(notify: false)

        lock.lock()
        let blocked = tripped != nil
        lock.unlock()
        if blocked { return false }

        let current = currentSettings()
        var mask = CGEventMask(1) << CGEventMask(MediaKeyDecoder.systemDefinedEventType)
        if current.pinShortcutEnabled {
            mask |= CGEventMask(1) << CGEventMask(CGEventType.keyDown.rawValue)
        }

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        var location = "HID"
        var createdPort = CGEvent.tapCreate(tap: .cghidEventTap,
                                            place: .headInsertEventTap,
                                            options: .defaultTap,
                                            eventsOfInterest: mask,
                                            callback: mediaKeyTapCallback,
                                            userInfo: userInfo)
        if createdPort == nil {
            location = "Session"
            createdPort = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                            place: .headInsertEventTap,
                                            options: .defaultTap,
                                            eventsOfInterest: mask,
                                            callback: mediaKeyTapCallback,
                                            userInfo: userInfo)
        }

        guard let newPort = createdPort else {
            setStatus(.failed("macOS refused to create the event tap. Grant Accessibility access to StayPlay."))
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newPort, 0) else {
            CFMachPortInvalidate(newPort)
            setStatus(.failed("Could not create a run loop source for the event tap."))
            return false
        }

        let tapThread = Thread { [weak self] in
            let loop = CFRunLoopGetCurrent()
            if let self = self {
                self.lock.lock()
                self.runLoop = loop
                self.lock.unlock()
            }
            CFRunLoopAddSource(loop, source, .commonModes)
            CGEvent.tapEnable(tap: newPort, enable: true)
            // Returns by itself once the port is invalidated (no sources left).
            CFRunLoopRun()
        }
        tapThread.name = "com.overkloker.stayplay.event-tap"
        tapThread.qualityOfService = .userInteractive

        lock.lock()
        port = newPort
        runLoopSource = source
        thread = tapThread
        listensForKeyDown = current.pinShortcutEnabled
        lock.unlock()

        tapThread.start()
        startWatchdog()

        setStatus(.active(location: location))
        Log.tap.info("Event tap active at \(location, privacy: .public) level.")
        return true
    }

    func stop() {
        stop(notify: true)
    }

    private func stop(notify: Bool) {
        lock.lock()
        let oldPort = port
        let oldSource = runLoopSource
        let oldLoop = runLoop
        let oldWatchdog = watchdog
        watchdog = nil
        pingSentAt = nil
        callbackStartedNanos = 0
        port = nil
        runLoopSource = nil
        runLoop = nil
        thread = nil
        lock.unlock()

        oldWatchdog?.cancel()
        if let oldPort = oldPort {
            CGEvent.tapEnable(tap: oldPort, enable: false)
        }
        if let oldLoop = oldLoop {
            if let oldSource = oldSource {
                CFRunLoopRemoveSource(oldLoop, oldSource, .commonModes)
            }
            CFRunLoopStop(oldLoop)
        }
        if let oldPort = oldPort {
            CFMachPortInvalidate(oldPort)
        }
        if notify && oldPort != nil {
            setStatus(.stopped)
        }
    }

    /// Health check: re-enables a tap macOS disabled. Returns false when there is no tap.
    @discardableResult
    func ensureEnabled() -> Bool {
        lock.lock()
        let current = port
        lock.unlock()
        guard let current = current else { return false }
        if !CGEvent.tapIsEnabled(tap: current) {
            CGEvent.tapEnable(tap: current, enable: true)
            Log.tap.error("Health check found the tap disabled; re-enabled it.")
            onTapReenabled?("health check")
        }
        return true
    }

    // MARK: - Callback (runs on the tap thread)

    /// Times the real work, so the watchdog can see a slow or stuck callback.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let started = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        callbackStartedNanos = started
        lock.unlock()

        let result = process(type: type, event: event)

        let elapsed = Double(DispatchTime.now().uptimeNanoseconds &- started) / 1_000_000_000
        lock.lock()
        callbackStartedNanos = 0
        if elapsed >= TapSafetyBreaker.slowCallbackThreshold,
           let reason = breaker.record(.slowCallback, at: Date()) {
            pendingTrip = reason
        }
        lock.unlock()
        return result
    }

    private func process(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let current = port
            if let reason = breaker.record(.tapDisabled, at: Date()) { pendingTrip = reason }
            let tripping = pendingTrip != nil
            lock.unlock()
            // Re-enable at once, unless this is the repeat that trips the breaker.
            if let current = current, !tripping {
                CGEvent.tapEnable(tap: current, enable: true)
            }
            let reason = type == .tapDisabledByTimeout ? "timeout" : "user input"
            let callback = onTapReenabled
            DispatchQueue.global(qos: .utility).async { callback?(reason) }
            return Unmanaged.passUnretained(event)
        }

        // Let StayPlay's own synthetic events through (system fallback).
        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        let current = currentSettings()
        guard current.enabled else { return Unmanaged.passUnretained(event) }

        if type.rawValue == MediaKeyDecoder.systemDefinedEventType {
            guard let nsEvent = NSEvent(cgEvent: event),
                  let mediaKey = MediaKeyDecoder.decode(subtype: Int(nsEvent.subtype.rawValue), data1: nsEvent.data1),
                  current.interceptedKeys.contains(mediaKey.key) else {
                return Unmanaged.passUnretained(event)
            }
            if mediaKey.isDown && !mediaKey.isRepeat {
                onMediaKey?(mediaKey.key)
            }
            // Consume down, up and repeats so nothing leaks to Now Playing.
            return nil
        }

        if type == .keyDown && current.pinShortcutEnabled {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let matches = keyCode == Self.pinShortcutKeyCode
                && flags.contains(.maskCommand)
                && flags.contains(.maskAlternate)
                && !flags.contains(.maskControl)
                && !flags.contains(.maskShift)
            if matches {
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    onPinShortcut?()
                }
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Watchdog (own queue, never the tap thread or main)

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.watchdogTick() }
        lock.lock()
        let old = watchdog
        watchdog = timer
        lock.unlock()
        old?.cancel()
        timer.resume()
    }

    private func watchdogTick() {
        lock.lock()
        let pending = pendingTrip
        let started = callbackStartedNanos
        let ping = pingSentAt
        lock.unlock()

        if let pending = pending {
            trip(pending)
            return
        }
        if started != 0 {
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds &- started) / 1_000_000_000
            if TapSafetyBreaker.isCallbackStuck(elapsed: elapsed) {
                trip("the key handler stopped responding")
                return
            }
        }
        if let ping = ping {
            if TapSafetyBreaker.isMainThreadStuck(elapsed: Date().timeIntervalSince(ping)) {
                trip("StayPlay's main thread stopped responding")
            }
        } else {
            lock.lock()
            pingSentAt = Date()
            lock.unlock()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.lock.lock()
                self.pingSentAt = nil
                self.lock.unlock()
            }
        }
    }

    /// Switches the tap off and keeps it off: nothing restarts it except `resetSafety()` + `start()`.
    private func trip(_ reason: String) {
        lock.lock()
        if tripped != nil {
            lock.unlock()
            return
        }
        tripped = reason
        lock.unlock()
        stop(notify: false)
        Log.tap.fault("Event tap switched off for safety: \(reason, privacy: .public)")
        setStatus(.failed("Paused for safety: \(reason)."))
        let callback = onTripped
        DispatchQueue.main.async { callback?(reason) }
    }

    private func currentSettings() -> Settings {
        lock.lock(); defer { lock.unlock() }
        return settings
    }

    private func setStatus(_ newStatus: Status) {
        lock.lock()
        _status = newStatus
        lock.unlock()
        let callback = onStatusChange
        if Thread.isMainThread {
            callback?(newStatus)
        } else {
            DispatchQueue.main.async { callback?(newStatus) }
        }
    }
}

/// C-compatible callback: no captures. `userInfo` carries an unretained `MediaKeyTap`.
private let mediaKeyTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo = userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let tap = Unmanaged<MediaKeyTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handle(type: type, event: event)
}
