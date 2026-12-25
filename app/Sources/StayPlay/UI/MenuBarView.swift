import AppKit
import SwiftUI
import StayPlayCore

/// The menu bar window (MenuBarExtra, `.window` style).
struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NowPlayingHeader()
            KeysStatusRow()
            ModeSection()
            PriorityPreview()
            if !model.issues.isEmpty {
                IssuesSection()
            }
            Divider()
            FooterRow()
        }
        .padding(14)
        .frame(width: 340)
        .onAppear { model.menuDidOpen() }
        .onDisappear { model.menuDidClose() }
    }
}

// MARK: - Header

private struct NowPlayingHeader: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let target = model.currentTarget
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                if let target = target {
                    AppIconView(bundleID: target.bundleID, kind: target.kind, size: 44)
                } else {
                    Image(systemName: "speaker.slash.circle.fill")
                        .resizable()
                        .frame(width: 44, height: 44)
                        .foregroundStyle(.secondary)
                }
                if let target = target, target.isRunning {
                    Image(systemName: target.state.symbolName)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(target.state == .playing ? Color.green : Color.gray))
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                        .offset(x: 3, y: 3)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("KEYS CONTROL")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(target?.name ?? "Nothing to control")
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle(for: target))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                TransportButton(systemImage: "backward.fill", help: "Previous") { model.send(.previous) }
                TransportButton(systemImage: "playpause.fill", prominent: true, help: "Play / Pause") { model.send(.playPause) }
                TransportButton(systemImage: "forward.fill", help: "Next") { model.send(.next) }
            }
        }
        .card(highlighted: target?.isPlaying == true)
        .help(model.preview?.reason ?? "")
    }

    private func subtitle(for target: MediaSource?) -> String {
        guard let target = target else {
            return model.preview?.reason ?? "Add a source in Settings."
        }
        var parts: [String] = []
        parts.append(target.isRunning ? target.state.displayName : "Not running — Play launches it")
        if let rule = model.preview?.rule { parts.append(rule.title) }
        if let detail = target.detail, target.kind == .browser { parts.append(detail) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Keys status

private struct KeysStatusRow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            if model.isTapActive {
                StatusPill(text: "Media keys: Active", systemImage: "checkmark.circle.fill", tint: .green)
                if model.nowPlayingProxyRunning {
                    StatusPill(text: "AirPods proxy", systemImage: "airpodspro", tint: .blue)
                }
                Spacer()
                if let last = model.lastAction {
                    Text(last)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
                StatusPill(text: "Media keys not intercepted", systemImage: "exclamationmark.triangle.fill", tint: .orange)
                Spacer()
                Button("Grant Access") {
                    model.permissions.requestAccessibility()
                    WindowManager.shared.showOnboarding()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - Mode

private enum ModeChoice: String, CaseIterable, Identifiable {
    case music, video, pin
    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: return "Music Only"
        case .video: return "All Sources"
        case .pin: return "Pin"
        }
    }
}

private struct ModeSection: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore

    private var modeBinding: Binding<ModeChoice> {
        Binding(
            get: {
                if store.config.pin != nil { return .pin }
                return store.config.baseMode == .musicOnly ? .music : .video
            },
            set: { choice in
                switch choice {
                case .music: model.setBaseMode(.musicOnly)
                case .video: model.setBaseMode(.videoFirstIfActive)
                case .pin: model.pin(duration: nil)
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Mode")
            Picker("Mode", selection: modeBinding) {
                ForEach(ModeChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if let pin = store.config.pin {
                PinRow(pin: pin)
            } else {
                Text(store.config.baseMode.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct PinRow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore
    let pin: Pin

    var body: some View {
        HStack(spacing: 8) {
            AppIconView(bundleID: pin.bundleID, kind: PlayerCatalog.info(for: pin.bundleID)?.kind ?? .music, size: 22)

            VStack(alignment: .leading, spacing: 1) {
                Menu {
                    ForEach(store.config.priorities) { entry in
                        Button {
                            model.pin(bundleID: entry.bundleID, duration: pin.until.map { $0.timeIntervalSinceNow })
                        } label: {
                            if entry.bundleID == pin.bundleID {
                                Label(entry.name, systemImage: "checkmark")
                            } else {
                                Text(entry.name)
                            }
                        }
                    }
                } label: {
                    Text("Pinned to \(model.displayName(for: pin.bundleID))")
                        .font(.callout.weight(.medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Group {
                    if let until = pin.until {
                        Text("Ends ") + Text(until, style: .relative) + Text(" from now")
                    } else {
                        Text("Until you unpin · ⌥⌘P toggles")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                Button("15 minutes") { model.setPinDuration(15 * 60) }
                Button("1 hour") { model.setPinDuration(60 * 60) }
                Button("3 hours") { model.setPinDuration(3 * 60 * 60) }
                Divider()
                Button("Until I unpin") { model.setPinDuration(nil) }
            } label: {
                Image(systemName: "timer")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Pin duration")

            Button("Unpin") { model.unpin() }
                .controlSize(.small)
        }
        .card(highlighted: true)
    }
}

// MARK: - Priority list

private struct PriorityPreview: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore

    var body: some View {
        let sources = model.sourcesByID
        let entries = Array(store.config.priorities.filter { $0.enabled }.prefix(6))
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle("Priority")
                Spacer()
                Button("Edit…") { WindowManager.shared.showSettings(tab: .sources) }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            VStack(spacing: 2) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    PriorityPreviewRow(index: index + 1,
                                       entry: entry,
                                       source: sources[entry.bundleID],
                                       isTarget: model.currentTarget?.bundleID == entry.bundleID)
                }
                if entries.isEmpty {
                    Text("No sources enabled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
            }
        }
    }
}

private struct PriorityPreviewRow: View {
    let index: Int
    let entry: PriorityEntry
    let source: MediaSource?
    let isTarget: Bool

    var body: some View {
        let state = source?.state ?? .notRunning
        HStack(spacing: 8) {
            Text("\(index)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 12)
            AppIconView(bundleID: entry.bundleID, kind: entry.kind, size: 18)
                .opacity(state == .notRunning ? 0.45 : 1)
            Text(entry.name)
                .font(.callout)
                .foregroundStyle(state == .notRunning ? Color.secondary : Color.primary)
                .lineLimit(1)
            if entry.kind == .browser, let source = source, source.hasVideo, let detail = source.detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if isTarget {
                Image(systemName: "arrowtriangle.left.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Color.accentColor)
                    .help("Media keys control this source")
            }
            Image(systemName: state.symbolName)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(state.tint)
                .frame(width: 14)
                .help(state.displayName)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isTarget ? Color.accentColor.opacity(0.12) : Color.clear)
        )
    }
}

// MARK: - Issues

private struct IssuesSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.issues) { issue in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.title).font(.callout.weight(.medium))
                        Text(issue.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: 4) {
                        switch issue.action {
                        case .openAccessibility:
                            Button("Open") { model.permissions.openAccessibilitySettings() }.controlSize(.small)
                        case .openAutomation:
                            Button("Allow…") { WindowManager.shared.showOnboarding() }.controlSize(.small)
                        case .enableCapture:
                            Button("Turn On") { model.enableCapture() }.controlSize(.small).buttonStyle(.borderedProminent)
                        case .javaScriptHelp, .none:
                            EmptyView()
                        }
                        if issue.id != "accessibility" && issue.id != "safety" {
                            Button {
                                model.dismissIssue(issue)
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Dismiss")
                        }
                    }
                }
                .card()
            }
        }
    }
}

// MARK: - Footer

private struct FooterRow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.isTapActive {
                Button {
                    model.suspendCapture()
                } label: {
                    Label("Pause Media Keys (emergency stop)", systemImage: "pause.circle")
                }
            }
            Button {
                PermissionsManager.shared.refreshNow()
                WindowManager.shared.showOnboarding()
            } label: {
                Label("Check Permissions…", systemImage: "checkmark.shield")
            }
            HStack(spacing: 4) {
            Button {
                WindowManager.shared.showSettings()
            } label: {
                Label("Settings…", systemImage: "gearshape")
            }
            Button {
                WindowManager.shared.showDiagnostics()
            } label: {
                Label("Diagnostics…", systemImage: "waveform.path.ecg")
            }
            Spacer()
            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
            }
            .keyboardShortcut("q")
            }
        }
        .buttonStyle(MenuRowButtonStyle())
        .labelStyle(.titleAndIcon)
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}
