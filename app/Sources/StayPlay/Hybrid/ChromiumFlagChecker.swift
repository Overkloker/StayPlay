import AppKit
import StayPlayCore

/// A Chromium-based browser whose "Hardware Media Key Handling" flag StayPlay can check and set.
struct ChromiumBrowser: Identifiable, Hashable {
    let bundleID: String
    let name: String
    /// Path of "Local State", relative to ~/Library/Application Support.
    let localStatePath: String

    var id: String { bundleID }

    var localStateURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(localStatePath)
    }

    var backupURL: URL {
        localStateURL.deletingLastPathComponent().appendingPathComponent("Local State.stayplay.bak")
    }

    static let all: [ChromiumBrowser] = [
        ChromiumBrowser(bundleID: "com.google.Chrome", name: "Google Chrome", localStatePath: "Google/Chrome/Local State"),
        ChromiumBrowser(bundleID: "com.google.Chrome.beta", name: "Chrome Beta", localStatePath: "Google/Chrome Beta/Local State"),
        ChromiumBrowser(bundleID: "com.google.Chrome.canary", name: "Chrome Canary", localStatePath: "Google/Chrome Canary/Local State"),
        ChromiumBrowser(bundleID: "company.thebrowser.Browser", name: "Arc", localStatePath: "Arc/User Data/Local State"),
        ChromiumBrowser(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", localStatePath: "Microsoft Edge/Local State"),
        ChromiumBrowser(bundleID: "com.brave.Browser", name: "Brave", localStatePath: "BraveSoftware/Brave-Browser/Local State"),
        ChromiumBrowser(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi", localStatePath: "Vivaldi/Local State")
    ]
}

enum ChromiumFlagStatus: Equatable {
    case notInstalled
    /// Flag is set: the browser no longer grabs media keys or Now Playing.
    case fixed
    /// Flag isn't set: the browser competes for media keys and Now Playing.
    case needsFix
    case unreadable(String)

    var title: String {
        switch self {
        case .notInstalled: return "Not installed"
        case .fixed: return "Media keys disabled in browser"
        case .needsFix: return "Browser grabs media keys"
        case .unreadable(let why): return "Can't read settings: \(why)"
        }
    }
}

enum ChromiumFlagError: LocalizedError {
    case browserRunning(String)
    case quitTimedOut(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .browserRunning(let name): return "\(name) is running. Quit it first, or it will overwrite the change."
        case .quitTimedOut(let name): return "\(name) didn't quit in time. Quit it manually and try again."
        case .io(let message): return message
        }
    }
}

/// Reads and edits each Chromium browser's "Local State" so the browser stops grabbing
/// media keys (chrome://flags → Hardware Media Key Handling → Disabled).
/// Native Swift version of scripts/disable-media-keys.sh.
final class ChromiumFlagChecker: ObservableObject {
    @Published private(set) var statuses: [String: ChromiumFlagStatus] = [:]
    @Published private(set) var busyBrowserIDs: Set<String> = []

    private let ioQueue = DispatchQueue(label: "com.overkloker.stayplay.chromium-flags", qos: .userInitiated)

    /// Browsers that are installed (or have a Local State file).
    var relevantBrowsers: [ChromiumBrowser] {
        ChromiumBrowser.all.filter { browser in
            guard let status = statuses[browser.bundleID] else { return false }
            return status != .notInstalled
        }
    }

    func status(for browser: ChromiumBrowser) -> ChromiumFlagStatus {
        statuses[browser.bundleID] ?? .notInstalled
    }

    func isRunning(_ browser: ChromiumBrowser) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).isEmpty
    }

    func refresh() {
        ioQueue.async {
            var result: [String: ChromiumFlagStatus] = [:]
            for browser in ChromiumBrowser.all {
                result[browser.bundleID] = Self.readStatus(browser)
            }
            DispatchQueue.main.async { self.statuses = result }
        }
    }

    /// Sets (`disableMediaKeys == true`) or removes the flag. Fails when the browser is running.
    func apply(_ browser: ChromiumBrowser, disableMediaKeys: Bool, completion: @escaping (Result<Void, Error>) -> Void) {
        guard !isRunning(browser) else {
            completion(.failure(ChromiumFlagError.browserRunning(browser.name)))
            return
        }
        setBusy(browser, true)
        ioQueue.async {
            let result = Result { try Self.write(browser, disableMediaKeys: disableMediaKeys) }
            let status = Self.readStatus(browser)
            DispatchQueue.main.async {
                self.statuses[browser.bundleID] = status
                self.setBusy(browser, false)
                completion(result)
            }
        }
    }

    /// Quits the browser (politely), waits for it to exit, applies the change, then reopens it.
    func quitAndApply(_ browser: ChromiumBrowser, disableMediaKeys: Bool, completion: @escaping (Result<Void, Error>) -> Void) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID)
        guard !running.isEmpty else {
            apply(browser, disableMediaKeys: disableMediaKeys, completion: completion)
            return
        }
        let appURL = running.first?.bundleURL
        setBusy(browser, true)
        for app in running { _ = app.terminate() }
        ioQueue.async {
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline && running.contains(where: { !$0.isTerminated }) {
                Thread.sleep(forTimeInterval: 0.25)
            }
            guard !running.contains(where: { !$0.isTerminated }) else {
                DispatchQueue.main.async {
                    self.setBusy(browser, false)
                    completion(.failure(ChromiumFlagError.quitTimedOut(browser.name)))
                }
                return
            }
            // Give the browser a moment to finish flushing Local State.
            Thread.sleep(forTimeInterval: 0.5)
            let result = Result { try Self.write(browser, disableMediaKeys: disableMediaKeys) }
            let status = Self.readStatus(browser)
            DispatchQueue.main.async {
                self.statuses[browser.bundleID] = status
                self.setBusy(browser, false)
                if let appURL = appURL {
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.activates = false
                    NSWorkspace.shared.openApplication(at: appURL, configuration: configuration, completionHandler: nil)
                }
                completion(result)
            }
        }
    }

    // MARK: - Private

    private func setBusy(_ browser: ChromiumBrowser, _ busy: Bool) {
        if busy { busyBrowserIDs.insert(browser.bundleID) } else { busyBrowserIDs.remove(browser.bundleID) }
    }

    private static func readStatus(_ browser: ChromiumBrowser) -> ChromiumFlagStatus {
        let url = browser.localStateURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) != nil
            // Installed but never launched: there's nothing to edit yet.
            return installed ? .unreadable("launch the browser once first") : .notInstalled
        }
        do {
            let root = try ChromiumLocalState.parse(try Data(contentsOf: url))
            return ChromiumLocalState.flagState(in: root) == .mediaKeysDisabled ? .fixed : .needsFix
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    private static func write(_ browser: ChromiumBrowser, disableMediaKeys: Bool) throws {
        let url = browser.localStateURL
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw ChromiumFlagError.io("\(browser.name) has no Local State file yet. Launch it once first.")
        }
        do {
            let data = try Data(contentsOf: url)
            let root = try ChromiumLocalState.parse(data)
            let updated = try ChromiumLocalState.updating(root, disableMediaKeys: disableMediaKeys)
            // One backup of the original, kept across runs.
            if !fm.fileExists(atPath: browser.backupURL.path) {
                try data.write(to: browser.backupURL, options: [.atomic])
            }
            try ChromiumLocalState.serialize(updated).write(to: url, options: [.atomic])
        } catch let error as ChromiumFlagError {
            throw error
        } catch {
            throw ChromiumFlagError.io("Couldn't update \(browser.name): \(error.localizedDescription)")
        }
    }
}
