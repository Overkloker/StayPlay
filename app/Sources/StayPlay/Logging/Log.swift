import Foundation
import os

/// Unified logging. Filter in Console.app with `subsystem:com.overkloker.stayplay`.
enum Log {
    static let subsystem = "com.overkloker.stayplay"

    static let app = Logger(subsystem: subsystem, category: "App")
    static let tap = Logger(subsystem: subsystem, category: "EventTap")
    static let resolver = Logger(subsystem: subsystem, category: "SourceResolver")
    static let engine = Logger(subsystem: subsystem, category: "PriorityEngine")
    static let controller = Logger(subsystem: subsystem, category: "Controllers")
    static let config = Logger(subsystem: subsystem, category: "Config")
    static let hybrid = Logger(subsystem: subsystem, category: "Hybrid")
}
