import XCTest
import StayPlayCore

final class MediaKeyDecodingTests: XCTestCase {
    func testDecodesPlayKeyDown() {
        let data1 = (16 << 16) | (0xA << 8)
        let event = MediaKeyDecoder.decode(subtype: 8, data1: data1)
        XCTAssertEqual(event, MediaKeyEvent(key: .playPause, isDown: true, isRepeat: false))
    }

    func testDecodesNextKeyUp() {
        let data1 = (17 << 16) | (0xB << 8)
        XCTAssertEqual(MediaKeyDecoder.decode(subtype: 8, data1: data1),
                       MediaKeyEvent(key: .next, isDown: false, isRepeat: false))
    }

    func testDecodesRepeatFlag() {
        let data1 = (18 << 16) | (0xA << 8) | 0x1
        XCTAssertEqual(MediaKeyDecoder.decode(subtype: 8, data1: data1)?.isRepeat, true)
    }

    func testIgnoresOtherSubtypes() {
        let data1 = (16 << 16) | (0xA << 8)
        XCTAssertNil(MediaKeyDecoder.decode(subtype: 7, data1: data1))
    }

    func testIgnoresVolumeAndBrightnessKeys() {
        // NX_KEYTYPE_SOUND_UP = 0, NX_KEYTYPE_BRIGHTNESS_UP = 2, NX_KEYTYPE_MUTE = 7
        for code in [0, 1, 2, 3, 7] {
            XCTAssertNil(MediaKeyDecoder.decode(subtype: 8, data1: (code << 16) | (0xA << 8)))
        }
    }

    func testIgnoresUnknownKeyState() {
        XCTAssertNil(MediaKeyDecoder.decode(subtype: 8, data1: (16 << 16) | (0x3 << 8)))
    }

    func testFieldExtraction() {
        let data1 = (20 << 16) | 0x0A01
        XCTAssertEqual(MediaKeyDecoder.keyCode(fromData1: data1), 20)
        XCTAssertEqual(MediaKeyDecoder.keyFlags(fromData1: data1), 0x0A01)
        XCTAssertEqual(MediaKeyDecoder.keyState(fromData1: data1), 0xA)
    }

    func testEncodeRoundTrip() {
        for key in MediaKey.allCases {
            for down in [true, false] {
                let decoded = MediaKeyDecoder.decode(subtype: 8, data1: MediaKeyDecoder.encode(key: key, isDown: down))
                XCTAssertEqual(decoded, MediaKeyEvent(key: key, isDown: down, isRepeat: false))
            }
        }
    }
}

final class ConfigTests: XCTestCase {
    func testEmptyJSONDecodesToDefaults() throws {
        let config = try StayPlayConfig.makeDecoder().decode(StayPlayConfig.self, from: Data("{}".utf8))
        XCTAssertEqual(config, StayPlayConfig.default)
    }

    func testRoundTrip() throws {
        var config = StayPlayConfig()
        config.baseMode = .videoFirstIfActive
        config.pin = Pin(bundleID: PlayerCatalog.spotify.bundleID, until: Date(timeIntervalSince1970: 1_800_000_000))
        config.interceptedKeys = [.playPause]
        config.extraVideoDomains = ["example.tv"]
        let data = try StayPlayConfig.makeEncoder().encode(config)
        let decoded = try StayPlayConfig.makeDecoder().decode(StayPlayConfig.self, from: data)
        XCTAssertEqual(decoded, config)
    }

    func testPartialJSONKeepsOtherDefaults() throws {
        let json = #"{"baseMode":"videoFirstIfActive","debugLogging":true,"unknownKey":42}"#
        let config = try StayPlayConfig.makeDecoder().decode(StayPlayConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.baseMode, .videoFirstIfActive)
        XCTAssertTrue(config.debugLogging)
        XCTAssertEqual(config.priorities, StayPlayConfig.defaultPriorities)
    }

    func testOldConfigGetsShortStickinessAndPauseAll() throws {
        let json = #"{"version":1,"baseMode":"musicOnly","stickinessMinutes":10}"#
        let config = try StayPlayConfig.makeDecoder().decode(StayPlayConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.version, StayPlayConfig.currentVersion)
        XCTAssertEqual(config.stickinessMinutes, 0.5)
        XCTAssertTrue(config.pauseAllWhenSeveralPlay)
        XCTAssertEqual(config.baseMode, .musicOnly, "The user's chosen mode is kept")
    }

    func testCurrentConfigKeepsCustomStickiness() throws {
        let json = #"{"version":2,"stickinessMinutes":2,"pauseAllWhenSeveralPlay":false}"#
        let config = try StayPlayConfig.makeDecoder().decode(StayPlayConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.stickinessMinutes, 2)
        XCTAssertFalse(config.pauseAllWhenSeveralPlay)
    }

    func testModeReflectsPin() {
        var config = StayPlayConfig()
        XCTAssertEqual(config.mode, .videoFirstIfActive)
        config.pin = Pin(bundleID: "com.spotify.client")
        XCTAssertEqual(config.mode, .manualPin(bundleID: "com.spotify.client", until: nil))
    }
}

final class VideoSiteMatcherTests: XCTestCase {
    func testMatchesKnownSitesAndSubdomains() {
        let m = VideoSiteMatcher()
        XCTAssertTrue(m.isMediaSite("https://www.youtube.com/watch?v=abc"))
        XCTAssertTrue(m.isMediaSite("https://music.youtube.com/"))
        XCTAssertTrue(m.isMediaSite("https://m.twitch.tv/somebody"))
        XCTAssertFalse(m.isMediaSite("https://github.com/"))
        XCTAssertFalse(m.isMediaSite("https://notyoutube.com/"))
        XCTAssertFalse(m.isMediaSite("not a url"))
    }

    func testExtraDomainsAreNormalized() {
        let m = VideoSiteMatcher(extraDomains: [" https://WWW.Example.tv/path ", ""])
        XCTAssertTrue(m.isMediaSite("https://example.tv/live"))
        XCTAssertTrue(m.isMediaSite("https://player.example.tv/live"))
    }

    func testSiteNames() {
        XCTAssertEqual(VideoSiteMatcher.siteName(for: "https://www.youtube.com/watch?v=1"), "YouTube")
        XCTAssertEqual(VideoSiteMatcher.siteName(for: "https://music.youtube.com/"), "YouTube Music")
    }
}

final class ChromiumLocalStateTests: XCTestCase {
    func testAddsFlagAndPreservesOtherEntries() throws {
        let root: [String: Any] = [
            "browser": ["enabled_labs_experiments": ["foo@1", "hardware-media-key-handling@1"], "other": true] as [String: Any],
            "profile": ["x": 1] as [String: Any]
        ]
        let updated = try ChromiumLocalState.updating(root, disableMediaKeys: true)
        XCTAssertEqual(ChromiumLocalState.labs(in: updated), ["foo@1", "hardware-media-key-handling@2"])
        XCTAssertEqual(ChromiumLocalState.flagState(in: updated), .mediaKeysDisabled)
        XCTAssertEqual((updated["browser"] as? [String: Any])?["other"] as? Bool, true)
        XCTAssertNotNil(updated["profile"])
    }

    func testRevertRemovesFlag() throws {
        let root: [String: Any] = ["browser": ["enabled_labs_experiments": ["hardware-media-key-handling@2", "bar@2"]]]
        let updated = try ChromiumLocalState.updating(root, disableMediaKeys: false)
        XCTAssertEqual(ChromiumLocalState.labs(in: updated), ["bar@2"])
        XCTAssertEqual(ChromiumLocalState.flagState(in: updated), .browserHandlesMediaKeys)
    }

    func testCreatesBrowserSectionWhenMissing() throws {
        let updated = try ChromiumLocalState.updating([:], disableMediaKeys: true)
        XCTAssertEqual(ChromiumLocalState.labs(in: updated), ["hardware-media-key-handling@2"])
    }

    func testRoundTripThroughJSON() throws {
        let data = Data(#"{"browser":{"enabled_labs_experiments":[]},"n":12345678901}"#.utf8)
        let root = try ChromiumLocalState.parse(data)
        let updated = try ChromiumLocalState.updating(root, disableMediaKeys: true)
        let reparsed = try ChromiumLocalState.parse(try ChromiumLocalState.serialize(updated))
        XCTAssertEqual(ChromiumLocalState.flagState(in: reparsed), .mediaKeysDisabled)
        XCTAssertEqual((reparsed["n"] as? NSNumber)?.int64Value, 12345678901)
    }
}
