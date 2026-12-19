import CoreAudio
import Foundation

/// Asks Core Audio which processes are producing sound right now (macOS 14.2+).
/// Browsers play through helper processes whose bundle ids start with the browser's own id.
enum AudioActivityProbe {
    private static let lock = NSLock()
    private static var cached: (date: Date, value: Set<String>?)?

    /// Bundle ids of processes currently outputting audio, or nil when the system can't say.
    /// The answer is reused for two seconds so frequent refreshes don't hammer coreaudiod.
    static func outputtingBundleIDs() -> Set<String>? {
        lock.lock()
        if let hit = cached, Date().timeIntervalSince(hit.date) < 2 {
            lock.unlock()
            return hit.value
        }
        lock.unlock()
        let value = query()
        lock.lock()
        cached = (Date(), value)
        lock.unlock()
        return value
    }

    private static func query() -> Set<String>? {
        guard #available(macOS 14.2, *) else { return nil }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var listAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &listAddress, 0, nil, &size) == noErr else { return nil }
        guard size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &listAddress, 0, nil, &size, &ids) == noErr else { return nil }

        var result = Set<String>()
        for id in ids {
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput,
                                                            mScope: kAudioObjectPropertyScopeGlobal,
                                                            mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(id, &runningAddress, 0, nil, &runningSize, &running) == noErr,
                  running != 0 else { continue }

            var bundle: CFString?
            var bundleSize = UInt32(MemoryLayout<CFString?>.size)
            var bundleAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                           mScope: kAudioObjectPropertyScopeGlobal,
                                                           mElement: kAudioObjectPropertyElementMain)
            let status = withUnsafeMutablePointer(to: &bundle) {
                AudioObjectGetPropertyData(id, &bundleAddress, 0, nil, &bundleSize, $0)
            }
            if status == noErr, let bundle = bundle {
                result.insert(bundle as String)
            }
        }
        return result
    }
}
