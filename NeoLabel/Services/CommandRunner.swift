//
//  CommandRunner.swift
//  NeoLabel
//
//  Runs a command line tool and captures its output.
//

import Foundation

/// What one tool run produced.
nonisolated struct CommandResult: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool

    /// Readable form for the command log. Only for display, never executed.
    var commandLine: String {
        Self.displayCommand(executable, arguments)
    }

    /// Joins a command for display. Arguments with characters a shell would
    /// interpret (spaces, ?, &, ...) are put in single quotes, so the line can
    /// be pasted into Terminal as is. Passwords in URIs are shown as •••.
    static func displayCommand(_ executable: String, _ arguments: [String]) -> String {
        Redaction.hidingPasswords(([executable] + arguments).map(quotedIfNeeded).joined(separator: " "))
    }

    private static func quotedIfNeeded(_ argument: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./:=,@%+")
        if !argument.isEmpty && argument.unicodeScalars.allSatisfy(safe.contains) {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Small protocol so tests can inject a fake runner instead of calling CUPS.
nonisolated protocol CommandRunning: Sendable {
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> CommandResult
}

extension CommandRunning {
    /// Most CUPS commands answer quickly; 10 s keeps the UI usable when a printer is offline.
    nonisolated static var defaultTimeout: TimeInterval { 10 }

    nonisolated func run(_ executable: String, _ arguments: [String]) async -> CommandResult {
        await run(executable, arguments, timeout: Self.defaultTimeout)
    }
}

/// The real runner. Arguments are passed as an array straight to the process,
/// never through a shell, so a queue or option name cannot inject commands.
nonisolated struct CommandRunner: CommandRunning {
    /// Seconds between SIGTERM and SIGKILL after a timeout.
    static let killGracePeriod: TimeInterval = 2

    /// An offline network printer can make CUPS tools hang, so every run has a
    /// timeout. Callers pass a longer one for slow tools such as `lpinfo -v`.
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> CommandResult {
        // Process waits block a thread, so run on a background queue and
        // resume the async caller when done. The main thread never waits.
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runBlocking(executable, arguments, timeout: timeout))
            }
        }
    }

    private func runBlocking(_ executable: String, _ arguments: [String], timeout: TimeInterval) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        // Force English output. lpstat follows the system language otherwise
        // (localized text instead of "is idle"), which would break the parsers.
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "C"
        environment["LANG"] = "C"
        process.environment = environment

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return CommandResult(executable: executable, arguments: arguments, exitCode: -1,
                                 stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        // Kill the tool if it is still running after the timeout. The flag
        // records that the runner stopped it, so a crash is not reported as a timeout.
        // A tool that ignores SIGTERM gets SIGKILL after a short grace period,
        // so a run can never block forever.
        let killedByTimeout = LockedValue(false)
        let pid = process.processIdentifier
        let killer = DispatchWorkItem {
            guard process.isRunning else { return }
            killedByTimeout.set(true)
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.killGracePeriod) {
                if process.isRunning { kill(pid, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        // Read both pipes at the same time. Reading one to the end first would
        // hang if the tool fills the other pipe (about 64 KB) and blocks.
        let stderrData = LockedValue(Data())
        let stderrDone = DispatchGroup()
        stderrDone.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stderrData.set(stderrPipe.fileHandleForReading.readDataToEndOfFile())
            stderrDone.leave()
        }
        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        stderrDone.wait()
        process.waitUntilExit()
        killer.cancel()

        return CommandResult(executable: executable,
                             arguments: arguments,
                             exitCode: process.terminationStatus,
                             stdout: String(decoding: stdoutData, as: UTF8.self),
                             stderr: String(decoding: stderrData.get(), as: UTF8.self),
                             timedOut: killedByTimeout.get())
    }
}

/// A value shared between threads, protected by a lock.
nonisolated private final class LockedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func get() -> Value { lock.withLock { value } }
    func set(_ newValue: Value) { lock.withLock { value = newValue } }
}
