import Foundation

/// An AppleScript failure, with helpers for the errors StayPlay explains to the user.
struct AppleScriptError: Error, CustomStringConvertible, Equatable {
    let code: Int
    let message: String

    /// errAEEventNotPermitted: the user denied Automation for this app.
    var isAutomationDenied: Bool { code == -1743 }
    /// -1744 errAEEventWouldRequireUserConsent.
    var needsUserConsent: Bool { code == -1744 }
    /// procNotFound / connectionInvalid: the target app isn't running.
    var isAppNotRunning: Bool { code == -600 || code == -609 }
    /// errAETimeout.
    var isTimeout: Bool { code == -1712 }
    /// Chrome-family: "Executing JavaScript through AppleScript is turned off…".
    /// Safari: "You must enable 'Allow JavaScript from Apple Events'…".
    var isJavaScriptDisabled: Bool {
        let lower = message.lowercased()
        return lower.contains("allow javascript")
            || lower.contains("javascript through applescript")
            || lower.contains("javascript from apple events")
    }

    var description: String { "AppleScript error \(code): \(message)" }
}

/// Compiles AppleScript sources once, caches them, and runs everything on one serial queue
/// (NSAppleScript isn't thread-safe). Calls are synchronous; never call from the main thread.
final class AppleScriptRunner {
    static let shared = AppleScriptRunner()

    private let queue = DispatchQueue(label: "com.overkloker.stayplay.applescript", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<Bool>()
    private var cache: [String: NSAppleScript] = [:]
    private let cacheLimit = 64

    private init() {
        queue.setSpecific(key: queueKey, value: true)
    }

    /// Runs `source`. With `cacheCompiled`, the compiled script is kept for next time
    /// (use it for static scripts; dynamic scripts with embedded values should pass false).
    func run(_ source: String, cacheCompiled: Bool = true) -> Result<NSAppleEventDescriptor, AppleScriptError> {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            return execute(source, cacheCompiled: cacheCompiled)
        }
        // Apple Events can block for seconds: never wait for them on the main thread.
        if Thread.isMainThread {
            return .failure(AppleScriptError(code: -1, message: "Refused to run AppleScript on the main thread."))
        }
        return queue.sync { execute(source, cacheCompiled: cacheCompiled) }
    }

    /// Convenience: runs `source` and returns the result as a string.
    func runString(_ source: String, cacheCompiled: Bool = true) -> Result<String, AppleScriptError> {
        run(source, cacheCompiled: cacheCompiled).map { $0.stringValue ?? "" }
    }

    func clearCache() {
        queue.async { self.cache.removeAll() }
    }

    // MARK: - Private (queue only)

    private func execute(_ source: String, cacheCompiled: Bool) -> Result<NSAppleEventDescriptor, AppleScriptError> {
        let script: NSAppleScript
        if let cached = cache[source] {
            script = cached
        } else {
            guard let created = NSAppleScript(source: source) else {
                return .failure(AppleScriptError(code: -1, message: "Could not create the script."))
            }
            var compileError: NSDictionary?
            if !created.compileAndReturnError(&compileError) {
                return .failure(Self.error(from: compileError))
            }
            if cacheCompiled {
                if cache.count >= cacheLimit { cache.removeAll() }
                cache[source] = created
            }
            script = created
        }

        var executeError: NSDictionary?
        let result = script.executeAndReturnError(&executeError)
        if let executeError = executeError {
            return .failure(Self.error(from: executeError))
        }
        return .success(result)
    }

    private static func error(from dict: NSDictionary?) -> AppleScriptError {
        let code = (dict?["NSAppleScriptErrorNumber"] as? NSNumber)?.intValue ?? -1
        let message = (dict?["NSAppleScriptErrorMessage"] as? String)
            ?? (dict?["NSAppleScriptErrorBriefMessage"] as? String)
            ?? "Unknown AppleScript error"
        return AppleScriptError(code: code, message: message)
    }

    // MARK: - Helpers for building scripts

    /// Escapes text for use inside an AppleScript string literal.
    static func quoted(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    /// An AppleScript object id: bare when numeric, quoted otherwise (Arc uses string ids).
    static func idLiteral(_ id: String) -> String {
        Int(id) != nil ? id : quoted(id)
    }

    /// Wraps `body` in `tell application id …` with a short Apple Event timeout,
    /// so a hung app can never block StayPlay for the default two minutes.
    static func tell(_ bundleID: String, timeout: Int = 3, _ body: String) -> String {
        """
        with timeout of \(timeout) seconds
        tell application id \(quoted(bundleID))
        \(body)
        end tell
        end timeout
        """
    }
}
