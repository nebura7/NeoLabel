//
//  PrinterService.swift
//  NeoLabel
//
//  The workflows the app needs: load printers, load settings, and the
//  core loop "validate -> write -> read back -> compare".
//  The ViewModel only talks to this service, never to CUPSService directly.
//

import Foundation

struct PrinterService {
    static let managedByMacOSHint = "Found on the network and managed by macOS, not installed on this Mac."

    let cups: CUPSService
    /// Optional, for notes such as old values before a driver change. Nil in tests.
    var log: CommandLog? = nil

    // MARK: - Load

    /// Combines the four lpstat calls into one list of printers.
    func loadPrinters() async throws -> [Printer] {
        let names = try await cups.queueNames()
        let networkPrinters = try await cups.networkPrinters()
        let statuses = try await cups.queueStatuses()
        let uris = try await cups.deviceURIs()
        let defaultQueue = try await cups.defaultQueue()

        var printers: [Printer] = []
        for name in names {
            let status = statuses[name]
            if let address = networkPrinters[name] {
                // Already installed as a permanent printer with this address: list it once.
                guard !uris.values.contains(address) else { continue }
                printers.append(Self.networkPrinter(name: name, address: address, status: status?.status,
                                                    isDefault: name == defaultQueue))
                continue
            }
            // Model name and errors are extras: if lpoptions fails for one queue,
            // the list shows the queue name and lpstat's status (the failed command is in the log).
            let attributes = (try? await cups.attributes(for: name)) ?? [:]
            let problem = PrinterAlert.alerts(fromStateReasons: attributes["printer-state-reasons"])
                .first { $0.severity == .error }?.title
            printers.append(Printer(queueName: name,
                                    status: status?.status ?? .unknown,
                                    statusDetail: status?.detail ?? "Not reported by lpstat -p.",
                                    deviceURI: uris[name],
                                    isDefault: name == defaultQueue,
                                    makeAndModel: attributes["printer-make-and-model"],
                                    iconPath: cups.iconPath(for: name),
                                    problem: problem))
        }
        return printers
    }

    /// A printer macOS found on the network. Its temporary queue comes and goes
    /// (and with it lpstat's status and URI), so the list shows the stable network
    /// address and "On the network", unless it is printing or stopped right now.
    /// No lpoptions call: asking CUPS about it would create the temporary queue.
    static func networkPrinter(name: String, address: String, status: PrinterStatus?,
                               isDefault: Bool) -> Printer {
        var shownStatus = PrinterStatus.onNetwork
        if let status, status == .printing || status == .disabled { shownStatus = status }
        return Printer(queueName: name, status: shownStatus, statusDetail: managedByMacOSHint,
                       deviceURI: address, isDefault: isDefault,
                       makeAndModel: LPAdmin.deviceName(for: address), isManagedByMacOS: true)
    }

    /// Remove and change make no sense for a printer macOS manages: it comes back.
    private func refuseIfManagedByMacOS(_ name: String) async throws {
        if try await cups.networkPrinters()[name] != nil {
            throw CUPSError.invalidInput("\(name) is managed by macOS. It is not installed on this Mac, "
                                         + "so it cannot be removed or changed. Install it as a permanent printer instead.")
        }
    }

    /// Options from `lpoptions -l`, with readable choice names from the PPD.
    func loadSettings(queue: String) async throws -> [PrinterSetting] {
        let labels = cups.choiceLabels(for: queue)
        return try await cups.settings(for: queue).map { setting in
            var setting = setting
            setting.choiceLabels = labels[setting.key] ?? [:]
            return setting
        }
    }

    /// Driver name (`printer-make-and-model`) for the overview and the change window.
    /// Nil if CUPS reports none; throws if lpoptions fails.
    func loadDriver(queue: String) async throws -> String? {
        try await cups.attributes(for: queue)["printer-make-and-model"]
    }

    // MARK: - Change and verify

    /// The core loop of the app: check input, write it, read it back.
    func changeSetting(queue: String, key: String, value: String) async throws -> VerificationResult {
        // Validate the queue first, so an unknown name never reaches a tool.
        try Self.validateQueue(queue, existingQueues: try await cups.queueNames())
        try Self.validateSetting(key: key, value: value, queue: queue,
                                 settings: try await cups.settings(for: queue))

        try await cups.setOption(queue: queue, key: key, value: value)
        return try await verifySetting(queue: queue, key: key, expected: value)
    }

    /// Reads the option again and compares it with the requested value.
    func verifySetting(queue: String, key: String, expected: String) async throws -> VerificationResult {
        let settings = try await cups.settings(for: queue)
        let actual = settings.first { $0.key == key }?.currentValue
        return Self.compare(expected: expected, actual: actual)
    }

    /// Sets the user's default printer, then checks `lpstat -d`.
    func makeDefault(queue: String) async throws -> VerificationResult {
        try Self.validateQueue(queue, existingQueues: try await cups.queueNames())
        try await cups.setDefault(queue: queue)
        let actual = try await cups.defaultQueue()
        return Self.compare(expected: queue, actual: actual)
    }

    // MARK: - Test print

    /// Prints a small PDF with the current media size. Returns lp's answer
    /// (e.g. "request id is Q-12 (1 file(s))") for the UI.
    func printTestLabel(queue: String) async throws -> String {
        try Self.validateQueue(queue, existingQueues: try await cups.queueNames())

        // Use the PageSize the printer currently reports, but only if it is a
        // normal choice (not a custom size), so the lp argument is always valid.
        var media: String?
        if let pageSetting = try await cups.settings(for: queue).first(where: { $0.key == "PageSize" }),
           let current = pageSetting.currentValue,
           pageSetting.choices.contains(current) {
            media = current
        }

        let lines = ["NeoLabel test",
                     queue,
                     "Media: \(media ?? "printer default")",
                     Date().formatted(date: .numeric, time: .standard)]
        let pdf = TestLabelRenderer.makePDF(lines: lines, pageSize: TestLabelRenderer.pageSize(forMedia: media))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("NeoLabel-test-label.pdf")
        try pdf.write(to: file)

        // fit-to-page scales the PDF to the printable area if sizes differ slightly.
        var options = ["fit-to-page": ""]
        if let media { options["PageSize"] = media }
        return try await cups.printFile(file, queue: queue, options: options)
    }

    // MARK: - Add and change queues (lpadmin, system level)

    func discoverDevices() async throws -> [DiscoveredDevice] {
        try await cups.discoverDevices()
    }

    func availableDrivers() async throws -> [DriverModel] {
        try await cups.availableDrivers()
    }

    /// Validates everything, runs `lpadmin -p -E -v -m`, then reads the queue back.
    func addPrinter(name: String, uri: String, model: String) async throws -> QueueCheck {
        try LPAdmin.validateName(name, existingQueues: try await cups.queueNames())
        try LPAdmin.validateURI(uri)
        // Fresh lpinfo -m, so the model is always one CUPS really offers.
        let drivers = try await cups.availableDrivers()
        try LPAdmin.validateModel(model, available: drivers)
        try LPAdmin.validateDriver(model: model, uri: uri)

        try await cups.runLPAdmin(LPAdmin.addArguments(name: name, uri: uri, model: model))
        return await checkQueue(name: name, expectedURI: uri,
                                expectedDriver: Self.expectedDriver(for: model, in: drivers))
    }

    /// Changes the connection and/or the driver of an existing queue.
    /// Nil means "keep as is". The old values go to the command log first,
    /// because a driver change cannot be rolled back reliably.
    func changeQueue(name: String, uri: String?, model: String?) async throws -> QueueCheck {
        try Self.validateQueue(name, existingQueues: try await cups.queueNames())
        try await refuseIfManagedByMacOS(name)
        guard uri != nil || model != nil else { throw CUPSError.invalidInput("Nothing to change.") }
        if let uri { try LPAdmin.validateURI(uri) }
        let oldURI = try await cups.deviceURIs()[name]

        // lpinfo -m is slow (up to 30 s), so only ask for it when the driver changes.
        var uri = uri
        var expectedDriver: String?
        if let model {
            let drivers = try await cups.availableDrivers()
            try LPAdmin.validateModel(model, available: drivers)
            // Without -v, `lpadmin -m everywhere` fails with "Unable to copy PPD file".
            if model == DriverModel.everywhere.name, uri == nil { uri = oldURI }
            try LPAdmin.validateDriver(model: model, uri: uri ?? "")
            expectedDriver = Self.expectedDriver(for: model, in: drivers)
        }

        let oldDriver = try await cups.attributes(for: name)["printer-make-and-model"]
        log?.note("Before changing \(name): device-uri=\(oldURI ?? "unknown") printer-make-and-model=\(oldDriver ?? "unknown")")

        try await cups.runLPAdmin(LPAdmin.changeArguments(name: name, uri: uri, model: model))
        return await checkQueue(name: name, expectedURI: uri, expectedDriver: expectedDriver)
    }

    /// Deletes a queue with `lpadmin -x`, then checks with `lpstat -e` that it is gone.
    /// The old connection and driver go to the command log first, so the queue
    /// can be added again by hand with the same values.
    func removePrinter(name: String) async throws {
        try Self.validateQueue(name, existingQueues: try await cups.queueNames())
        try await refuseIfManagedByMacOS(name)
        let oldURI = try? await cups.deviceURIs()[name]
        let oldDriver = try? await cups.attributes(for: name)["printer-make-and-model"]
        log?.note("Before removing \(name): device-uri=\(oldURI ?? "unknown") "
                  + "printer-make-and-model=\(oldDriver ?? "unknown")")

        try await cups.runLPAdmin(LPAdmin.removeArguments(name: name))
        guard try await !cups.queueNames().contains(name) else {
            throw CUPSError.invalidInput("lpadmin finished, but CUPS still lists \(name).")
        }
    }

    // MARK: - Diagnostics

    /// Alerts from `printer-state-reasons` and whether the queue takes jobs,
    /// both from one `lpoptions -p` call.
    func printerHealth(queue: String) async throws -> (alerts: [PrinterAlert], acceptingJobs: Bool) {
        let attributes = try await cups.attributes(for: queue)
        return (PrinterAlert.alerts(fromStateReasons: attributes["printer-state-reasons"]),
                attributes["printer-is-accepting-jobs"] != "false")
    }

    func jobs(queue: String) async throws -> [PrintJob] {
        try await cups.jobs(for: queue)
    }

    /// `cancel -a`, then reads the job list again. Returns the jobs that are
    /// still there (empty when it worked).
    func cancelAllJobs(queue: String) async throws -> [PrintJob] {
        try Self.validateQueue(queue, existingQueues: try await cups.queueNames())
        try await cups.cancelAllJobs(queue: queue)
        return try await cups.jobs(for: queue)
    }

    /// `cupsenable` + `cupsaccept`, then checks with lpstat that the queue is
    /// no longer disabled. Returns the status CUPS now reports.
    func resumePrinter(queue: String) async throws -> PrinterStatus {
        try Self.validateQueue(queue, existingQueues: try await cups.queueNames())
        try await cups.resume(queue: queue)
        return try await cups.queueStatuses()[queue]?.status ?? .unknown
    }

    /// Last lines of the CUPS error log; with `queue`, only lines about it.
    func cupsLog(queue: String?, limit: Int = 500) throws -> [String] {
        CUPSParser.logLines(from: try cups.errorLog(), queue: queue, limit: limit).map(Redaction.hidingPasswords)
    }

    /// Everything for the Technical mode. Never throws: a failed command
    /// becomes a section with its error, so the other sections still show.
    func technicalReport(queue: String) async -> [TechnicalSection] {
        var sections: [TechnicalSection] = []
        for command in CUPSService.technicalCommands(queue: queue) {
            let line = CommandResult.displayCommand(command.executable, command.arguments)
            do {
                let output = Redaction.hidingPasswords(
                    try await cups.rawOutput(command.executable, command.arguments, queue: queue))
                sections.append(TechnicalSection(title: command.title, command: line,
                                                 output: output.isEmpty ? "(no output)" : output, failed: false))
            } catch {
                sections.append(TechnicalSection(title: command.title, command: line,
                                                 output: error.localizedDescription, failed: true))
            }
        }
        let files = ["PPD file (driver description): \(cups.ppdPath(for: queue) ?? "none")",
                     "Printer picture: \(cups.iconPath(for: queue) ?? "none")",
                     "CUPS error log: \(cups.errorLogPath ?? "not read")"]
        sections.append(TechnicalSection(title: "Files", command: "", output: files.joined(separator: "\n"), failed: false))
        return sections
    }

    /// For a PPD driver, the make-and-model CUPS should report is known. IPP
    /// Everywhere takes the name from the printer, so nothing is expected.
    static func expectedDriver(for model: String, in drivers: [DriverModel]) -> String? {
        guard model != DriverModel.everywhere.name else { return nil }
        return drivers.first { $0.name == model }?.makeAndModel
    }

    /// Reads a queue back with lpstat -e, lpstat -v, lpoptions -l and lpoptions.
    /// Never throws: every failed check becomes a readable problem line.
    func checkQueue(name: String, expectedURI: String?, expectedDriver: String?) async -> QueueCheck {
        var check = QueueCheck()
        do {
            guard try await cups.queueNames().contains(name) else {
                check.problems.append("lpstat -e does not list \(name).")
                return check
            }
            if let expectedURI {
                let actualURI = try await cups.deviceURIs()[name]
                if actualURI != expectedURI {
                    check.problems.append("lpstat -v reports \(actualURI ?? "no URI"), expected \(expectedURI).")
                }
            }
            let settings = try await cups.settings(for: name)
            if settings.isEmpty {
                check.problems.append("lpoptions -l returned no options that could be parsed.")
            } else {
                check.notes.append("\(settings.count) options readable.")
            }
            let driver = try await cups.attributes(for: name)["printer-make-and-model"]
            check.notes.append("Driver reported: \(driver ?? "none")")
            if let expectedDriver, driver != expectedDriver {
                check.problems.append("Driver reports \(driver ?? "none"), expected \(expectedDriver).")
            }
        } catch {
            check.problems.append(error.localizedDescription)
        }
        return check
    }

    // MARK: - Validation (pure, tested directly)

    static func validateQueue(_ queue: String, existingQueues: [String]) throws {
        guard existingQueues.contains(queue) else { throw CUPSError.unknownQueue(queue) }
    }

    /// Only values the driver itself offered are allowed. This also blocks
    /// argument injection such as a value starting with "-".
    static func validateSetting(key: String, value: String, queue: String,
                                settings: [PrinterSetting]) throws {
        guard let setting = settings.first(where: { $0.key == key }) else {
            throw CUPSError.unknownOption(queue: queue, key: key)
        }
        guard setting.choices.contains(value) else {
            throw CUPSError.invalidValue(key: key, value: value)
        }
    }

    static func compare(expected: String, actual: String?) -> VerificationResult {
        if actual == expected { return .verified(value: expected) }
        return .mismatch(expected: expected, actual: actual ?? "no value")
    }
}
