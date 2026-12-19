import AppKit
import SwiftUI

/// Which Settings tab is selected. Shared so other windows can open a specific tab.
final class SettingsRouter: ObservableObject {
    enum Tab: String, Hashable, CaseIterable {
        case general, sources, keys, bluetooth, diagnostics
    }

    static let shared = SettingsRouter()
    @Published var tab: Tab = .general
}

/// Hosts the SwiftUI windows (Settings, Diagnostics, Onboarding) in plain NSWindows.
/// A menu bar app has no main window, so it manages these itself and brings them forward.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    static let shared = WindowManager()

    private var windows: [String: NSWindow] = [:]

    func showSettings(tab: SettingsRouter.Tab? = nil) {
        if let tab = tab { SettingsRouter.shared.tab = tab }
        present(id: "settings", title: "StayPlay Settings", size: NSSize(width: 680, height: 540), resizable: false) {
            SettingsView()
        }
    }

    func showDiagnostics() {
        present(id: "diagnostics", title: "StayPlay Diagnostics", size: NSSize(width: 760, height: 520), resizable: true) {
            DiagnosticsView(standalone: true)
        }
    }

    func showOnboarding() {
        present(id: "onboarding", title: "Welcome to StayPlay", size: NSSize(width: 560, height: 600), resizable: false) {
            OnboardingView()
        }
    }

    func close(_ id: String) {
        windows[id]?.close()
    }

    private func present<Content: View>(id: String, title: String, size: NSSize, resizable: Bool,
                                        @ViewBuilder content: () -> Content) {
        if let existing = windows[id] {
            bringForward(existing)
            return
        }

        let model = AppModel.shared
        let root = content()
            .environmentObject(model)
            .environmentObject(model.configStore)
            .environmentObject(model.permissions)
            .environmentObject(model.chromiumFlags)
            .environmentObject(model.trace)
            .environmentObject(SettingsRouter.shared)

        let hosting = NSHostingController(rootView: root)
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: style,
                              backing: .buffered,
                              defer: false)
        window.contentViewController = hosting
        window.setContentSize(size)
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.identifier = NSUserInterfaceItemIdentifier(id)
        window.collectionBehavior.insert(.moveToActiveSpace)
        if resizable {
            window.minSize = NSSize(width: 560, height: 380)
        }
        window.center()
        windows[id] = window
        bringForward(window)
    }

    private func bringForward(_ window: NSWindow) {
        dismissMenuBarPopover()
        NSApp.activate(ignoringOtherApps: true)
        // The menu bar popover floats above normal windows; stay above it until it is gone.
        window.level = .floating
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak window] in
            window?.level = .normal
        }
    }

    /// Closes the MenuBarExtra popover, so the window that was just opened isn't hidden behind it.
    private func dismissMenuBarPopover() {
        let ours = Set(windows.values.map { ObjectIdentifier($0) })
        for window in NSApp.windows where window is NSPanel && !ours.contains(ObjectIdentifier(window)) {
            if window.isVisible, NSStringFromClass(type(of: window)).contains("MenuBarExtra") {
                window.orderOut(nil)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = window.identifier?.rawValue else { return }
        windows[id] = nil
    }
}
