import XCTest
import StayPlayCore

final class PriorityEngineTests: XCTestCase {
    private let engine = PriorityEngine(stickiness: 600)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private let priorities: [PriorityEntry] = [
        PriorityEntry(PlayerCatalog.spotify),
        PriorityEntry(PlayerCatalog.appleMusic),
        PriorityEntry(PlayerCatalog.vlc),
        PriorityEntry(PlayerCatalog.chrome),
        PriorityEntry(PlayerCatalog.safari)
    ]

    private func spotify(_ state: PlaybackState, running: Bool = true) -> MediaSource {
        MediaSource(bundleID: PlayerCatalog.spotify.bundleID, name: "Spotify", kind: .music,
                    isRunning: running, state: state)
    }

    private func music(_ state: PlaybackState, running: Bool = true) -> MediaSource {
        MediaSource(bundleID: PlayerCatalog.appleMusic.bundleID, name: "Music", kind: .music,
                    isRunning: running, state: state)
    }

    private func chrome(_ state: PlaybackState, hasVideo: Bool = true, running: Bool = true) -> MediaSource {
        MediaSource(bundleID: PlayerCatalog.chrome.bundleID, name: "Google Chrome", kind: .browser,
                    isRunning: running, state: state, hasVideo: hasVideo, detail: "YouTube")
    }

    private func vlc(_ state: PlaybackState) -> MediaSource {
        MediaSource(bundleID: PlayerCatalog.vlc.bundleID, name: "VLC", kind: .videoApp,
                    isRunning: true, state: state, hasVideo: true)
    }

    // MARK: Music Only

    func testMusicOnlyIgnoresPlayingBrowserVideo() {
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: priorities,
                              sources: [chrome(.playing), spotify(.paused)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
        XCTAssertEqual(d.rule, .resumable)
    }

    func testMusicOnlyPrefersPlayingSourceOverHigherPriority() {
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: priorities,
                              sources: [spotify(.paused), music(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
        XCTAssertEqual(d.rule, .playing)
    }

    func testMusicOnlyNeverPicksBrowserEvenWhenOnlyBrowserRuns() {
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: priorities,
                              sources: [chrome(.playing)], now: now)
        // Nothing musical is running, so the first music app is offered for launch.
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
        XCTAssertEqual(d.target?.isRunning, false)
        XCTAssertEqual(d.rule, .topNotRunning)
    }

    // MARK: All Sources: whoever plays gets the key, the list order decides the rest

    func testPlayingSourceWinsOverHigherPausedSource() {
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: priorities,
                              sources: [spotify(.paused), chrome(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.chrome.bundleID)
        XCTAssertEqual(d.rule, .playing)
    }

    func testListOrderNotKindDecidesBetweenPlayingSources() {
        // Music above Chrome: Music wins. The old Video First rule picked Chrome either way.
        let musicFirst = [PriorityEntry(PlayerCatalog.appleMusic), PriorityEntry(PlayerCatalog.chrome)]
        let d1 = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: musicFirst,
                               sources: [music(.playing), chrome(.playing)], now: now)
        XCTAssertEqual(d1.target?.bundleID, PlayerCatalog.appleMusic.bundleID)

        let chromeFirst = [PriorityEntry(PlayerCatalog.chrome), PriorityEntry(PlayerCatalog.appleMusic)]
        let d2 = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: chromeFirst,
                               sources: [music(.playing), chrome(.playing)], now: now)
        XCTAssertEqual(d2.target?.bundleID, PlayerCatalog.chrome.bundleID)
    }

    func testVideoAppInListOrder() {
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: priorities,
                              sources: [chrome(.playing), vlc(.playing)], now: now)
        // VLC is above Chrome in `priorities`.
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.vlc.bundleID)
    }

    func testRecentlyControlledSourceResumes() {
        let last = LastTarget(bundleID: PlayerCatalog.chrome.bundleID, at: now.addingTimeInterval(-10))
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: priorities,
                              sources: [spotify(.paused), chrome(.paused)], lastTarget: last, now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.chrome.bundleID)
        XCTAssertEqual(d.rule, .recent)
    }

    func testDefaultStickinessIsShortSoListOrderReturns() {
        let shortEngine = PriorityEngine()
        let last = LastTarget(bundleID: PlayerCatalog.chrome.bundleID, at: now.addingTimeInterval(-60))
        let d = shortEngine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: priorities,
                                   sources: [spotify(.paused), chrome(.paused)], lastTarget: last, now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
        XCTAssertEqual(d.rule, .resumable)
    }

    func testPausedSourceBeatsHigherStoppedSource() {
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: priorities,
                              sources: [spotify(.stopped), chrome(.paused)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.chrome.bundleID)
        XCTAssertEqual(d.rule, .resumable)
    }

    func testStickinessExpires() {
        let last = LastTarget(bundleID: PlayerCatalog.chrome.bundleID, at: now.addingTimeInterval(-601))
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: priorities,
                              sources: [spotify(.paused), chrome(.paused)], lastTarget: last, now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
        XCTAssertEqual(d.rule, .resumable)
    }

    func testBrowserWithoutMediaTabIsNotControllable() {
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly,
                              priorities: [PriorityEntry(PlayerCatalog.chrome), PriorityEntry(PlayerCatalog.spotify)],
                              sources: [chrome(.unknown, hasVideo: false), spotify(.paused)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
    }

    func testRecentTargetMustStillBeEligibleInMusicOnly() {
        let last = LastTarget(bundleID: PlayerCatalog.chrome.bundleID, at: now)
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: priorities,
                              sources: [chrome(.paused), music(.paused)], lastTarget: last, now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
    }

    // MARK: Pin

    func testPinnedRunningAppWins() {
        let mode = Mode.manualPin(bundleID: PlayerCatalog.appleMusic.bundleID, until: now.addingTimeInterval(900))
        let d = engine.decide(mode: mode, fallback: .videoFirstIfActive, priorities: priorities,
                              sources: [spotify(.playing), chrome(.playing), music(.paused)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
        XCTAssertEqual(d.rule, .pinned)
        XCTAssertFalse(d.pinExpired)
    }

    func testPinWithoutEndDateNeverExpires() {
        let mode = Mode.manualPin(bundleID: PlayerCatalog.spotify.bundleID, until: nil)
        let d = engine.decide(mode: mode, fallback: .musicOnly, priorities: priorities,
                              sources: [spotify(.paused), music(.playing)], now: now.addingTimeInterval(86_400 * 365))
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
        XCTAssertFalse(d.pinExpired)
    }

    func testExpiredPinFallsBackAndReportsExpiry() {
        let mode = Mode.manualPin(bundleID: PlayerCatalog.appleMusic.bundleID, until: now.addingTimeInterval(-1))
        let d = engine.decide(mode: mode, fallback: .videoFirstIfActive, priorities: priorities,
                              sources: [spotify(.paused), chrome(.playing), music(.paused)], now: now)
        XCTAssertTrue(d.pinExpired)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.chrome.bundleID)
        XCTAssertEqual(d.rule, .playing)
    }

    func testPinExpiresExactlyAtDeadline() {
        let mode = Mode.manualPin(bundleID: PlayerCatalog.appleMusic.bundleID, until: now)
        let d = engine.decide(mode: mode, fallback: .musicOnly, priorities: priorities,
                              sources: [music(.paused)], now: now)
        XCTAssertTrue(d.pinExpired)
    }

    func testPinnedAppNotRunningFallsBackToRunningSource() {
        let mode = Mode.manualPin(bundleID: PlayerCatalog.appleMusic.bundleID, until: nil)
        let d = engine.decide(mode: mode, fallback: .musicOnly, priorities: priorities,
                              sources: [spotify(.paused), music(.notRunning, running: false)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
        XCTAssertEqual(d.rule, .pinnedNotRunning)
    }

    func testPinnedAppNotRunningAndNothingElseRunningTargetsPinnedForLaunch() {
        let mode = Mode.manualPin(bundleID: PlayerCatalog.appleMusic.bundleID, until: nil)
        let d = engine.decide(mode: mode, fallback: .musicOnly, priorities: priorities,
                              sources: [], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
        XCTAssertEqual(d.target?.isRunning, false)
        XCTAssertEqual(d.rule, .pinned)
    }

    func testPinToAppOutsideThePriorityListUsesCatalog() {
        let mode = Mode.manualPin(bundleID: PlayerCatalog.brave.bundleID, until: nil)
        let brave = MediaSource(bundleID: PlayerCatalog.brave.bundleID, name: "Brave", kind: .browser,
                                isRunning: true, state: .paused, hasVideo: true)
        let d = engine.decide(mode: mode, fallback: .musicOnly, priorities: priorities,
                              sources: [brave, spotify(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.brave.bundleID)
        XCTAssertEqual(d.rule, .pinned)
    }

    // MARK: Fallback chain

    func testDisabledEntriesAreIgnored() {
        var list = priorities
        list[0].enabled = false
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: list,
                              sources: [spotify(.playing), music(.paused)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
    }

    func testNothingRunningOffersFirstLaunchableApp() {
        let list = [PriorityEntry(PlayerCatalog.chrome), PriorityEntry(PlayerCatalog.appleMusic)]
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: list,
                              sources: [], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
        XCTAssertEqual(d.rule, .topNotRunning)
    }

    func testEmptyPriorityListHasNoTarget() {
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: [],
                              sources: [spotify(.playing)], now: now)
        XCTAssertNil(d.target)
        XCTAssertEqual(d.rule, .noCandidates)
    }

    func testOnlyBrowsersEnabledAndNoneRunningHasNoTarget() {
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly,
                              priorities: [PriorityEntry(PlayerCatalog.chrome)], sources: [], now: now)
        XCTAssertNil(d.target)
        XCTAssertEqual(d.rule, .noCandidates)
    }

    func testUserKindOverridesResolverKind() {
        // The user marked Chrome as "music" (e.g. for YouTube Music); Music Only may now use it.
        let list = [PriorityEntry(bundleID: PlayerCatalog.chrome.bundleID, name: "Chrome", kind: .music)]
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: list,
                              sources: [chrome(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.chrome.bundleID)
    }

    // MARK: Several sources playing / priority order

    func testActiveSourcesFollowListOrder() {
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .videoFirstIfActive, priorities: priorities,
                              sources: [chrome(.playing), spotify(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
        XCTAssertEqual(d.rule, .playing)
        XCTAssertEqual(d.activeSources.map(\.bundleID),
                       [PlayerCatalog.spotify.bundleID, PlayerCatalog.chrome.bundleID])
    }

    func testMusicOnlyActiveSourcesExcludeBrowser() {
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: priorities,
                              sources: [spotify(.playing), chrome(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
        XCTAssertEqual(d.activeSources.map(\.bundleID), [PlayerCatalog.spotify.bundleID])
    }

    func testNothingPlayingHasNoActiveSources() {
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .videoFirstIfActive, priorities: priorities,
                              sources: [spotify(.paused), chrome(.paused)], now: now)
        XCTAssertTrue(d.activeSources.isEmpty)
    }

    func testPriorityOrderDecidesBetweenTwoPlayingMusicApps() {
        let swapped = [PriorityEntry(PlayerCatalog.appleMusic), PriorityEntry(PlayerCatalog.spotify)]
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: swapped,
                              sources: [spotify(.playing), music(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
    }

    func testBrowserAtTopOfListWinsWhenNothingPlaying() {
        let chromeFirst = [PriorityEntry(PlayerCatalog.chrome), PriorityEntry(PlayerCatalog.spotify)]
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .videoFirstIfActive, priorities: chromeFirst,
                              sources: [spotify(.paused), chrome(.paused)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.chrome.bundleID)
    }

    func testBrowserWithUnknownStateDoesNotBeatPlayingMusic() {
        // Documents why the resolver must report real state: an unreadable browser looks silent.
        let chromeFirst = [PriorityEntry(PlayerCatalog.chrome), PriorityEntry(PlayerCatalog.spotify)]
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .videoFirstIfActive, priorities: chromeFirst,
                              sources: [spotify(.playing), chrome(.unknown)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.spotify.bundleID)
    }

    // MARK: Blocked browsers (no Automation / no JavaScript from Apple Events)

    private func blockedChrome(_ state: PlaybackState) -> MediaSource {
        MediaSource(bundleID: PlayerCatalog.chrome.bundleID, name: "Google Chrome", kind: .browser,
                    isRunning: true, state: state, hasVideo: false, detail: "Not allowed", isBlocked: true)
    }

    func testAudibleBlockedBrowserAboveMusicKeepsTheKey() {
        // The key must not fall through to Music while a higher Chrome is making sound.
        let chromeFirst = [PriorityEntry(PlayerCatalog.chrome), PriorityEntry(PlayerCatalog.appleMusic)]
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: chromeFirst,
                              sources: [music(.playing), blockedChrome(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.chrome.bundleID)
        XCTAssertEqual(d.rule, .playing)
        XCTAssertEqual(d.activeSources.count, 2)
    }

    func testSilentBlockedBrowserIsSkipped() {
        let chromeFirst = [PriorityEntry(PlayerCatalog.chrome), PriorityEntry(PlayerCatalog.appleMusic)]
        let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: chromeFirst,
                              sources: [music(.paused), blockedChrome(.unknown)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
    }

    func testBlockedSourceIsNotControllable() {
        XCTAssertFalse(blockedChrome(.playing).isControllable)
        XCTAssertTrue(blockedChrome(.playing).isPlaying)
    }

    // MARK: Order × state matrix (Music and Chrome, both orders)

    func testSwappingOrderChangesTheTargetWhenStatesTie() {
        let musicFirst = [PriorityEntry(PlayerCatalog.appleMusic), PriorityEntry(PlayerCatalog.chrome)]
        let chromeFirst = Array(musicFirst.reversed())
        for state in [PlaybackState.playing, .paused] {
            let sources = [music(state), chrome(state)]
            let a = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: musicFirst,
                                  sources: sources, now: now)
            let b = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: chromeFirst,
                                  sources: sources, now: now)
            XCTAssertEqual(a.target?.bundleID, PlayerCatalog.appleMusic.bundleID, "Music first, both \(state)")
            XCTAssertEqual(b.target?.bundleID, PlayerCatalog.chrome.bundleID, "Chrome first, both \(state)")
        }
    }

    func testPlayingSourceWinsInEitherOrder() {
        let musicFirst = [PriorityEntry(PlayerCatalog.appleMusic), PriorityEntry(PlayerCatalog.chrome)]
        let chromeFirst = Array(musicFirst.reversed())
        let cases: [(MediaSource, MediaSource, String)] = [
            (music(.playing), chrome(.paused), PlayerCatalog.appleMusic.bundleID),
            (music(.paused), chrome(.playing), PlayerCatalog.chrome.bundleID),
            (music(.stopped), chrome(.playing), PlayerCatalog.chrome.bundleID),
            (music(.playing), chrome(.unknown, hasVideo: false), PlayerCatalog.appleMusic.bundleID)
        ]
        for (m, c, expected) in cases {
            for order in [musicFirst, chromeFirst] {
                let d = engine.decide(mode: .videoFirstIfActive, fallback: .musicOnly, priorities: order,
                                      sources: [m, c], now: now)
                XCTAssertEqual(d.target?.bundleID, expected,
                               "Music \(m.state), Chrome \(c.state), first: \(order[0].name)")
            }
        }
    }

    func testMusicOnlyIgnoresBrowserInEitherOrder() {
        let chromeFirst = [PriorityEntry(PlayerCatalog.chrome), PriorityEntry(PlayerCatalog.appleMusic)]
        let d = engine.decide(mode: .musicOnly, fallback: .musicOnly, priorities: chromeFirst,
                              sources: [music(.paused), chrome(.playing)], now: now)
        XCTAssertEqual(d.target?.bundleID, PlayerCatalog.appleMusic.bundleID)
    }
}
