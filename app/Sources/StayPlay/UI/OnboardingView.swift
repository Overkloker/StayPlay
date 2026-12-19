import AppKit
import SwiftUI
import StayPlayCore

/// First-run window: explains the Accessibility permission and lets the user pick a mode.
@MainActor
struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore
    @EnvironmentObject var permissions: PermissionsManager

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
                         title: "Say OK to the Automation prompts",
                         detail: "The first time StayPlay controls Spotify, Music or a browser, macOS asks once. For browser video, also turn on “Allow JavaScript from Apple Events” in the browser.",
                         done: false) {
                    Button("Open Settings") { permissions.openAutomationSettings() }
                }

                StepCard(number: 3,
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
        .frame(width: 560, height: 600)
        .onAppear { permissions.startPolling() }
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
