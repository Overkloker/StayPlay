import Foundation

/// Hardware media keys, using the `NX_KEYTYPE_*` values from `<IOKit/hidsystem/ev_keymap.h>`.
public enum MediaKey: Int, Codable, CaseIterable, Hashable, Identifiable {
    case playPause = 16     // NX_KEYTYPE_PLAY
    case next = 17          // NX_KEYTYPE_NEXT
    case previous = 18      // NX_KEYTYPE_PREVIOUS
    case fastForward = 19   // NX_KEYTYPE_FAST
    case rewind = 20        // NX_KEYTYPE_REWIND

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .playPause: return "Play / Pause"
        case .next: return "Next"
        case .previous: return "Previous"
        case .fastForward: return "Fast Forward"
        case .rewind: return "Rewind"
        }
    }

    public var symbolName: String {
        switch self {
        case .playPause: return "playpause.fill"
        case .next: return "forward.end.fill"
        case .previous: return "backward.end.fill"
        case .fastForward: return "forward.fill"
        case .rewind: return "backward.fill"
        }
    }

    /// Short glyph used in trace lines.
    public var glyph: String {
        switch self {
        case .playPause: return "⏯"
        case .next: return "⏭"
        case .previous: return "⏮"
        case .fastForward: return "⏩"
        case .rewind: return "⏪"
        }
    }
}

/// A decoded media key event.
public struct MediaKeyEvent: Equatable {
    public let key: MediaKey
    public let isDown: Bool
    public let isRepeat: Bool

    public init(key: MediaKey, isDown: Bool, isRepeat: Bool) {
        self.key = key
        self.isDown = isDown
        self.isRepeat = isRepeat
    }
}

/// Decodes `NSSystemDefined` (type 14) events with subtype 8 (`NX_SUBTYPE_AUX_CONTROL_BUTTONS`).
///
/// Layout of `data1`:
/// ```
///   bits 16...31  key code   (NX_KEYTYPE_*)
///   bits  8...15  key state  (0xA = down, 0xB = up)
///   bit   0       repeat flag
/// ```
public enum MediaKeyDecoder {
    /// `NX_SYSDEFINED`, also `NSEvent.EventType.systemDefined`.
    public static let systemDefinedEventType: UInt32 = 14
    /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS`.
    public static let auxControlButtonsSubtype: Int = 8

    public static let keyDownState = 0xA
    public static let keyUpState = 0xB

    @inline(__always)
    public static func keyCode(fromData1 data1: Int) -> Int {
        (data1 & 0xFFFF_0000) >> 16
    }

    @inline(__always)
    public static func keyFlags(fromData1 data1: Int) -> Int {
        data1 & 0xFFFF
    }

    @inline(__always)
    public static func keyState(fromData1 data1: Int) -> Int {
        (keyFlags(fromData1: data1) & 0xFF00) >> 8
    }

    /// Returns a decoded media key event, or `nil` when the event is not one of the
    /// keys StayPlay understands (volume, brightness, etc. are left alone).
    public static func decode(subtype: Int, data1: Int) -> MediaKeyEvent? {
        guard subtype == auxControlButtonsSubtype else { return nil }
        guard let key = MediaKey(rawValue: keyCode(fromData1: data1)) else { return nil }
        let state = keyState(fromData1: data1)
        guard state == keyDownState || state == keyUpState else { return nil }
        let isRepeat = (keyFlags(fromData1: data1) & 0x1) == 0x1
        return MediaKeyEvent(key: key, isDown: state == keyDownState, isRepeat: isRepeat)
    }

    /// Builds `data1` for a synthetic media key event.
    public static func encode(key: MediaKey, isDown: Bool) -> Int {
        (key.rawValue << 16) | ((isDown ? keyDownState : keyUpState) << 8)
    }
}
