import Foundation

/// Pure circuit-breaker rules for the media key tap. It decides when the tap is misbehaving
/// badly enough that StayPlay must switch it off (and leave it off until the user says so).
public struct TapSafetyBreaker {
    public enum Event { case tapDisabled, slowCallback }

    /// A callback slower than this counts as "slow".
    public static let slowCallbackThreshold: TimeInterval = 0.15
    /// A callback still running after this long is considered stuck.
    public static let stuckCallbackLimit: TimeInterval = 1.0
    /// The main thread not answering for this long is considered hung.
    public static let mainThreadLimit: TimeInterval = 8.0

    public static let disabledLimit = 3
    public static let disabledWindow: TimeInterval = 30
    public static let slowLimit = 5
    public static let slowWindow: TimeInterval = 10

    private var disabledEvents: [Date] = []
    private var slowEvents: [Date] = []

    public init() {}

    /// Records an event. Returns a human readable reason when the breaker trips.
    public mutating func record(_ event: Event, at now: Date) -> String? {
        switch event {
        case .tapDisabled:
            disabledEvents = (disabledEvents + [now]).filter { now.timeIntervalSince($0) <= Self.disabledWindow }
            if disabledEvents.count >= Self.disabledLimit {
                return "macOS turned the key handler off \(Self.disabledLimit) times in \(Int(Self.disabledWindow)) seconds"
            }
        case .slowCallback:
            slowEvents = (slowEvents + [now]).filter { now.timeIntervalSince($0) <= Self.slowWindow }
            if slowEvents.count >= Self.slowLimit {
                return "the key handler was slow \(Self.slowLimit) times in \(Int(Self.slowWindow)) seconds"
            }
        }
        return nil
    }

    public mutating func reset() {
        disabledEvents.removeAll()
        slowEvents.removeAll()
    }

    public static func isCallbackStuck(elapsed: TimeInterval) -> Bool { elapsed >= stuckCallbackLimit }
    public static func isMainThreadStuck(elapsed: TimeInterval) -> Bool { elapsed >= mainThreadLimit }
}
