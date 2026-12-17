//
//  FakeCommandRunner.swift
//  NeoLabelTests
//
//  Stands in for CommandRunner so tests never touch real printers.
//

import Foundation
@testable import NeoLabel

/// Answers commands with canned output, keyed by the joined arguments
/// (e.g. "-p Brother_QL_820NWB -l"). When two tools share arguments
/// (`lpstat -v` and `lpinfo -v`), pass `tool:` to answer only that tool.
/// Each key can hold several answers, used in order, so a test can simulate
/// "before write" and "after write". Every call is recorded.
///
/// `@unchecked Sendable` is fine here: each test configures its own instance
/// and calls it one command at a time.
final class FakeCommandRunner: CommandRunning, @unchecked Sendable {
    private var answers: [String: [String]] = [:]
    private var failures: [String: (stderr: String, exitCode: Int32)] = [:]
    private(set) var calls: [[String]] = []
    /// Executable path for each call, same order as `calls`.
    private(set) var executables: [String] = []

    func answer(_ arguments: [String], tool: String? = nil, with outputs: String...) {
        answers[key(arguments, tool: tool), default: []] += outputs
    }

    /// Makes this command exit with an error and the given stderr.
    func fail(_ arguments: [String], tool: String? = nil, stderr: String, exitCode: Int32 = 1) {
        failures[key(arguments, tool: tool)] = (stderr, exitCode)
    }

    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> CommandResult {
        calls.append(arguments)
        executables.append(executable)
        let tool = URL(fileURLWithPath: executable).lastPathComponent

        // A tool specific entry wins over a generic one.
        let specific = key(arguments, tool: tool)
        let generic = key(arguments, tool: nil)

        if let failure = failures[specific] ?? failures[generic] {
            return CommandResult(executable: executable, arguments: arguments, exitCode: failure.exitCode,
                                 stdout: "", stderr: failure.stderr, timedOut: false)
        }

        let usedKey = answers[specific] != nil ? specific : generic
        var queue = answers[usedKey] ?? []
        // The last answer repeats, so tests only list what changes.
        let output = queue.count > 1 ? queue.removeFirst() : (queue.first ?? "")
        answers[usedKey] = queue
        return CommandResult(executable: executable, arguments: arguments, exitCode: 0,
                             stdout: output, stderr: "", timedOut: false)
    }

    private func key(_ arguments: [String], tool: String?) -> String {
        ([tool ?? "*"] + arguments).joined(separator: " ")
    }
}
