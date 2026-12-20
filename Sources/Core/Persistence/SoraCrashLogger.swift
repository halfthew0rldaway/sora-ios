import Foundation
import UIKit

/// Zero-bloat, 100% offline crash & error logger.
/// Captures uncaught NSExceptions and runtime errors into Application Support so
/// issues away from a computer can be inspected and copied right inside Diagnostics.
enum SoraCrashLogger {
    private static let fileName = "sora_crash_log.txt"
    private static let maxBytes = 32_768
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true

        NSSetUncaughtExceptionHandler { exception in
            let dir = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent("Sora", isDirectory: true)
            guard let dir else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent("sora_crash_log.txt")

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let stamp = formatter.string(from: Date())

            let stack = exception.callStackSymbols.joined(separator: "\n")
            let entry = """
            === CRASH \(stamp) ===
            Exception: \(exception.name.rawValue)
            Reason: \(exception.reason ?? "Unknown")
            iOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
            \(stack)

            """

            let existing = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            let combined = String((entry + existing).prefix(32_768))
            try? combined.write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }

    static func logRuntimeIssue(context: String, message: String) {
        guard let fileURL = logFileURL() else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let stamp = formatter.string(from: Date())
        let entry = "=== LOG \(stamp) [\(context)] ===\n\(message)\n\n"
        let existing = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        let combined = String((entry + existing).prefix(maxBytes))
        try? combined.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func readLog() -> String {
        guard let url = logFileURL(),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return ""
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func clearLog() {
        guard let url = logFileURL() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func logFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("Sora", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(fileName)
    }
}
