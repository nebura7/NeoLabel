//
//  CUPSService.swift
//  NeoLabel
//
//  One function per CUPS command. Runs the tool, checks the exit code and
//  hands the text to CUPSParser. Does not validate input: that is the job
//  of PrinterService, which calls this.
//

import Foundation

nonisolated enum CUPSError: LocalizedError, Equatable {
    case commandFailed(command: String, exitCode: Int32, message: String)
    case timedOut(command: String, seconds: Int)
    case notAuthorized(command: String)
    /// lpadmin failed: a plain explanation, lpadmin's own text (without the
    /// deprecation warning) and the command, so nothing is hidden.
    case lpadminFailed(command: String, exitCode: Int32, explanation: String, details: String)
    case unknownQueue(String)
    case unknownOption(queue: String, key: String)
    case invalidValue(key: String, value: String)
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .commandFailed(let command, let exitCode, let message):
            "Command failed (exit code \(exitCode)): \(command)\n\(message)"
        case .timedOut(let command, let seconds):
            "No answer within \(seconds) seconds, the printer may be offline: \(command)"
        case .notAuthorized(let command):
            "Not authorized to change the system printer queue. Run this in Terminal as an admin user:\n\(command)"
        case .lpadminFailed(let command, let exitCode, let explanation, let details):
            "\(explanation)\nlpadmin: \(details.isEmpty ? "no message" : details)\nCommand (exit code \(exitCode)): \(command)"
        case .unknownQueue(let queue):
            "Printer queue \"\(queue)\" does not exist."
        case .unknownOption(let queue, let key):
            "Printer \"\(queue)\" has no option \"\(key)\"."
        case .invalidValue(let key, let value):
            "\"\(value)\" is not an allowed value for \(key)."
        case .invalidInput(let message):
            message
        }
    }
}

struct CUPSService {
    // Absolute paths so a changed PATH cannot swap the tools. Plain constants,
    // so nonisolated: tests and other actors may read them.
    nonisolated static let lpstatPath = "/usr/bin/lpstat"
    nonisolated static let lpoptionsPath = "/usr/bin/lpoptions"
    nonisolated static let lpPath = "/usr/bin/lp"
    nonisolated static let lpinfoPath = "/usr/sbin/lpinfo"
    nonisolated static let cancelPath = "/usr/bin/cancel"
    nonisolated static let cupsenablePath = "/usr/sbin/cupsenable"
    nonisolated static let cupsacceptPath = "/usr/sbin/cupsaccept"
    nonisolated static let cupsctlPath = "/usr/sbin/cupsctl"
    /// CUPS error log (`ErrorLog` in cups-files.conf). World readable on macOS.
    nonisolated static let systemErrorLogPath = "/private/var/log/cups/error_log"

    /// For lpinfo: device discovery (`-v`) waits for network backends, about 14 s
    /// in testing; listing all drivers (`-m`) can also take several seconds.
    static let slowTimeout: TimeInterval = 30

    let runner: CommandRunning
    /// Folder with the queues' PPD files, for readable choice names. Nil reads
    /// nothing; the app passes `systemPPDDirectory`, tests leave it nil so they
    /// never depend on the printers installed on the build machine.
    var ppdDirectory: String? = nil
    /// The CUPS error log. Nil reads nothing (tests); the app passes `systemErrorLogPath`.
    var errorLogPath: String? = nil

    // MARK: - Read

    func queueNames() async throws -> [String] {
        CUPSParser.queueNames(from: try await run(Self.lpstatPath, ["-e"]))
    }

    /// Printers macOS found on the network but nobody installed: name -> address.
    func networkPrinters() async throws -> [String: String] {
        CUPSParser.networkPrinters(from: try await run(Self.lpstatPath, ["-l", "-e"]))
    }

    func queueStatuses() async throws -> [String: QueueStatus] {
        CUPSParser.queueStatuses(from: try await run(Self.lpstatPath, ["-p"]))
    }

    func deviceURIs() async throws -> [String: String] {
        CUPSParser.deviceURIs(from: try await run(Self.lpstatPath, ["-v"]))
    }

    func defaultQueue() async throws -> String? {
        CUPSParser.defaultQueue(from: try await run(Self.lpstatPath, ["-d"]))
    }

    func settings(for queue: String) async throws -> [PrinterSetting] {
        CUPSParser.settings(from: try await run(Self.lpoptionsPath, ["-p", queue, "-l"]))
    }

    /// Queue attributes such as printer-make-and-model (the driver name).
    func attributes(for queue: String) async throws -> [String: String] {
        CUPSParser.attributes(from: try await run(Self.lpoptionsPath, ["-p", queue]))
    }

    /// Where CUPS keeps the PPD of each queue. World readable on macOS.
    static let systemPPDDirectory = "/private/etc/cups/ppd"

    /// Readable choice names from the queue's PPD file (a file, not a command).
    /// Empty if the queue has no PPD, e.g. a temporary network queue: the app
    /// then shows the raw values, so this is not an error.
    func choiceLabels(for queue: String) -> [String: [String: String]] {
        ppdText(for: queue).map(CUPSParser.choiceLabels(fromPPD:)) ?? [:]
    }

    /// The printer picture the driver names in its PPD (`*APPrinterIconPath`), the
    /// same one System Settings shows. Nil if there is none or the file is missing.
    func iconPath(for queue: String) -> String? {
        guard let path = ppdText(for: queue).flatMap(CUPSParser.iconPath(fromPPD:)),
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    private func ppdText(for queue: String) -> String? {
        // Queue names come from lpstat and never contain "/", but never build a path from one that does.
        guard let ppdDirectory, !queue.contains("/"),
              let data = FileManager.default.contents(atPath: "\(ppdDirectory)/\(queue).ppd") else { return nil }
        // PPDs are usually ASCII or UTF-8; Latin-1 is the fallback that always decodes.
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    // MARK: - Diagnostics (read)

    /// `lpstat -o <queue>`: jobs waiting or printing.
    func jobs(for queue: String) async throws -> [PrintJob] {
        CUPSParser.jobs(from: try await run(Self.lpstatPath, ["-o", queue]))
    }

    /// The read-only commands the Technical mode shows, exactly as they run.
    /// `lpoptions` and `cupsctl` change settings with other arguments, so only
    /// these shapes are allowed.
    static func technicalCommands(queue: String) -> [(title: String, executable: String, arguments: [String])] {
        [("Printer attributes", lpoptionsPath, ["-p", queue]),
         ("Driver options, raw", lpoptionsPath, ["-p", queue, "-l"]),
         ("Printer status", lpstatPath, ["-l", "-p", queue]),
         ("Print jobs", lpstatPath, ["-o", queue]),
         ("CUPS server settings", cupsctlPath, [])]
    }

    /// Raw text of one of `technicalCommands`. Anything else is refused.
    func rawOutput(_ executable: String, _ arguments: [String], queue: String) async throws -> String {
        guard Self.technicalCommands(queue: queue).contains(where: { $0.executable == executable && $0.arguments == arguments }) else {
            throw CUPSError.invalidInput("Not a read-only command: \(executable)")
        }
        return try await run(executable, arguments)
    }

    /// The CUPS error log as text. Throws if it cannot be read.
    func errorLog() throws -> String {
        guard let errorLogPath else { return "" }
        guard let data = FileManager.default.contents(atPath: errorLogPath) else {
            throw CUPSError.invalidInput("Could not read \(errorLogPath).")
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// Path of the queue's PPD, if it exists (for the Technical mode).
    func ppdPath(for queue: String) -> String? {
        guard let ppdDirectory, !queue.contains("/") else { return nil }
        let path = "\(ppdDirectory)/\(queue).ppd"
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    // MARK: - Diagnostics (write)

    /// `cancel -a <queue>`: removes all jobs of the queue.
    func cancelAllJobs(queue: String) async throws {
        _ = try await run(Self.cancelPath, ["-a", queue])
    }

    /// `cupsenable <queue>` then `cupsaccept <queue>`: the queue prints and takes jobs again.
    func resume(queue: String) async throws {
        _ = try await run(Self.cupsenablePath, [queue])
        _ = try await run(Self.cupsacceptPath, [queue])
    }

    /// `lpinfo -v`: USB and network devices CUPS can see right now.
    func discoverDevices() async throws -> [DiscoveredDevice] {
        CUPSParser.devices(from: try await run(Self.lpinfoPath, ["-v"], timeout: Self.slowTimeout))
    }

    /// `lpinfo -l -m`: all installed drivers. Read once and filtered in memory.
    func availableDrivers() async throws -> [DriverModel] {
        CUPSParser.drivers(from: try await run(Self.lpinfoPath, ["-l", "-m"], timeout: Self.slowTimeout))
    }

    // MARK: - Write (user level, stored in ~/.cups/lpoptions, no admin rights)

    func setOption(queue: String, key: String, value: String) async throws {
        _ = try await run(Self.lpoptionsPath, ["-p", queue, "-o", "\(key)=\(value)"])
    }

    func setDefault(queue: String) async throws {
        _ = try await run(Self.lpoptionsPath, ["-d", queue])
    }

    // MARK: - Write (system level, needs admin rights)

    /// IPP Everywhere asks the printer for its capabilities. For an address
    /// that does not answer, lpadmin can take about a minute to give up.
    static let lpadminTimeout: TimeInterval = 90

    /// Runs lpadmin with arguments built by `LPAdmin`. The exit code decides;
    /// the deprecation warning on stderr is ignored, other text is explained.
    func runLPAdmin(_ arguments: [String]) async throws {
        do {
            _ = try await run(LPAdmin.path, arguments, timeout: Self.lpadminTimeout)
        } catch CUPSError.commandFailed(let command, let exitCode, let message) {
            throw CUPSError.lpadminFailed(command: command, exitCode: exitCode,
                                          explanation: LPAdmin.explanation(for: message),
                                          details: LPAdmin.cleanedOutput(message))
        }
    }

    // MARK: - Print

    /// Sends a file to a queue. Returns lp's answer, e.g. "request id is Q-12 (1 file(s))".
    func printFile(_ file: URL, queue: String, options: [String: String]) async throws -> String {
        var arguments = ["-d", queue]
        for (key, value) in options.sorted(by: { $0.key < $1.key }) {
            arguments += ["-o", value.isEmpty ? key : "\(key)=\(value)"]
        }
        arguments.append(file.path)
        return try await run(Self.lpPath, arguments).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helper

    /// Runs a tool and turns timeouts and non-zero exit codes into errors.
    private func run(_ executable: String, _ arguments: [String],
                     timeout: TimeInterval = CommandRunner.defaultTimeout) async throws -> String {
        let result = await runner.run(executable, arguments, timeout: timeout)
        if result.timedOut {
            throw CUPSError.timedOut(command: result.commandLine, seconds: Int(timeout))
        }
        if result.exitCode != 0 {
            // lpadmin as a non-admin user: give the exact command to run in Terminal.
            if Self.isAuthorizationError(result.stderr + result.stdout) {
                throw CUPSError.notAuthorized(command: result.commandLine)
            }
            // lpstat reports "No destinations added." with an error code when
            // no printer exists. The app treats that as an empty list, not an error.
            // Only lpstat: for any other tool this text stays an error.
            if executable == Self.lpstatPath && result.stderr.contains("No destinations added") {
                return ""
            }
            let message = Redaction.hidingPasswords(result.stderr.isEmpty ? result.stdout : result.stderr)
            throw CUPSError.commandFailed(command: result.commandLine,
                                          exitCode: result.exitCode,
                                          message: message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.stdout
    }

    static func isAuthorizationError(_ message: String) -> Bool {
        let text = message.lowercased()
        return ["forbidden", "unauthorized", "not authorized", "not allowed"].contains { text.contains($0) }
    }
}
