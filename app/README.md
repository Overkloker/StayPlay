# StayPlay for macOS

A menu bar app that makes the **Play/Pause, Next and Previous** keys control only the player
you choose. Browsers (YouTube tabs, autoplaying ads, web players) can't take them over.

- Native Swift, SwiftUI + AppKit, no third-party dependencies
- macOS 13 Ventura or later, universal binary (Apple Silicon + Intel)
- Menu bar only (`LSUIElement`), idle CPU ≈ 0, no polling while the menu is closed

## Build

### Xcode project (recommended, produces StayPlay.app)

```sh
brew install xcodegen
cd app
xcodegen generate
open StayPlay.xcodeproj        # or:
xcodebuild -project StayPlay.xcodeproj -scheme StayPlay -configuration Release \
  -destination 'generic/platform=macOS' build
```

### Swift Package Manager (quick runs and tests)

```sh
swift build --package-path app            # builds the executable
swift test  --package-path app            # unit tests for StayPlayCore
swift run   --package-path app StayPlay   # runs without a bundle (no icon, no login item)
```

The SPM build has no asset catalog, so the menu bar icon falls back to an SF Symbol. Launch at
login needs the real `.app` bundle.

### CI

`.github/workflows/build.yml` runs on `macos-15` with the latest stable Xcode. It builds with
SwiftPM, runs the tests, generates the Xcode project, builds a universal Release `.app`,
ad-hoc signs it with the hardened runtime and entitlements, and uploads `StayPlay.zip` as an
artifact.

The CI build is ad-hoc signed, not notarized. The first time, open it with right-click › Open,
or run `xattr -dr com.apple.quarantine StayPlay.app`.

## Permissions

| Permission | Why | What happens without it |
|---|---|---|
| **Accessibility** | Needed to create the active event tap that captures media keys. | The menu shows "Media keys not intercepted — Grant Access". Nothing crashes; keys go to macOS as usual. StayPlay polls and starts capturing as soon as access is granted. |
| **Automation** (per app) | Sends Play/Pause/Next/Previous to Spotify, Music, VLC and browsers through Apple Events. macOS asks once per app. | That app can't be controlled. The menu shows an issue with a button that opens System Settings › Privacy & Security › Automation (error -1743). |
| **Allow JavaScript from Apple Events** (browsers) | Needed to control `<video>`/`<audio>` in a tab. Chrome/Edge/Brave/Arc: View › Developer. Safari: Develop menu. | Browser video can't be controlled. StayPlay says exactly which setting to turn on. |

If you rebuild with a different signature, macOS may treat it as a new app. Remove StayPlay
from the Accessibility list and add it again.

## How it guarantees keyboard capture

1. **Active HID-level tap.** `CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
   options: .defaultTap, …)` (falls back to `.cgSessionEventTap`) for `NSSystemDefined` events
   (type 14). This is upstream of the media control daemon that feeds system Now Playing.
2. **Decode, then consume.** Subtype 8 events are decoded
   (`keyCode = (data1 & 0xFFFF0000) >> 16`, `state = (data1 & 0xFF00) >> 8`, `0xA` down, `0xB` up).
   For enabled keys the callback returns `nil` for down, up **and** repeats, so the event
   never reaches Now Playing, the browser or any other app. Volume and brightness keys pass through.
3. **Direct delivery.** StayPlay sends the command straight to the target app with AppleScript
   (or JavaScript in the browser tab). It never routes through Now Playing.
4. **Tap watchdog.** The tap has its own thread and run loop, so a busy main thread can't make
   macOS time it out. `tapDisabledByTimeout` / `tapDisabledByUserInput` re-enable it at once.
   A 3-second health check re-enables or recreates it, and it's rebuilt after sleep/wake and
   fast user switching.
5. **No target, no leak.** When nothing can be controlled, the key is swallowed (default). An
   opt-in setting re-posts it to macOS with a marker the tap recognises.

AirPods, Bluetooth headset buttons and Control Center don't produce keyboard events. They talk
to Now Playing directly, so the tap can't see them. See **Bluetooth & AirPods** below.

## Modes

| Mode | Behavior |
|---|---|
| **Music Only** | Only sources of kind *Music* are considered. Browsers and video apps are ignored. |
| **Video First** | If a video app or browser tab is **playing**, keys control it. Otherwise music. |
| **Pin** | Keys control one app, for 15 min / 1 h / 3 h or until you unpin. ⌥⌘P toggles a pin on the current source. If the pinned app isn't running, the base mode decides; if nothing else runs, Play launches the pinned app. |

Fallback chain (the `PriorityEngine`, unit-tested):
1. *(Video First)* first playing video source, in priority order
2. first playing eligible source
3. the source controlled most recently (within *N* minutes, default 10), so pause → play resumes the same thing
4. highest-priority running source (a browser counts only if it has a media tab)
5. highest-priority launchable app (Play launches it)
6. nothing: the key is swallowed (or handed to macOS if you opted in)

Options: *Pause the other source when switching*, *Play launches my top app*, how long to
remember the last source, which keys to intercept, extra media domains for browsers.

## Architecture

```
                      ┌──────────────────────────── StayPlay.app ────────────────────────────┐
 keyboard ──HID──▶ MediaKeyTap (EventTap/)                                                    │
                      │  own thread, CGEventTap, returns nil  ──▶ consumed, never reaches     │
                      │                                            Now Playing                │
                      ▼  MediaKey                                                             │
 AirPods ─▶ NowPlayingProxy (Hybrid/, opt-in) ─▶ AppModel (App/)  — serial work queue         │
                                                  │                                           │
                                                  ├─▶ SourceResolver (SourceResolver/)        │
                                                  │     NSWorkspace running apps +            │
                                                  │     controller state queries → [MediaSource]
                                                  │                                           │
                                                  ├─▶ PriorityEngine (StayPlayCore, pure)     │
                                                  │     mode + priorities + sources → Decision{target, rule, reason}
                                                  │                                           │
                                                  ├─▶ PlayerController (Controllers/)         │
                                                  │     ScriptedAppController: Spotify, Music, VLC (cached NSAppleScript)
                                                  │     BrowserVideoController: Safari, Chrome, Arc, Edge, Brave (JS in tab)
                                                  │     SystemMediaKeyPoster: opt-in fallback │
                                                  │                                           │
                                                  └─▶ TraceStore (Logging/) → Diagnostics     │
                                                                                              │
 ConfigStore (Config/)  JSON at ~/Library/Application Support/StayPlay/config.json            │
 PermissionsManager, LaunchAtLogin (SMAppService), ChromiumFlagChecker (Hybrid/)              │
 UI/: MenuBarExtra (.window), Settings, Diagnostics, Onboarding                               │
                      └───────────────────────────────────────────────────────────────────────┘
```

```
app/
├── Package.swift                 SwiftPM: StayPlayCore (library), StayPlay (executable), tests
├── project.yml                   XcodeGen: StayPlayCore (static lib) + StayPlay.app
├── Resources/                    Info.plist, StayPlay.entitlements, Assets.xcassets
├── Sources/StayPlayCore/         pure logic, no AppKit (unit-tested)
│   ├── MediaKey.swift            NX_KEYTYPE_* keys, data1 decoder/encoder
│   ├── Models.swift              MediaSource, PlayerCatalog, PriorityEntry, BaseMode, Pin, Mode
│   ├── PriorityEngine.swift      state machine → Decision{target, rule, reason, pinExpired}
│   ├── StayPlayConfig.swift      Codable config with lenient decoding and defaults
│   ├── VideoSiteMatcher.swift    which tab URLs are media sites
│   └── ChromiumLocalState.swift  edit browser.enabled_labs_experiments safely
├── Sources/StayPlay/
│   ├── App/                      @main App, AppDelegate, AppModel (coordinator)
│   ├── EventTap/                 MediaKeyTap
│   ├── SourceResolver/           SourceResolver, SystemNowPlayingProbe (diagnostics only)
│   ├── Controllers/              PlayerController, AppleScriptRunner, Spotify/Music/VLC, browsers
│   ├── Config/                   ConfigStore (atomic, debounced writes)
│   ├── Logging/                  os.Logger categories + in-memory trace ring buffer
│   ├── Permissions/              Accessibility prompt + polling, Settings deep links
│   ├── LaunchAtLogin/            SMAppService.mainApp
│   ├── Hybrid/                   NowPlayingProxy, ChromiumFlagChecker
│   └── UI/                       MenuBarView, SettingsView, DiagnosticsView, OnboardingView
└── Tests/StayPlayTests/          PriorityEngine, decoder, config, matcher, Local State tests
```

## Diagnostics

Menu › Diagnostics… shows:
- event tap status (level, active or not),
- what **macOS** considers Now Playing (from the private MediaRemote framework; shows
  "Unavailable" on systems that block it),
- the current StayPlay target and the rule that chose it,
- a live trace, one line per key press:

```
⏯ Play / Pause [Keyboard] → sources[Spotify ⏸, Google Chrome ▶︎ [media tab]] → rule: Active video
  (Google Chrome is playing video.) → action: Google Chrome.playPause → ok (playPause in YouTube → paused) · 38 ms
```

Turn on **Debug logging** to also see source snapshots, app launches and player notifications.
Everything also goes to the unified log:

```sh
log stream --predicate 'subsystem == "com.overkloker.stayplay"' --level debug
```

## Bluetooth & AirPods (experimental, off by default)

Settings › Bluetooth & AirPods:

- **Claim Now Playing for StayPlay**: registers `MPRemoteCommandCenter` handlers, publishes
  `MPNowPlayingInfoCenter` info, keeps a silent `AVAudioEngine` stream, and re-claims every
  5–60 s and after audio route changes. Headset buttons are forwarded to the engine's target.
  A browser can still win Now Playing between re-claims, so this is best effort.
- **Stop browsers from grabbing media keys**: for Chrome, Chrome Beta/Canary, Arc, Edge, Brave
  and Vivaldi, StayPlay reads `Local State` and checks
  `browser.enabled_labs_experiments` for `hardware-media-key-handling@2` (chrome://flags ›
  Hardware Media Key Handling › Disabled). **Fix…** quits the browser (after asking), edits
  only that list, keeps a backup (`Local State.stayplay.bak`), and reopens the browser.
  **Revert** removes the flag. The same logic exists as a shell script in
  `scripts/disable-media-keys.sh`.

## Config

`~/Library/Application Support/StayPlay/config.json`. Pretty-printed and written atomically.
Unknown keys are ignored and missing keys use defaults. If the file can't be read, it is moved
aside as `config.corrupt-<timestamp>.json` and defaults are used.
