import AppKit
import SwiftUI
import StayPlayCore

/// First-run window: explains the Accessibility permission and lets the user pick a mode.
@MainActor
struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore
    @EnvironmentObject var permissions: PermissionsManager
    @ObservedObject private var automation = AutomationPermissions.shared

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 28)
                .padding(.bottom, 20)

            VStack(spacing: 12) {
                StepCard(number: 1,
                         title: "Allow StayPlay to capture media keys",
                         detail: "System Settings › Privacy & Security › Accessibility → turn on StayPlay. StayPlay notices the change by itself.",
                         done: permissions.accessibilityGranted) {
                    if permissions.accessibilityGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.callout.weight(.medium))
                    } else {
                        Button("Grant Access") { permissions.requestAccessibility() }
                            .buttonStyle(.borderedProminent)
                    }
                }

                StepCard(number: 2,
                         title: "Allow Input Monitoring",
                         detail: "System Settings › Privacy & Security › Input Monitoring → turn on StayPlay. Some macOS versions need it next to Accessibility. If you don't see StayPlay in the list, press the button first.",
                         done: permissions.inputMonitoringGranted) {
                    if permissions.inputMonitoringGranted {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.callout.weight(.medium))
                    } else {
                        Button("Allow…") { permissions.requestInputMonitoring() }
                    }
                }

                AutomationCard(automation: automation, permissions: permissions)

                StepCard(number: 4,
                         title: "Choose how keys are routed",
                         detail: store.config.baseMode.explanation,
                         done: false) {
                    Picker("Mode", selection: Binding(
                        get: { store.config.baseMode },
                        set: { model.setBaseMode($0) }
                    )) {
                        ForEach(BaseMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
            }
            .padding(.horizontal, 28)

            Spacer(minLength: 16)

            footer
                .padding(.horizontal, 28)
                .padding(.bottom, 22)
        }
        .frame(width: 560, height: 700)
        .onAppear {
            permissions.startPolling()
            permissions.refreshNow()
            automation.refresh()
        }
        // No timer: statuses are re-read when the user comes back from System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refreshNow()
            automation.refresh()
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 84, height: 84)
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            Text("Welcome to StayPlay")
                .font(.system(size: 26, weight: .bold, design: .rounded))
            Text("Your media keys control the player you choose. Always.\nNo more YouTube tabs stealing Play/Pause.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var footer: some View {
        HStack {
            if !permissions.accessibilityGranted {
                Label("Media keys aren't captured until access is granted.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Label("All set. StayPlay lives in your menu bar.", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            }
            Spacer()
            Button(permissions.accessibilityGranted ? "Done" : "Later") {
                store.update { $0.hasCompletedOnboarding = true }
                WindowManager.shared.close("onboarding")
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
        }
    }
}

/// Step 3: one row per installed player. macOS asks only after the user presses that row's button,
/// and only about that one app. A denial can be undone with "Reset & Ask Again".
private struct AutomationCard: View {
    @ObservedObject var automation: AutomationPermissions
    @ObservedObject var permissions: PermissionsManager

    private var players: [PlayerInfo] { automation.installed }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(Color.accentColor.opacity(0.15))
                    Text("3")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Allow control of your player").font(.headline)
                    Text("Press Allow only for the player you use. macOS shows one prompt at a time and waits for your answer. For browser video, also turn on “Allow JavaScript from Apple Events” in the browser.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(players, id: \.bundleID) { info in
                        row(info)
                    }
                    if players.isEmpty {
                        Text("No supported players found.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxHeight: 130)
            HStack {
                Spacer()
                Button("Open Automation Settings") { permissions.openAutomationSettings() }
                    .controlSize(.small)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func row(_ info: PlayerInfo) -> some View {
        let status = automation.statuses[info.bundleID] ?? .unknown
        HStack(spacing: 8) {
            Text(info.name).font(.callout)
            Spacer()
            if automation.requesting == info.bundleID {
                ProgressView().controlSize(.small)
                Text("Waiting for your answer…").font(.caption).foregroundStyle(.secondary)
            } else if status == .granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption.weight(.medium))
            } else if status == .denied {
                Text("Denied").font(.caption).foregroundStyle(.orange)
                Button("Reset & Ask Again") { automation.resetAndRequest(bundleID: info.bundleID) }
                    .controlSize(.small)
                    .disabled(automation.requesting != nil)
            } else {
                if status == .notRunning {
                    Text("Will be opened").font(.caption).foregroundStyle(.secondary)
                }
                Button("Allow") { automation.request(bundleID: info.bundleID) }
                    .controlSize(.small)
                    .disabled(automation.requesting != nil)
            }
        }
    }
}

private struct StepCard<Accessory: View>: View {
    let number: Int
    let title: String
    let detail: String
    let done: Bool
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle()
                    .fill(done ? Color.green.opacity(0.18) : Color.accentColor.opacity(0.15))
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.green)
                } else {
                    Text("\(number)")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            accessory()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(done ? Color.green.opacity(0.35) : Color.primary.opacity(0.07), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.25), value: done)
    }
}
