# StayPlay

Native macOS menu bar utility that locks the media keys (Play/Pause, Next, Previous) to the player **you** choose. Browsers, YouTube tabs and ads can no longer steal control.

| Folder | What's inside |
|---|---|
| [`app/`](app/) | Swift / AppKit + SwiftUI `MenuBarExtra` app. Active `CGEventTap` swallows media keys before macOS sees them and sends the command straight to the chosen player. See [app/README.md](app/README.md). |
| [`landing/`](landing/) | Static landing page (no frameworks, no build step). Open `landing/index.html` or serve with `python3 -m http.server`. |
| [`scripts/`](scripts/) | `disable-media-keys.sh` turns off "Hardware Media Key Handling" in Chrome, Arc, Edge, Brave, Vivaldi (`--revert`, `--dry-run`). |
| [`icons/`](icons/) | App icon set, `.icns`, menu bar template glyph, favicons, OG image, sources. |

## Build

```bash
# Quick build + tests (SwiftPM)
swift build -c release --package-path app
swift test --package-path app

# Full .app bundle
brew install xcodegen
cd app && xcodegen generate && open StayPlay.xcodeproj
```

CI builds and tests on every push (`.github/workflows/build.yml`) and uploads the `.app` as an artifact.

## Requirements

macOS 13+, Apple Silicon or Intel. Accessibility permission (to intercept media keys). Automation permission per player (to control Spotify / Music / browsers).
