# StayPlay scripts

## `disable-media-keys.sh`

Turns off Chromium's **Hardware Media Key Handling** flag in every installed
Chromium-based browser. That stops the browser from registering itself as a
"Now Playing" media source, so it no longer competes with your music player for
AirPods taps, Bluetooth headset buttons and Control Center.

It does the same thing as doing it by hand:

| Browser | Address to paste in a new tab | Set to | Then |
|---|---|---|---|
| Chrome | `chrome://flags/#hardware-media-key-handling` | Disabled | Relaunch |
| Arc | `arc://flags/#hardware-media-key-handling` (or `chrome://flags/…`) | Disabled | Relaunch |
| Edge | `edge://flags/#hardware-media-key-handling` | Disabled | Restart |
| Brave | `brave://flags/#hardware-media-key-handling` | Disabled | Relaunch |
| Vivaldi | `vivaldi://flags/#hardware-media-key-handling` | Disabled | Relaunch |
| Opera | `opera://flags/#hardware-media-key-handling` | Disabled | Relaunch |

Safari has no equivalent setting. StayPlay's key interception still covers
keyboard media keys there.

### Run it

```bash
# From a clone of the repo
./scripts/disable-media-keys.sh

# One line (once the repository is public)
curl -fsSL https://raw.githubusercontent.com/Overkloker/StayPlay/main/scripts/disable-media-keys.sh | bash

# Pass options through a pipe with `bash -s --`
curl -fsSL https://raw.githubusercontent.com/Overkloker/StayPlay/main/scripts/disable-media-keys.sh | bash -s -- --revert
```

### Options

| Option | Effect |
|---|---|
| `--revert` | Removes the override so the flag goes back to the browser default |
| `--dry-run` | Shows what would change. Nothing is modified and no browser is quit |
| `--browser <name>` | Only one browser: `chrome`, `chrome-beta`, `chrome-canary`, `arc`, `edge`, `brave`, `vivaldi`, `opera` |
| `-y`, `--yes` | Quits running browsers without asking |
| `--no-reopen` | Doesn't re-open the browsers it quit |
| `-h`, `--help` | Shows help |

### What it does, exactly

For each browser whose `Local State` file exists:

1. **Preview.** If the flag is already in the requested state, the browser is
   left alone and stays open.
2. **Quit.** If the browser is running, the script asks before quitting it
   (`tell application id "<bundle id>" to quit`) and waits up to 20 seconds.
   This step is needed because a running browser rewrites `Local State` when it
   exits, which would undo the change. When the script is piped from `curl`, it
   reads your answer from `/dev/tty`. If there is no terminal and you didn't pass
   `--yes`, it skips that browser.
3. **Back up.** It copies `Local State` to `Local State.stayplay.bak`, which is
   overwritten on each run.
4. **Edit.** In the `browser.enabled_labs_experiments` array, it removes every
   `hardware-media-key-handling@*` entry and then adds
   `hardware-media-key-handling@2` (option 2 means Disabled). With `--revert`
   it only removes the entries. No other key is touched. The file is written
   atomically.
5. **Re-open.** It re-opens the browsers it quit.

`Local State` locations (under `~/Library/Application Support/`):

| Browser | Path |
|---|---|
| Chrome | `Google/Chrome/Local State` |
| Chrome Beta / Canary | `Google/Chrome Beta/…`, `Google/Chrome Canary/…` |
| Arc | `Arc/User Data/Local State` |
| Edge | `Microsoft Edge/Local State` |
| Brave | `BraveSoftware/Brave-Browser/Local State` |
| Vivaldi | `Vivaldi/Local State` |
| Opera | `com.operasoftware.Opera/Local State` |

### Requirements

The script needs nothing beyond a stock Mac. It runs on macOS's built-in
`/bin/bash` 3.2 and edits JSON with JavaScript for Automation
(`osascript -l JavaScript`), which ships with every macOS. It doesn't use
Python, Homebrew, sudo or the network.

Exit codes: `0` means success or nothing to do, `1` means at least one browser
failed (for example an unreadable file or a browser that didn't quit), and `2`
means bad arguments.

### Tests

```bash
./scripts/test/run-tests.sh
```

This runs `bash -n`, `shellcheck` (if installed), unit tests of the JSON-edit
core under Node, and end-to-end runs against a fake `Application Support` tree.
The end-to-end runs use the test-only `STAYPLAY_JS_ENGINE=node` hook, so they
also work on Linux CI. That hook replaces JXA, so the real `osascript` code
path and the quit and re-open steps only run on a Mac.
