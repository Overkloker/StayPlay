import AppKit
import SwiftUI
import StayPlayCore

@main
struct StayPlayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
                .environmentObject(model.configStore)
        } label: {
            MenuBarLabel(active: model.isTapActive, pinned: model.configStore.config.pin != nil)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only, no Dock icon (also when run from `swift run`, without Info.plist).
        NSApp.setActivationPolicy(.accessory)

        let model = AppModel.shared
        model.start()

        if !model.permissions.accessibilityGranted || !model.configStore.config.hasCompletedOnboarding {
            WindowManager.shared.showOnboarding()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// The menu bar icon: the template asset when available, SF Symbols otherwise.
struct MenuBarLabel: View {
    let active: Bool
    let pinned: Bool

    var body: some View {
        Image(nsImage: MenuBarIcon.image(active: active, pinned: pinned))
            .accessibilityLabel(active ? "StayPlay" : "StayPlay — media keys not captured")
    }
}

enum MenuBarIcon {
    static func image(active: Bool, pinned: Bool) -> NSImage {
        if active, let asset = NSImage(named: "MenuBarIcon") {
            asset.isTemplate = true
            asset.size = NSSize(width: 18, height: 18)
            return asset
        }
        let symbol: String
        if !active {
            symbol = "play.slash"
        } else {
            symbol = pinned ? "pin.circle" : "play.circle"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "StayPlay")
            ?? NSImage(systemSymbolName: "play.circle", accessibilityDescription: "StayPlay")
            ?? NSImage(size: NSSize(width: 18, height: 18))
        image.isTemplate = true
        return image
    }
}
