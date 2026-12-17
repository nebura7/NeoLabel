//
//  CommandLog.swift
//  NeoLabel
//
//  Records every executed command for the in-app log window and OSLog.
//  LoggingCommandRunner wraps the real runner, so services do not need
//  to know that logging exists.
//

import Foundation
import Observation
import OSLog

/// One log line: either an executed command or a free text note
/// (e.g. the old values before a driver change).
struct CommandLogEntry: Identifiable {
    let id = UUID()
    let date: Date
    let result: CommandResult?
    let note: String?

    /// Plain text block used by "Copy All".
    var text: String {
        let time = date.formatted(date: .omitted, time: .standard)
        guard let result else { return "[\(time)] # \(note ?? "")" }

        var lines = ["[\(time)] $ \(result.commandLine)",
                     "exit code: \(result.exitCode)\(result.timedOut ? " (timed out)" : "")"]
        if !result.stdout.isEmpty { lines.append(result.stdout.trimmingCharacters(in: .newlines)) }
        if !result.stderr.isEmpty { lines.append("stderr: " + result.stderr.trimmingCharacters(in: .newlines)) }
        return lines.joined(separator: "\n")
    }
}

@Observable
final class CommandLog {
    /// Auto refresh adds entries on every app activation; keep memory bounded.
    static let maxEntries = 500

    private(set) var entries: [CommandLogEntry] = []

    @ObservationIgnored
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "NeoLabel", category: "commands")

    func record(_ result: CommandResult) {
        // Output can contain printer URIs (lpstat -v): keep passwords out of the log.
        let result = CommandResult(executable: result.executable, arguments: result.arguments,
                                   exitCode: result.exitCode,
                                   stdout: Redaction.hidingPasswords(result.stdout),
                                   stderr: Redaction.hidingPasswords(result.stderr),
                                   timedOut: result.timedOut)
        append(CommandLogEntry(date: Date(), result: result, note: nil))
        // The command is public so it shows in Console.app. Output stays
        // private there because it can contain serial numbers and IPs.
        logger.info("\(result.commandLine, privacy: .public) -> exit \(result.exitCode) timedOut=\(result.timedOut)")
        if !result.stderr.isEmpty {
            logger.error("stderr: \(result.stderr, privacy: .private)")
        }
    }

    func note(_ text: String) {
        let text = Redaction.hidingPasswords(text)
        append(CommandLogEntry(date: Date(), result: nil, note: text))
        logger.notice("\(text, privacy: .private)")
    }

    var allText: String {
        entries.map(\.text).joined(separator: "\n\n")
    }

    func clear() {
        entries.removeAll()
    }

    private func append(_ entry: CommandLogEntry) {
        entries.append(entry)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }
}

/// Runs commands through another runner and records each result.
nonisolated struct LoggingCommandRunner: CommandRunning {
    let wrapped: CommandRunning
    let log: CommandLog

    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> CommandResult {
        let result = await wrapped.run(executable, arguments, timeout: timeout)
        await log.record(result)
        return result
    }
}
