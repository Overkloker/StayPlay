import Foundation

/// Reads and edits the `browser.enabled_labs_experiments` list in a Chromium "Local State" file.
///
/// Setting `hardware-media-key-handling@2` (option 2, "Disabled") in chrome://flags stops the
/// browser from registering with system Now Playing and from reacting to media keys.
public enum ChromiumLocalState {
    public static let flagName = "hardware-media-key-handling"
    public static let disabledFlag = "hardware-media-key-handling@2"

    public enum FlagState: Equatable {
        /// The flag is set to Disabled: the browser leaves media keys alone.
        case mediaKeysDisabled
        /// The flag isn't set (or is set to Default/Enabled): the browser grabs media keys.
        case browserHandlesMediaKeys
    }

    public enum EditError: Error, Equatable {
        case notAJSONObject
        case browserSectionInvalid
    }

    public static func labs(in root: [String: Any]) -> [String] {
        guard let browser = root["browser"] as? [String: Any] else { return [] }
        return (browser["enabled_labs_experiments"] as? [String]) ?? []
    }

    public static func flagState(in root: [String: Any]) -> FlagState {
        labs(in: root).contains(disabledFlag) ? .mediaKeysDisabled : .browserHandlesMediaKeys
    }

    /// Returns a copy of `root` with the flag set (`disableMediaKeys == true`) or removed.
    /// Every other key and every other lab entry is preserved.
    public static func updating(_ root: [String: Any], disableMediaKeys: Bool) throws -> [String: Any] {
        var root = root
        var browser: [String: Any]
        if let existing = root["browser"] {
            guard let dict = existing as? [String: Any] else { throw EditError.browserSectionInvalid }
            browser = dict
        } else {
            browser = [:]
        }
        var labs = (browser["enabled_labs_experiments"] as? [String]) ?? []
        labs.removeAll { $0.hasPrefix(flagName + "@") || $0 == flagName }
        if disableMediaKeys {
            labs.append(disabledFlag)
        }
        browser["enabled_labs_experiments"] = labs
        root["browser"] = browser
        return root
    }

    public static func parse(_ data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data, options: [])
        guard let root = object as? [String: Any] else { throw EditError.notAJSONObject }
        return root
    }

    public static func serialize(_ root: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: root, options: [])
    }
}
