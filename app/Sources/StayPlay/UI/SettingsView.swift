import AppKit
import SwiftUI
import StayPlayCore

struct SettingsView: View {
    @EnvironmentObject var router: SettingsRouter

    var body: some View {
        TabView(selection: $router.tab) {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsRouter.Tab.general)
            SourcesSettingsView()
                .tabItem { Label("Sources", systemImage: "list.number") }
                .tag(SettingsRouter.Tab.sources)
            KeysSettingsView()
                .tabItem { Label("Keys", systemImage: "keyboard") }
                .tag(SettingsRouter.Tab.keys)
            BluetoothSettingsView()
                .tabItem { Label("Bluetooth & AirPods", systemImage: "airpodspro") }
                .tag(SettingsRouter.Tab.bluetooth)
            DiagnosticsView(standalone: false)
                .tabItem { Label("Diagnostics", systemImage: "waveform.path.ecg") }
                .tag(SettingsRouter.Tab.diagnostics)
        }
        .padding(.top, 8)
        .frame(minWidth: 640, minHeight: 500)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore
    @EnvironmentObject var permissions: PermissionsManager

    /// The config keeps minutes; the UI works in seconds because the memory is meant to be short.
    private var stickinessSeconds: Binding<Double> {
        Binding(get: { (store.config.stickinessMinutes * 60).rounded() },
                set: { store.config.stickinessMinutes = $0 / 60 })
    }

    var body: some View {
        Form {
            Section {
                Toggle("Launch StayPlay at login", isOn: Binding(
                    get: { model.launchAtLoginEnabled },
                    set: { model.setLaunchAtLogin($0) }
                ))
                if let message = model.launchAtLoginMessage {
                    HStack {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { LaunchAtLogin.openLoginItemsSettings() }
                            .controlSize(.small)
                    }
                }
            }

            Section {
                Picker("Mode", selection: Binding(
                    get: { store.config.baseMode },
                    set: { model.setBaseMode($0) }
                )) {
                    ForEach(BaseMode.allCases) { mode in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.displayName)
                            Text(mode.explanation).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)

                if let pin = store.config.pin {
                    HStack {
                        Label("Pinned to \(model.displayName(for: pin.bundleID))", systemImage: "pin.fill")
                        Spacer()
                        Button("Unpin") { model.unpin() }
                    }
                }
            } header: {
                Text("Routing")
            } footer: {
                Text("A pin (from the menu or with ⌥⌘P) overrides the mode until it ends.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Behavior") {
                Toggle("Pause the other source when switching", isOn: $store.config.pauseOtherOnSwitch)
                Toggle("Play launches my top app when nothing is running", isOn: $store.config.launchTopPriorityWhenIdle)
                Toggle(isOn: $store.config.pauseAllWhenSeveralPlay) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Play/Pause stops every source that is playing")
                        Text("Off: it pauses only the first playing source in your list.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Stepper(value: stickinessSeconds, in: 0...300, step: 15) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remember the last controlled source for \(Int(stickinessSeconds.wrappedValue)) s")
                        Text("So Pause, then Play resumes the same source. After that, your list order decides.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Permissions") {
                HStack {
                    Label(permissions.accessibilityGranted ? "Accessibility: granted" : "Accessibility: not granted",
                          systemImage: permissions.accessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .foregroundStyle(permissions.accessibilityGranted ? Color.green : Color.orange)
                    Spacer()
                    if !permissions.accessibilityGranted {
                        Button("Grant…") { permissions.requestAccessibility() }
                    } else {
                        Button("Open Settings") { permissions.openAccessibilitySettings() }
                    }
                }
                HStack {
                    Label("Automation (control Spotify, Music, browsers)", systemImage: "applescript")
                    Spacer()
                    Button("Open Settings") { permissions.openAutomationSettings() }
                }
            }

            Section {
                HStack {
                    Text("Config file")
                    Spacer()
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
                    }
                    Button("Reset to Defaults", role: .destructive) { store.resetToDefaults() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Sources

struct SourcesSettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore
    @State var newDomain = ""

    private var availableToAdd: [PlayerInfo] {
        let existing = Set(store.config.priorities.map(\.bundleID))
        return PlayerCatalog.all.filter { !existing.contains($0.bundleID) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keys go to whatever is playing. When several play, or none, the higher source wins. Drag to reorder; turn a source off to ignore it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List {
                ForEach($store.config.priorities) { $entry in
                    SourceRow(entry: $entry,
                              index: (store.config.priorities.firstIndex(where: { $0.id == entry.id }) ?? 0) + 1,
                              source: model.sourcesByID[entry.bundleID],
                              ignoredByMode: store.config.pin == nil && store.config.baseMode == .musicOnly && entry.kind != .music,
                              isNextTarget: model.currentTarget?.bundleID == entry.bundleID,
                              onRemove: { remove(entry.bundleID) })
                }
                .onMove { from, to in
                    store.config.priorities.move(fromOffsets: from, toOffset: to)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .frame(minHeight: 240)

            HStack {
                Menu {
                    let running = model.sourcesByID
                    ForEach(availableToAdd) { info in
                        Button {
                            store.update { $0.priorities.append(PriorityEntry(info)) }
                        } label: {
                            Text(running[info.bundleID]?.isRunning == true ? "\(info.name) — running" : info.name)
                        }
                    }
                    if availableToAdd.isEmpty {
                        Text("All supported players are in the list")
                    }
                } label: {
                    Label("Add Source", systemImage: "plus")
                }
                .fixedSize()

                Button("Restore Default Order") {
                    store.update { $0.priorities = StayPlayConfig.defaultPriorities }
                }
                Spacer()
                Button {
                    model.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }

            GroupBox("Extra media sites for browsers") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("YouTube, Twitch, Netflix, Vimeo, SoundCloud and other popular sites are built in. Add more domains here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        TextField("example.tv", text: $newDomain)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(addDomain)
                        Button("Add", action: addDomain)
                            .disabled(newDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if !store.config.extraVideoDomains.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(store.config.extraVideoDomains, id: \.self) { domain in
                                    HStack(spacing: 4) {
                                        Text(domain).font(.caption)
                                        Button {
                                            store.update { $0.extraVideoDomains.removeAll { $0 == domain } }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                                }
                            }
                        }
                    }
                }
                .padding(4)
            }
        }
        .padding(20)
    }

    private func remove(_ bundleID: String) {
        store.update { config in
            config.priorities.removeAll { $0.bundleID == bundleID }
            if config.pin?.bundleID == bundleID { config.pin = nil }
        }
    }

    private func addDomain() {
        let domain = newDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !domain.isEmpty else { return }
        store.update { config in
            if !config.extraVideoDomains.contains(domain) { config.extraVideoDomains.append(domain) }
        }
        newDomain = ""
    }
}

private struct SourceRow: View {
    @Binding var entry: PriorityEntry
    let index: Int
    let source: MediaSource?
    /// Music Only is on and this entry isn't a music source, so the engine skips it.
    let ignoredByMode: Bool
    /// The next media key goes here.
    let isNextTarget: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
            Text("\(index)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .trailing)
            AppIconView(bundleID: entry.bundleID, kind: entry.kind, size: 24)
                .opacity(entry.enabled ? 1 : 0.4)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .foregroundStyle(entry.enabled ? Color.primary : Color.secondary)
                    if isNextTarget {
                        Text("Next key")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(isWarning ? Color.orange : Color.secondary)
                    .lineLimit(1)
                    .help(statusText)
            }
            Spacer()
            Picker("Kind", selection: $entry.kind) {
                ForEach(SourceKind.allCases) { kind in
                    Label(kind.displayName, systemImage: kind.symbolName).tag(kind)
                }
            }
            .labelsHidden()
            .frame(width: 130)
            .help("Music Only uses only sources of kind Music.")
            Toggle("Enabled", isOn: $entry.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            Button(action: onRemove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove from list")
        }
        .padding(.vertical, 3)
    }

    private var isWarning: Bool {
        entry.enabled && !ignoredByMode && source?.isBlocked == true
    }

    private var statusText: String {
        guard entry.enabled else { return "Off" }
        if ignoredByMode { return "Ignored in Music Only" }
        guard let source = source else { return "Not running" }
        if source.isBlocked {
            let state = source.isPlaying ? "Playing, but" : "StayPlay"
            return "\(state) can't control it · \(source.detail ?? "allow Automation and JavaScript")"
        }
        var text = source.state.displayName
        if let detail = source.detail, source.kind == .browser { text += " · \(detail)" }
        return text
    }
}

// MARK: - Keys

struct KeysSettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore

    private func binding(for key: MediaKey) -> Binding<Bool> {
        Binding(
            get: { store.config.interceptedKeys.contains(key) },
            set: { on in
                store.update { config in
                    if on { config.interceptedKeys.insert(key) } else { config.interceptedKeys.remove(key) }
                }
            }
        )
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    if model.isTapActive {
                        Label("Capturing media keys", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("Not capturing — Accessibility access needed", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("Restart Capture") { model.restartTap() }
                }
            } footer: {
                Text("StayPlay uses an active event tap at the HID level. Captured keys never reach macOS Now Playing, so browsers can't take them over.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Keys StayPlay handles") {
                ForEach(MediaKey.allCases) { key in
                    Toggle(isOn: binding(for: key)) {
                        Label(key.displayName, systemImage: key.symbolName)
                    }
                }
            }

            Section {
                Toggle("Let macOS handle a key when no source can be controlled", isOn: $store.config.systemFallbackWhenNoTarget)
            } header: {
                Text("Fallback")
            } footer: {
                Text("Off: the key is swallowed, so it never reaches the browser. On: macOS Now Playing gets it (it may go to a browser).")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Shortcuts") {
                Toggle(isOn: $store.config.pinShortcutEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("⌥⌘P pins or unpins the current source")
                        Text("Works system-wide while StayPlay is running.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Bluetooth & AirPods

struct BluetoothSettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore
    @EnvironmentObject var flags: ChromiumFlagChecker

    @State var confirmBrowser: ChromiumBrowser?
    @State var confirmDisable = true
    @State var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Text("Keyboard media keys are always captured directly. AirPods, Bluetooth headsets and Control Center go through macOS Now Playing instead, which browsers can grab. These options help with that.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                Toggle(isOn: $store.config.nowPlayingProxyEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claim Now Playing for StayPlay")
                        Text("StayPlay registers as the Now Playing app (with silent audio) and forwards headset buttons to your chosen source.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker("Re-claim every", selection: $store.config.nowPlayingReclaimSeconds) {
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds").tag(10.0)
                    Text("30 seconds").tag(30.0)
                    Text("1 minute").tag(60.0)
                }
                .disabled(!store.config.nowPlayingProxyEnabled)
                if store.config.nowPlayingProxyEnabled {
                    Label(model.nowPlayingProxyRunning ? "Proxy running" : "Proxy not running",
                          systemImage: model.nowPlayingProxyRunning ? "dot.radiowaves.left.and.right" : "exclamationmark.triangle")
                        .foregroundStyle(model.nowPlayingProxyRunning ? Color.green : Color.orange)
                }
            } header: {
                Text("Now Playing proxy (experimental)")
            } footer: {
                Text("A browser that starts a video can still take Now Playing between re-claims. Keeps the audio device awake, which uses a little more power.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                let browsers = flags.relevantBrowsers
                if browsers.isEmpty {
                    Text("No Chromium-based browsers found.")
                        .foregroundStyle(.secondary)
                }
                ForEach(browsers) { browser in
                    ChromiumBrowserRow(browser: browser,
                                       status: flags.status(for: browser),
                                       busy: flags.busyBrowserIDs.contains(browser.bundleID),
                                       onFix: { request(browser, disable: true) },
                                       onRevert: { request(browser, disable: false) })
                }
                HStack {
                    Spacer()
                    Button("Re-check") { flags.refresh() }
                }
            } header: {
                Text("Stop browsers from grabbing media keys")
            } footer: {
                Text("Sets chrome://flags › Hardware Media Key Handling to Disabled. The browser must quit to apply it. A backup is saved as “Local State.stayplay.bak”. Safari has no such setting; use Music Only or a pin.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { flags.refresh() }
        .alert(confirmTitle, isPresented: Binding(
            get: { confirmBrowser != nil },
            set: { if !$0 { confirmBrowser = nil } }
        ), presenting: confirmBrowser) { browser in
            Button(confirmDisable ? "Quit & Fix" : "Quit & Revert") {
                flags.quitAndApply(browser, disableMediaKeys: confirmDisable) { handle($0, browser: browser) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { browser in
            Text("\(browser.name) will quit, StayPlay will update its settings, then reopen it. Your tabs are restored if the browser is set to continue where you left off.")
        }
        .alert("Couldn't update the browser", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var confirmTitle: String {
        guard let browser = confirmBrowser else { return "" }
        return "Quit \(browser.name)?"
    }

    private func request(_ browser: ChromiumBrowser, disable: Bool) {
        if flags.isRunning(browser) {
            confirmDisable = disable
            confirmBrowser = browser
        } else {
            flags.apply(browser, disableMediaKeys: disable) { handle($0, browser: browser) }
        }
    }

    private func handle(_ result: Result<Void, Error>, browser: ChromiumBrowser) {
        switch result {
        case .success:
            model.trace.info("Hybrid", "\(browser.name): media key flag \(flags.status(for: browser) == .fixed ? "set" : "removed").")
        case .failure(let error):
            errorMessage = error.localizedDescription
            model.trace.error("Hybrid", "\(browser.name): \(error.localizedDescription)")
        }
    }
}

private struct ChromiumBrowserRow: View {
    let browser: ChromiumBrowser
    let status: ChromiumFlagStatus
    let busy: Bool
    let onFix: () -> Void
    let onRevert: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            AppIconView(bundleID: browser.bundleID, kind: .browser, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(browser.name)
                Label(status.title, systemImage: statusSymbol)
                    .font(.caption)
                    .foregroundStyle(statusColor)
            }
            Spacer()
            if busy {
                ProgressView().controlSize(.small)
            } else {
                switch status {
                case .needsFix:
                    Button("Fix…", action: onFix)
                        .buttonStyle(.borderedProminent)
                case .fixed:
                    Button("Revert", action: onRevert)
                case .notInstalled, .unreadable:
                    EmptyView()
                }
            }
        }
    }

    private var statusSymbol: String {
        switch status {
        case .fixed: return "checkmark.circle.fill"
        case .needsFix: return "exclamationmark.triangle.fill"
        case .notInstalled, .unreadable: return "questionmark.circle"
        }
    }

    private var statusColor: Color {
        switch status {
        case .fixed: return .green
        case .needsFix: return .orange
        case .notInstalled, .unreadable: return .secondary
        }
    }
}
