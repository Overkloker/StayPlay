import AppKit
import ApplicationServices

/// Tracks the Accessibility permission that the active event tap needs, and links to the
/// relevant System Settings panes.
///
/// Automation (Apple Events) permission is granted per target app by macOS the first time
/// StayPlay controls that app. A denial shows up as AppleScript error -1743, which the
/// controllers turn into a readable issue in the menu.
final class PermissionsManager: ObservableObject {
    static let shared = PermissionsManager()

    @Published private(set) var accessibilityGranted: Bool
    /// Input Monitoring (listening to keyboard events). Checked without prompting.
    @Published private(set) var inputMonitoringGranted: Bool

    /// Called on the main thread whenever `accessibilityGranted` changes.
    var onAccessibilityChange: ((Bool) -> Void)?

    private var pollTimer: Timer?

    static let accessibilitySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    static let automationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
    static let inputMonitoringSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!

    private init() {
        accessibilityGranted = AXIsProcessTrusted()
        inputMonitoringGranted = CGPreflightListenEventAccess()
    }

    private let probeQueue = DispatchQueue(label: "com.overkloker.stayplay.permission-probe", qos: .utility)

    /// Re-reads Input Monitoring right now, off the main thread. Call on demand only
    /// (window opened, app became active, button pressed), never from a fast timer.
    func refreshNow() {
        setGranted(AXIsProcessTrusted())
        probeQueue.async {
            let listen = CGPreflightListenEventAccess()
            DispatchQueue.main.async {
                if self.inputMonitoringGranted != listen { self.inputMonitoringGranted = listen }
            }
        }
    }

    /// Shows the Input Monitoring prompt once; afterwards the pane has to be used.
    func requestInputMonitoring() {
        let granted = CGRequestListenEventAccess()
        if !granted { openInputMonitoringSettings() }
        startPolling()
    }

    /// Shows the system prompt (once per app identity) and starts polling for the change.
    func requestAccessibility() {
        // The value of kAXTrustedCheckOptionPrompt. The literal avoids SDK differences in how
        // that constant is imported (Unmanaged<CFString> vs CFString).
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        setGranted(trusted)
        if !trusted {
            openAccessibilitySettings()
        }
        startPolling()
    }

    /// Polls `AXIsProcessTrusted()`, which is cheap. This catches both grants and revocations.
    func startPolling() {
        let start = {
            guard self.pollTimer == nil else { return }
            let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
                // Only the cheap Accessibility check runs on the timer.
                self?.setGranted(AXIsProcessTrusted())
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            self.pollTimer = timer
        }
        if Thread.isMainThread { start() } else { DispatchQueue.main.async(execute: start) }
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(Self.accessibilitySettingsURL)
    }

    func openAutomationSettings() {
        NSWorkspace.shared.open(Self.automationSettingsURL)
    }

    func openInputMonitoringSettings() {
        NSWorkspace.shared.open(Self.inputMonitoringSettingsURL)
    }

    private func setGranted(_ granted: Bool) {
        let apply = {
            guard self.accessibilityGranted != granted else { return }
            self.accessibilityGranted = granted
            self.onAccessibilityChange?(granted)
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }
}
