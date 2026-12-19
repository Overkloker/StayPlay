import AppKit
import StayPlayCore

/// Holds one controller per supported app.
final class ControllerRegistry {
    private let controllers: [String: PlayerController]

    init(matcherProvider: @escaping () -> VideoSiteMatcher) {
        var map: [String: PlayerController] = [:]
        for controller in [ScriptedAppController.spotify(), ScriptedAppController.appleMusic(), ScriptedAppController.vlc()] {
            map[controller.info.bundleID] = controller
        }
        for info in PlayerCatalog.all where info.kind == .browser {
            map[info.bundleID] = BrowserVideoController(info: info, matcherProvider: matcherProvider)
        }
        controllers = map
    }

    func controller(for bundleID: String) -> PlayerController? {
        controllers[bundleID]
    }

    var all: [PlayerController] {
        PlayerCatalog.all.compactMap { controllers[$0.bundleID] }
    }
}

/// Generic fallback: re-posts a media key to macOS so system Now Playing handles it.
/// Used only when the user enabled "Let macOS handle keys when nothing can be controlled".
/// The posted events carry a marker so StayPlay's own tap lets them through.
enum SystemMediaKeyPoster {
    static func post(_ key: MediaKey) {
        for isDown in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: isDown ? 0xA00 : 0xB00)
            let data1 = MediaKeyDecoder.encode(key: key, isDown: isDown)
            guard let event = NSEvent.otherEvent(with: .systemDefined,
                                                 location: .zero,
                                                 modifierFlags: flags,
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: 0,
                                                 context: nil,
                                                 subtype: Int16(MediaKeyDecoder.auxControlButtonsSubtype),
                                                 data1: data1,
                                                 data2: -1),
                  let cgEvent = event.cgEvent else { continue }
            cgEvent.setIntegerValueField(.eventSourceUserData, value: MediaKeyTap.syntheticEventMarker)
            cgEvent.post(tap: .cghidEventTap)
        }
    }
}
