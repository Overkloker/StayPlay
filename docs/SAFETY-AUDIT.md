# Freeze-safety audit

Context: a build made the whole Mac stall for seconds on every click. This is the audit of every place StayPlay could block input or the main thread, and what guards it now.

## Event tap
- Listens only to system-defined events (media keys). The ⌥⌘P shortcut, which adds key-down events, is **off by default** (opt-in).
- Callback does decoding only: no I/O, no AppleScript, no Core Audio, no `sync`/`sleep`/`wait`. Commands go to a background queue. Enforced by `BlockingCallAuditTests`.
- `tapDisabledByTimeout` / `tapDisabledByUserInput`: re-enabled immediately.
- **Watchdog** (own queue, every 0.5 s) switches the tap off and keeps it off when: a callback runs for 1 s or more, macOS disables the tap 3 times in 30 s, 5 callbacks take over 150 ms in 10 s, or the main thread doesn't answer for 8 s. Rules live in `TapSafetyBreaker` (unit-tested). Nothing restarts the tap afterwards (health check, wake, session change all go through the same guard) until the user presses **Turn On**.

## Start-up and emergency stop
- Tap starts 1.5 s after launch, only when Accessibility is granted (and Input Monitoring, if the shortcut is on).
- **Safe mode:** if the last session didn't end with a normal quit, the tap stays off until the user turns it on.
- Menu: **Pause Media Keys (emergency stop)**; the choice persists across launches.

## Main thread
- `AppleScriptRunner` refuses to run on the main thread. `AutomationPermissions` never queries on main, and has no timer. Core Audio is queried lazily, off main, cached 2 s. No `DispatchQueue.main.sync` anywhere (audited by test). Permission timer only does the cheap Accessibility check every 3 s.

## Cannot be verified without a real Mac
- Whether the freeze came from these causes; real tap latency under load; how the system treats the tap while permissions change; Core Audio and Apple Event timing.
