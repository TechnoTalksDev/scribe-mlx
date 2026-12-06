import os

/// Loggers by area. Never log transcript text at default level; use `privacy: .private` if you must.
nonisolated enum Log {
    static let app = Logger(subsystem: "local.scribe", category: "app")
    static let audio = Logger(subsystem: "local.scribe", category: "audio")
    static let speech = Logger(subsystem: "local.scribe", category: "speech")
    static let cleanup = Logger(subsystem: "local.scribe", category: "cleanup")
    static let models = Logger(subsystem: "local.scribe", category: "models")
}
