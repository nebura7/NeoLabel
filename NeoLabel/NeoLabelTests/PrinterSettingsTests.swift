//
//  PrinterSettingsTests.swift
//  NeoLabelTests
//
//  Validation, verify-after-write and ViewModel tests with a FakeCommandRunner.
//

import Foundation
import Testing
@testable import NeoLabel

// PrinterService and the ViewModel live on the main actor (project default).
@MainActor
struct PrinterSettingsTests {
    let queue = "Brother_QL_820NWB"
    let fake = FakeCommandRunner()

    var service: PrinterService { PrinterService(cups: CUPSService(runner: fake)) }

    init() {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-l", "-e"], with: Fixtures.lpstatLE)
        fake.answer(["-p"], with: Fixtures.lpstatP)
        fake.answer(["-v"], with: Fixtures.lpstatV)
        fake.answer(["-d"], with: Fixtures.lpstatD)
    }

    // MARK: - Validation

    @Test func rejectsUnknownQueue() async {
        await #expect(throws: CUPSError.unknownQueue("NoSuchPrinter")) {
            try await service.changeSetting(queue: "NoSuchPrinter", key: "PageSize", value: "29x90mm")
        }
        // Nothing may be written for an unknown queue.
        #expect(!fake.calls.contains { $0.contains("-o") })
    }

    @Test func rejectsUnknownKey() async {
        fake.answer(["-p", queue, "-l"], with: Fixtures.brotherAirPrintOptions)
        await #expect(throws: CUPSError.unknownOption(queue: queue, key: "Foo")) {
            try await service.changeSetting(queue: queue, key: "Foo", value: "Bar")
        }
    }

    @Test func rejectsValueNotInChoices() async {
        fake.answer(["-p", queue, "-l"], with: Fixtures.brotherAirPrintOptions)
        // Draft exists for the official driver, but not for this AirPrint queue.
        await #expect(throws: CUPSError.invalidValue(key: "cupsPrintQuality", value: "Draft")) {
            try await service.changeSetting(queue: queue, key: "cupsPrintQuality", value: "Draft")
        }
    }

    @Test func rejectsInjectionAndCustomSize() {
        let settings = CUPSParser.settings(from: Fixtures.brotherOfficialOptions)
        #expect(throws: CUPSError.self) {
            try PrinterService.validateSetting(key: "PageSize", value: "-o evil", queue: queue, settings: settings)
        }
        #expect(throws: CUPSError.self) {
            try PrinterService.validateSetting(key: "PageSize", value: "Custom.WIDTHxHEIGHT", queue: queue, settings: settings)
        }
    }

    // MARK: - Verify after write

    @Test func verifiesWhenPrinterReportsNewValue() async throws {
        // Before the write Normal is current, after it High.
        fake.answer(["-p", queue, "-l"], with: Fixtures.brotherAirPrintOptions, Fixtures.brotherAirPrintOptionsHigh)

        let result = try await service.changeSetting(queue: queue, key: "cupsPrintQuality", value: "High")

        #expect(result == .verified(value: "High"))
        #expect(fake.calls.contains(["-p", queue, "-o", "cupsPrintQuality=High"]))
    }

    @Test func reportsMismatchWhenPrinterKeepsOldValue() async throws {
        // The printer ignores the write and still reports Normal.
        fake.answer(["-p", queue, "-l"], with: Fixtures.brotherAirPrintOptions)

        let result = try await service.changeSetting(queue: queue, key: "cupsPrintQuality", value: "High")

        #expect(result == .mismatch(expected: "High", actual: "Normal"))
    }

    @Test func verifiesDefaultPrinter() async throws {
        fake.answer(["-d"], with: Fixtures.lpstatD)
        let result = try await service.makeDefault(queue: "DYMO_LabelWriter_450_Turbo")
        #expect(result == .mismatch(expected: "DYMO_LabelWriter_450_Turbo", actual: "Brother_QL_820NWB"))
        #expect(fake.calls.contains(["-d", "DYMO_LabelWriter_450_Turbo"]))
    }

    // MARK: - Loading and ViewModel

    @Test func loadsPrintersIncludingDiscoveredOnes() async throws {
        let printers = try await service.loadPrinters()
        #expect(printers.count == 3)
        #expect(printers[1].isDefault)
        #expect(printers[2].connectionType == .usb)
        #expect(!printers[1].isManagedByMacOS && !printers[2].isManagedByMacOS)
    }

    // MARK: - Printers macOS manages (found on the network, not installed)

    let networkName = "Brother_Label_Printer_QL_820NWB"
    let networkAddress = "ipp://Brother%20Label%20Printer%20QL-820NWB._ipp._tcp.local./"

    /// A fresh fake with other lpstat -p / -v answers (answers on `fake` would queue up behind the ones from init).
    func service(lpstatP: String = Fixtures.lpstatP, lpstatV: String = Fixtures.lpstatV) -> PrinterService {
        let fake = FakeCommandRunner()
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-l", "-e"], with: Fixtures.lpstatLE)
        fake.answer(["-p"], with: lpstatP)
        fake.answer(["-v"], with: lpstatV)
        fake.answer(["-d"], with: Fixtures.lpstatD)
        return PrinterService(cups: CUPSService(runner: fake))
    }

    /// Real value from the Brother on 16.12.: lpstat said "idle", the printer was stopped.
    @Test func showsProblemWhenPrinterReportsAnError() async throws {
        let dymo = "DYMO_LabelWriter_450_Turbo"
        fake.answer(["-p", dymo], with: "printer-make-and-model='DYMO LabelWriter 450 Turbo' printer-state-reasons=ERROR:,door-open-report,other-error",
                    "printer-make-and-model='DYMO LabelWriter 450 Turbo' printer-state-reasons=door-open-report")
        #expect(try await service.loadPrinters()[2].problem == "Other problem")
        #expect(try await service.loadPrinters()[2].problem == nil)   // a report alone is no problem
    }

    @Test func parsesNetworkPrinters() {
        #expect(CUPSParser.networkPrinters(from: Fixtures.lpstatLE) == [networkName: networkAddress])
    }

    /// Its temporary queue comes and goes, so it is shown the same way either way.
    @Test func networkPrinterLooksTheSameWithOrWithoutTemporaryQueue() async throws {
        let without = try await service.loadPrinters()[0]
        let with = try await service(
            lpstatP: Fixtures.lpstatP + "printer \(networkName) is idle.  enabled since Wed Dec 16 16:26:27 2026\n",
            lpstatV: Fixtures.lpstatV + "device for \(networkName): ipp://BRW000000000000.local.:631/ipp/print\n"
        ).loadPrinters()[0]

        #expect(without == with)
        #expect(with.isManagedByMacOS)
        #expect(with.status == .onNetwork)
        #expect(with.deviceURI == networkAddress)
        #expect(with.displayName == "Brother Label Printer QL-820NWB")
        #expect(with.connectionType == .ipp)
        // No lpoptions for it: asking CUPS would create the temporary queue.
        #expect(!fake.calls.contains(["-p", networkName]))
    }

    @Test func networkPrinterShowsPrinting() async throws {
        let printers = try await service(
            lpstatP: Fixtures.lpstatP + "printer \(networkName) now printing \(networkName)-3.  enabled since Wed Dec 16 16:26:27 2026\n"
        ).loadPrinters()
        #expect(printers[0].status == .printing)
    }

    @Test func networkPrinterIsListedOnceWhenInstalled() async throws {
        let names = try await service(
            lpstatV: Fixtures.lpstatV + "device for Brother_Installed: \(networkAddress)\n"
        ).loadPrinters().map(\.queueName)
        #expect(!names.contains(networkName))
    }

    @Test func refusesToRemoveOrChangeNetworkPrinter() async throws {
        await #expect(throws: CUPSError.self) { try await service.removePrinter(name: networkName) }
        await #expect(throws: CUPSError.self) {
            _ = try await service.changeQueue(name: networkName, uri: "ipp://192.0.2.1/ipp/print", model: nil)
        }
        #expect(!fake.executables.contains(LPAdmin.path))
    }

    @Test func installFillsInTheNetworkAddress() async {
        let viewModel = PrinterSettingsViewModel(service: service)
        await viewModel.refresh()
        await viewModel.select(networkName)
        viewModel.startInstallPermanently()

        #expect(viewModel.setupModel?.isChangeMode == false)
        #expect(viewModel.setupModel?.uri == networkAddress)
        #expect(viewModel.setupModel?.name == "Brother_Label_Printer_QL-820NWB")
    }

    @Test func viewModelSelectsDefaultAndShowsVerification() async {
        fake.answer(["-p", queue, "-l"], with: Fixtures.brotherAirPrintOptions, Fixtures.brotherAirPrintOptionsHigh)
        let viewModel = PrinterSettingsViewModel(service: service)

        await viewModel.refresh()
        #expect(viewModel.selectedQueue == queue)
        #expect(viewModel.settings.first { $0.key == "cupsPrintQuality" }?.currentValue == "Normal")

        let quality = viewModel.settings.first { $0.key == "cupsPrintQuality" }!
        await viewModel.change(quality, to: "High")

        #expect(viewModel.lastVerification == .verified(value: "High"))
        #expect(viewModel.lastVerifiedKey == "cupsPrintQuality")
        #expect(viewModel.settings.first { $0.key == "cupsPrintQuality" }?.currentValue == "High")
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.actionResult?.succeeded == true)
        #expect(viewModel.actionResult?.title == "\(quality.label) Changed")
    }

    @Test func viewModelShowsErrorInsteadOfCrashing() async {
        let viewModel = PrinterSettingsViewModel(service: PrinterService(cups: CUPSService(runner: FailingRunner())))
        await viewModel.refresh()
        #expect(viewModel.printers.isEmpty)
        #expect(viewModel.errorMessage?.contains("10 seconds") == true)
    }

    // MARK: - Review fixes: errors and selection changes

    let dymo = "DYMO_LabelWriter_450_Turbo"

    @Test func failedSetDefaultKeepsError() async {
        fake.answer(["-p", queue, "-l"], with: Fixtures.brotherAirPrintOptions)
        fake.answer(["-p", dymo, "-l"], with: Fixtures.dymoOptions)
        fake.fail(["-d", dymo], tool: "lpoptions", stderr: "lpoptions: Forbidden\n")
        let viewModel = PrinterSettingsViewModel(service: service)
        await viewModel.refresh()
        await viewModel.select(dymo)

        await viewModel.makeSelectedDefault()

        #expect(viewModel.actionResult?.succeeded == false)
        #expect(viewModel.actionResult?.message.contains("Not authorized") == true)   // CUPS "Forbidden", explained
        #expect(viewModel.lastVerification == nil)
    }

    @Test func failedSettingsLoadClearsDriver() async {
        fake.answer(["-p", dymo, "-l"], with: Fixtures.dymoOptions)
        fake.answer(["-p", dymo], tool: "lpoptions", with: Fixtures.dymoAttributes)
        fake.fail(["-p", queue, "-l"], stderr: "lpoptions: Unable to connect\n")
        let viewModel = PrinterSettingsViewModel(service: service)
        await viewModel.select(dymo)
        #expect(viewModel.driverName == "DYMO LabelWriter 450 Turbo")

        await viewModel.select(queue)

        #expect(viewModel.settings.isEmpty)
        #expect(viewModel.driverName == nil)
        #expect(viewModel.errorMessage != nil)
    }

    @Test func failedDriverReadIsShownAndKeepsSettings() async {
        fake.answer(["-p", dymo, "-l"], with: Fixtures.dymoOptions)
        fake.fail(["-p", dymo], tool: "lpoptions", stderr: "lpoptions: Unable to connect\n")
        let viewModel = PrinterSettingsViewModel(service: service)

        await viewModel.select(dymo)

        #expect(!viewModel.settings.isEmpty)
        #expect(viewModel.driverName == nil)
        #expect(viewModel.errorMessage?.hasPrefix("Could not read the driver of \(dymo).") == true)
    }

    @Test func lateSettingsAnswerIsIgnored() async {
        fake.answer(["-p", queue, "-l"], with: Fixtures.brotherAirPrintOptions)
        fake.answer(["-p", dymo, "-l"], with: Fixtures.dymoOptions)
        let slow = SlowRunner(wrapped: fake, slowArguments: ["-p", queue, "-l"])
        let viewModel = PrinterSettingsViewModel(service: PrinterService(cups: CUPSService(runner: slow)))

        // Brother answers slowly; the user clicks the Dymo meanwhile.
        let first = Task { await viewModel.select(queue) }
        try? await Task.sleep(for: .milliseconds(50))
        await viewModel.select(dymo)
        await first.value

        #expect(viewModel.selectedQueue == dymo)
        #expect(viewModel.settings == CUPSParser.settings(from: Fixtures.dymoOptions))
    }

    @Test func verificationIsNotShownOnOtherPrinter() async {
        fake.answer(["-p", queue, "-l"], with: Fixtures.brotherAirPrintOptions, Fixtures.brotherAirPrintOptionsHigh)
        fake.answer(["-p", dymo, "-l"], with: Fixtures.dymoOptions)
        let slow = SlowRunner(wrapped: fake, slowArguments: ["-p", queue, "-o", "cupsPrintQuality=High"])
        let viewModel = PrinterSettingsViewModel(service: PrinterService(cups: CUPSService(runner: slow)))
        await viewModel.select(queue)
        let quality = viewModel.settings.first { $0.key == "cupsPrintQuality" }!

        let write = Task { await viewModel.change(quality, to: "High") }
        try? await Task.sleep(for: .milliseconds(50))
        await viewModel.select(dymo)
        await write.value

        #expect(viewModel.selectedQueue == dymo)
        #expect(viewModel.lastVerification == nil)
        #expect(viewModel.lastVerifiedKey == nil)
    }
}

/// Delays one command, like a slow printer, then lets the fake answer.
private struct SlowRunner: CommandRunning {
    let wrapped: FakeCommandRunner
    let slowArguments: [String]

    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> CommandResult {
        if arguments == slowArguments {
            try? await Task.sleep(for: .milliseconds(300))
        }
        return await wrapped.run(executable, arguments, timeout: timeout)
    }
}

/// Every command times out, like an unreachable network printer.
private struct FailingRunner: CommandRunning {
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async -> CommandResult {
        CommandResult(executable: executable, arguments: arguments, exitCode: 15,
                      stdout: "", stderr: "", timedOut: true)
    }
}

/// Runs real processes (no CUPS) to check output capture and the timeout.
struct CommandRunnerTests {
    @Test func capturesOutputAndExitCode() async {
        let result = await CommandRunner().run("/bin/sh", ["-c", "echo hello; echo oops >&2; exit 3"])
        #expect(result.stdout == "hello\n")
        #expect(result.stderr == "oops\n")
        #expect(result.exitCode == 3)
        #expect(!result.timedOut)
    }

    @Test func passesArgumentsWithoutShell() async {
        let result = await CommandRunner().run("/bin/echo", ["a; rm -rf x", "$HOME"])
        #expect(result.stdout == "a; rm -rf x $HOME\n")
    }

    @Test func setsEnglishLocale() async {
        let result = await CommandRunner().run("/usr/bin/env", [])
        #expect(result.stdout.contains("LC_ALL=C"))
    }

    @Test func stopsHangingTools() async {
        let start = Date()
        let result = await CommandRunner().run("/bin/sleep", ["30"], timeout: 1)
        #expect(result.timedOut)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func killsToolsThatIgnoreTerminate() async {
        // The shell ignores SIGTERM and loops without a child process.
        let start = Date()
        let result = await CommandRunner().run("/bin/sh", ["-c", "trap '' TERM; while :; do :; done"], timeout: 1)
        #expect(result.timedOut)
        #expect(Date().timeIntervalSince(start) < 1 + CommandRunner.killGracePeriod + 2)
    }

    @Test func doesNotHangOnLargeStderr() async {
        // 200 KB on stderr, more than a pipe buffer holds.
        let result = await CommandRunner().run("/bin/sh", ["-c", "head -c 204800 /dev/zero >&2; echo done"], timeout: 5)
        #expect(!result.timedOut)
        #expect(result.stdout == "done\n")
        #expect(result.stderr.utf8.count == 204800)
    }

    @Test func crashIsNotReportedAsTimeout() async {
        let result = await CommandRunner().run("/bin/sh", ["-c", "kill -9 $$"], timeout: 5)
        #expect(!result.timedOut)
        #expect(result.exitCode == 9)
    }

    @Test func reportsMissingTool() async {
        let result = await CommandRunner().run("/usr/bin/does-not-exist", [])
        #expect(result.exitCode == -1)
    }
}

// MARK: - P1: test print and command log

@MainActor
struct TestPrintTests {
    @Test func pageSizeFromBrotherAndDymoNames() {
        let brother = TestLabelRenderer.pageSize(forMedia: "29x90mm")
        #expect(abs(brother.width - 82.2) < 0.1)
        #expect(abs(brother.height - 255.1) < 0.1)
        #expect(TestLabelRenderer.pageSize(forMedia: "w154h64") == CGSize(width: 154, height: 64))
        #expect(TestLabelRenderer.pageSize(forMedia: "w167h288.1") == CGSize(width: 167, height: 288))
        #expect(TestLabelRenderer.pageSize(forMedia: "30334_2-1_4_in_x_1-1_4_in") == TestLabelRenderer.fallbackSize)
        #expect(TestLabelRenderer.pageSize(forMedia: nil) == TestLabelRenderer.fallbackSize)
    }

    @Test func makesPDF() {
        let pdf = TestLabelRenderer.makePDF(lines: ["NeoLabel test", "Queue"], pageSize: CGSize(width: 82, height: 255))
        #expect(pdf.starts(with: Data("%PDF".utf8)))
    }

    @Test func printsWithCurrentPageSize() async throws {
        let fake = FakeCommandRunner()
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-p", "DYMO_LabelWriter_450_Turbo", "-l"], with: Fixtures.dymoOptions)
        let service = PrinterService(cups: CUPSService(runner: fake))

        _ = try await service.printTestLabel(queue: "DYMO_LabelWriter_450_Turbo")

        let lpCall = try #require(fake.calls.last)
        #expect(Array(lpCall.prefix(6)) == ["-d", "DYMO_LabelWriter_450_Turbo", "-o", "PageSize=w176h292", "-o", "fit-to-page"])
        #expect(lpCall.last?.hasSuffix("NeoLabel-test-label.pdf") == true)
    }

    @Test func commandLogRecordsThroughLoggingRunner() async {
        let log = CommandLog()
        let runner = LoggingCommandRunner(wrapped: FakeCommandRunner(), log: log)
        _ = await runner.run("/usr/bin/lpstat", ["-e"])
        #expect(log.entries.count == 1)
        #expect(log.allText.contains("$ /usr/bin/lpstat -e"))
        #expect(log.allText.contains("exit code: 0"))
    }
}

// MARK: - Show/Hide

@MainActor
struct ShowHideTests {
    let printers = CUPSParser.queueNames(from: Fixtures.lpstatE).map {
        Printer(queueName: $0, status: .idle, statusDetail: "", deviceURI: nil, isDefault: false)
    }
    // Names: [0] Brother_Label_Printer_QL_820NWB, [1] Brother_QL_820NWB, [2] DYMO_LabelWriter_450_Turbo

    @Test func filtersHiddenUnlessShowHidden() {
        let hidden: Set = ["Brother_QL_820NWB"]
        #expect(PrinterSettingsViewModel.visiblePrinters(printers, hidden: hidden, showHidden: false).map(\.queueName)
                == ["Brother_Label_Printer_QL_820NWB", "DYMO_LabelWriter_450_Turbo"])
        #expect(PrinterSettingsViewModel.visiblePrinters(printers, hidden: hidden, showHidden: true).count == 3)
    }

    @Test func selectionMovesToNextThenPrevious() {
        let names = printers.map(\.queueName)
        let withoutMiddle = [printers[0], printers[2]]
        #expect(PrinterSettingsViewModel.selectionAfterFiltering(current: names[1], all: printers, visible: withoutMiddle) == names[2])
        let withoutLast = [printers[0], printers[1]]
        #expect(PrinterSettingsViewModel.selectionAfterFiltering(current: names[2], all: printers, visible: withoutLast) == names[1])
        #expect(PrinterSettingsViewModel.selectionAfterFiltering(current: names[0], all: printers, visible: printers) == names[0])
        #expect(PrinterSettingsViewModel.selectionAfterFiltering(current: names[0], all: printers, visible: []) == nil)
    }

    @Test func hidingSelectedPrinterSelectsNextAndPersists() async throws {
        let suite = "NeoLabelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let fake = FakeCommandRunner()
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-p"], with: Fixtures.lpstatP)
        fake.answer(["-d"], with: Fixtures.lpstatD)
        let service = PrinterService(cups: CUPSService(runner: fake))

        let viewModel = PrinterSettingsViewModel(service: service, defaults: defaults)
        await viewModel.refresh()
        #expect(viewModel.selectedQueue == "Brother_QL_820NWB")

        await viewModel.setHidden(true, queue: "Brother_QL_820NWB")
        #expect(viewModel.selectedQueue == "DYMO_LabelWriter_450_Turbo")
        #expect(viewModel.visiblePrinters.count == 2)

        await viewModel.toggleShowHidden()
        #expect(viewModel.visiblePrinters.count == 3)
        #expect(viewModel.isHidden("Brother_QL_820NWB"))

        // A new ViewModel (app restart) reads the hidden list back.
        let restarted = PrinterSettingsViewModel(service: service, defaults: defaults)
        #expect(restarted.hiddenQueues == ["Brother_QL_820NWB"])
        await restarted.refresh()
        #expect(restarted.selectedQueue != "Brother_QL_820NWB")   // default is hidden, so not selected

        await restarted.setHidden(false, queue: "Brother_QL_820NWB")
        #expect(defaults.stringArray(forKey: PrinterSettingsViewModel.hiddenQueuesKey) == [])
    }
}

struct ActionResultTests {
    let setting = PrinterSetting(key: "DymoContinuousPaper", label: "Continuous Paper", choices: ["0", "1"],
                                 currentValue: "0")

    @Test func verifiedSettingIsSuccessWithReadableValue() {
        let result = PrinterSettingsViewModel.result(of: .verified(value: "1"), setting: setting)
        #expect(result.succeeded)
        #expect(result.message.contains("Continuous Paper is now Enabled"))
    }

    @Test func mismatchIsFailureWithBothValues() {
        let result = PrinterSettingsViewModel.result(of: .mismatch(expected: "1", actual: "0"), setting: setting)
        #expect(!result.succeeded)
        #expect(result.title == "Continuous Paper Not Changed")
        #expect(result.message.contains("still reports Disabled (requested Enabled)"))
    }
}
