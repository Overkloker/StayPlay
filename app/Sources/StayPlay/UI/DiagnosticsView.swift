import AppKit
import SwiftUI
import StayPlayCore

/// Live trace of every key press: key → sources → rule → action → result.
struct DiagnosticsView: View {
    let standalone: Bool

    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ConfigStore
    @EnvironmentObject var trace: TraceStore

    @State var filter = ""
    @State var keysOnly = false

    private var visibleEntries: [TraceEntry] {
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return trace.entries.reversed().filter { entry in
            if keysOnly && entry.category != "Key" { return false }
            if query.isEmpty { return true }
            return entry.line.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            stateSummary
            toolbar
            logList
        }
        .padding(standalone ? 16 : 20)
        .onAppear {
            model.refresh()
            model.probeSystemNowPlaying()
        }
    }

    // MARK: Summary

    private var stateSummary: some View {
        HStack(alignment: .top, spacing: 12) {
            summaryTile(title: "Event tap",
                        value: model.isTapActive ? "Active" : "Inactive",
                        detail: tapDetail,
                        symbol: model.isTapActive ? "checkmark.circle.fill" : "xmark.octagon.fill",
                        tint: model.isTapActive ? .green : .red)
            summaryTile(title: "macOS Now Playing",
                        value: model.systemNowPlaying ?? "Unavailable",
                        detail: "What the system would control",
                        symbol: "dot.radiowaves.left.and.right",
                        tint: .blue)
            summaryTile(title: "StayPlay target",
                        value: model.currentTarget?.name ?? "None",
                        detail: model.preview.map { "\($0.rule.title) — \($0.reason)" } ?? "—",
                        symbol: "scope",
                        tint: .accentColor)
        }
    }

    private var tapDetail: String {
        switch model.tapStatus {
        case .active(let location): return "\(location) level, head of chain"
        case .failed(let reason): return reason
        case .stopped: return "Stopped"
        }
    }

    private func summaryTile(title: String, value: String, detail: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.headline)
                .lineLimit(1)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            Toggle("Debug logging", isOn: $store.config.debugLogging)
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("Also log source snapshots, app launches and player notifications.")
            Toggle("Keys only", isOn: $keysOnly)
                .toggleStyle(.checkbox)
            TextField("Filter", text: $filter)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 200)
            Spacer()
            Button {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(diagnosticsReport(), forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            Button(role: .destructive) {
                trace.clear()
            } label: {
                Label("Clear", systemImage: "trash")
            }
        }
    }

    // MARK: Log

    private var logList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(visibleEntries) { entry in
                    TraceRow(entry: entry)
                    Divider().opacity(0.4)
                }
                if visibleEntries.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "keyboard")
                            .font(.title)
                            .foregroundStyle(.tertiary)
                        Text("Press a media key to see how StayPlay routes it.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
    }

    private func diagnosticsReport() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "dev"
        var lines: [String] = []
        lines.append("StayPlay \(version) — macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Event tap: \(tapDetail)")
        lines.append("Mode: \(store.config.mode.displayName) (base: \(store.config.baseMode.displayName))")
        lines.append("macOS Now Playing: \(model.systemNowPlaying ?? "unavailable")")
        lines.append("Target: \(model.currentTarget?.name ?? "none") — \(model.preview?.reason ?? "")")
        lines.append("Sources: " + model.sources.map(\.traceSummary).joined(separator: ", "))
        lines.append("")
        lines.append(trace.exportText())
        return lines.joined(separator: "\n")
    }
}

private struct TraceRow: View {
    let entry: TraceEntry

    private var tint: Color {
        switch entry.level {
        case .debug: return .secondary
        case .info: return .primary
        case .warning: return .orange
        case .error: return .red
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry.timeString)
                .foregroundStyle(.secondary)
            Text(entry.category)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
                .lineLimit(1)
            Text(entry.message)
                .foregroundStyle(tint)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }
}
