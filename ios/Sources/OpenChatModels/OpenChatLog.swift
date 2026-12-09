import Foundation
#if canImport(OSLog)
import OSLog
#endif

/// Thin wrapper over `OSLog` so every module logs technical diagnostics the same way.
///
/// Diagnostics (HTTP status codes, URLs, raw payloads, Swift error descriptions) belong here,
/// never in user-facing copy.
public struct OpenChatLog: Sendable {
    public static let subsystem = "OpenChatUI"

    public let category: String

    public init(category: String) {
        self.category = category
    }

    public func debug(_ message: String) {
        #if canImport(OSLog)
        Logger(subsystem: Self.subsystem, category: category).debug("\(message, privacy: .private)")
        #endif
    }

    public func info(_ message: String) {
        #if canImport(OSLog)
        Logger(subsystem: Self.subsystem, category: category).info("\(message, privacy: .private)")
        #endif
    }

    public func error(_ message: String) {
        #if canImport(OSLog)
        Logger(subsystem: Self.subsystem, category: category).error("\(message, privacy: .private)")
        #endif
    }
}
