import AppKit
import SwiftUI
import StayPlayCore

/// Cached app icons by bundle id. Main thread only.
enum AppIconProvider {
    private static var cache: [String: NSImage] = [:]
    private static var missing = Set<String>()

    /// One LaunchServices lookup per app for the whole run, including apps that aren't installed.
    static func icon(for bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        if missing.contains(bundleID) { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID)
            return nil
        }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }
}

/// An app icon, or an SF Symbol for the source kind when the app isn't installed.
struct AppIconView: View {
    let bundleID: String
    var kind: SourceKind = .music
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let image = AppIconProvider.icon(for: bundleID) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: kind.symbolName)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.18)
                    .foregroundStyle(.secondary)
                    .background(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .fill(Color.primary.opacity(0.08)))
            }
        }
        .frame(width: size, height: size)
    }
}

/// A small colored capsule with an icon and text.
struct StatusPill: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.14)))
    }
}

/// A rounded card background used in the menu.
struct CardBackground: ViewModifier {
    var highlighted = false

    func body(content: Content) -> some View {
        content
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(highlighted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
    }
}

extension View {
    func card(highlighted: Bool = false) -> some View {
        modifier(CardBackground(highlighted: highlighted))
    }
}

/// Small uppercase section title, like in macOS menus.
struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .tracking(0.6)
    }
}

/// A borderless button that highlights on hover, for menu rows.
struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuRowButton(configuration: configuration)
    }

    private struct MenuRowButton: View {
        let configuration: ButtonStyleConfiguration
        @State var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering || configuration.isPressed ? Color.primary.opacity(0.09) : Color.clear)
                )
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Round transport button (previous / play-pause / next).
struct TransportButton: View {
    let systemImage: String
    var prominent = false
    let help: String
    let action: () -> Void
    @State var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: prominent ? 15 : 12, weight: .semibold))
                .frame(width: prominent ? 34 : 28, height: prominent ? 34 : 28)
                .background(Circle().fill(prominent ? Color.accentColor.opacity(hovering ? 0.28 : 0.18)
                                                     : Color.primary.opacity(hovering ? 0.12 : 0.06)))
                .foregroundStyle(prominent ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

extension PlaybackState {
    var tint: Color {
        switch self {
        case .playing: return .green
        case .paused: return .orange
        case .stopped, .unknown: return .secondary
        case .notRunning: return .secondary.opacity(0.6)
        }
    }

    var symbolName: String {
        switch self {
        case .playing: return "play.fill"
        case .paused: return "pause.fill"
        case .stopped: return "stop.fill"
        case .unknown: return "questionmark"
        case .notRunning: return "moon.zzz"
        }
    }
}
