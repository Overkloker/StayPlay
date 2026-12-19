import XCTest
import StayPlayCore

final class TapSafetyBreakerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testTripsAfterThreeDisablesInWindow() {
        var breaker = TapSafetyBreaker()
        XCTAssertNil(breaker.record(.tapDisabled, at: t0))
        XCTAssertNil(breaker.record(.tapDisabled, at: t0.addingTimeInterval(5)))
        XCTAssertNotNil(breaker.record(.tapDisabled, at: t0.addingTimeInterval(10)))
    }

    func testSpreadOutDisablesDoNotTrip() {
        var breaker = TapSafetyBreaker()
        for i in 0..<6 {
            XCTAssertNil(breaker.record(.tapDisabled, at: t0.addingTimeInterval(Double(i) * 40)))
        }
    }

    func testTripsAfterFiveSlowCallbacks() {
        var breaker = TapSafetyBreaker()
        for i in 0..<4 {
            XCTAssertNil(breaker.record(.slowCallback, at: t0.addingTimeInterval(Double(i))))
        }
        XCTAssertNotNil(breaker.record(.slowCallback, at: t0.addingTimeInterval(4)))
    }

    func testResetClearsHistory() {
        var breaker = TapSafetyBreaker()
        _ = breaker.record(.tapDisabled, at: t0)
        _ = breaker.record(.tapDisabled, at: t0.addingTimeInterval(1))
        breaker.reset()
        XCTAssertNil(breaker.record(.tapDisabled, at: t0.addingTimeInterval(2)))
    }

    func testStuckLimits() {
        XCTAssertFalse(TapSafetyBreaker.isCallbackStuck(elapsed: 0.2))
        XCTAssertTrue(TapSafetyBreaker.isCallbackStuck(elapsed: 1.0))
        XCTAssertFalse(TapSafetyBreaker.isMainThreadStuck(elapsed: 3))
        XCTAssertTrue(TapSafetyBreaker.isMainThreadStuck(elapsed: 8))
    }

    func testCaptureDefaults() {
        let config = StayPlayConfig()
        XCTAssertTrue(config.captureEnabled)
        XCTAssertFalse(config.pinShortcutEnabled, "The ⌥⌘P shortcut must be opt-in: it makes the tap see every keystroke.")
    }
}

/// Source audit: the event tap callback and the whole app must not use blocking APIs where
/// that could stall input for the entire Mac. These read the Swift sources, so they run on any host.
final class BlockingCallAuditTests: XCTestCase {
    private var sourcesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // StayPlayTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // app
            .appendingPathComponent("Sources/StayPlay")
    }

    private func read(_ relative: String) throws -> String {
        try String(contentsOf: sourcesDir.appendingPathComponent(relative), encoding: .utf8)
    }

    /// Text of the tap callback: `handle`, `process` and the global C callback.
    private func callbackSource() throws -> String {
        let text = try read("EventTap/MediaKeyTap.swift")
        let start = try XCTUnwrap(text.range(of: "// MARK: - Callback (runs on the tap thread)"))
        let end = try XCTUnwrap(text.range(of: "// MARK: - Watchdog"))
        let tail = try XCTUnwrap(text.range(of: "/// C-compatible callback"))
        return String(text[start.lowerBound..<end.lowerBound]) + String(text[tail.lowerBound...])
    }

    func testTapCallbackUsesNoBlockingAPIs() throws {
        let body = try callbackSource()
        XCTAssertGreaterThan(body.count, 500, "Audit didn't find the callback source.")
        let forbidden = [".sync", "sleep(", ".wait(", "NSAppleScript", "AppleScriptRunner", "AudioObject",
                         "FileManager", "contentsOf", "NSWorkspace", "AXIsProcessTrusted", "Process(",
                         "CGPreflight", "Data(", "URLSession", "usleep", "runModal"]
        for token in forbidden {
            XCTAssertFalse(body.contains(token), "Tap callback must not use \(token)")
        }
    }

    func testTapOnlyListensToMediaKeysByDefault() throws {
        let text = try read("EventTap/MediaKeyTap.swift")
        XCTAssertTrue(text.contains("var mask = CGEventMask(1) << CGEventMask(MediaKeyDecoder.systemDefinedEventType)"))
        for type in [".leftMouseDown", ".leftMouseUp", ".rightMouseDown", ".mouseMoved", ".scrollWheel", ".flagsChanged"] {
            XCTAssertFalse(text.contains("<< CGEventMask(CGEventType\(type)"), "Tap must not listen to \(type)")
        }
    }

    func testNoSyncHopToMainThreadAnywhere() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sourcesDir, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(text.contains("DispatchQueue.main.sync"), "\(url.lastPathComponent) blocks on the main queue")
        }
    }

    func testMainThreadUIFilesDoNoSystemLookups() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sourcesDir.appendingPathComponent("UI"), includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            // AppIconProvider caches its single LaunchServices lookup per app (including misses).
            if url.lastPathComponent == "Components.swift" { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for token in ["urlForApplication", "AEDeterminePermission", "AudioObjectGetPropertyData", "NSAppleScript", "Thread.sleep"] {
                XCTAssertFalse(text.contains(token), "\(url.lastPathComponent) calls \(token) from the UI layer")
            }
        }
    }
}
