//
//  DiagnosticsTests.swift
//  NeoLabelTests
//
//  Troubleshooting, CUPS Log and Technical modes.
//

import Foundation
import Testing
@testable import NeoLabel

struct PrinterAlertTests {
    @Test func translatesKnownReasonsWithSeverity() {
        let alerts = PrinterAlert.alerts(fromStateReasons: "media-empty-error,cover-open-warning,offline-report")
        #expect(alerts.map(\.title) == ["Out of labels", "Cover open", "Printer offline"])
        #expect(alerts.map(\.severity) == [.error, .warning, .info])
        #expect(alerts[0].keyword == "media-empty-error")
    }

    @Test func noneAndEmptyMeanNoAlert() {
        #expect(PrinterAlert.alerts(fromStateReasons: "none").isEmpty)
        #expect(PrinterAlert.alerts(fromStateReasons: nil).isEmpty)
        #expect(PrinterAlert.alerts(fromStateReasons: "").isEmpty)
    }

    @Test func unknownReasonKeepsKeyword() {
        let alert = PrinterAlert.alert(for: "com.brother-tape-mismatch-error")
        #expect(alert.title == "com.brother-tape-mismatch-error")
        #expect(alert.severity == .error)
        #expect(alert.explanation.contains("printer's manual"))
    }
}

struct DiagnosticsParserTests {
    /// Built from the CUPS `lpstat -o` format (no real job was waiting when the fixtures were recorded).
    static let lpstatO = """
        DYMO_LabelWriter_450_Turbo-12           user           1024   Mon Dec 14 10:00:00 2026
        DYMO_LabelWriter_450_Turbo-13           user          20480   Mon Dec 14 10:01:30 2026

        """

    @Test func parsesJobs() {
        let jobs = CUPSParser.jobs(from: Self.lpstatO)
        #expect(jobs.count == 2)
        #expect(jobs[0] == PrintJob(id: "DYMO_LabelWriter_450_Turbo-12", user: "user", size: 1024,
                                    submitted: "Mon Dec 14 10:00:00 2026"))
    }

    /// Lines in the format of /private/var/log/cups/error_log on a real Mac.
    static let errorLog = """
        E [11/Dec/2026:15:22:37 +0100] copy_model: empty PPD file
        E [13/Dec/2026:23:57:08 +0100] [Client 1673] Returning IPP server-error-internal-error for CUPS-Add-Modify-Printer (ipp://localhost:631/printers/NeoLabelTest_Dymo, user, -1)
        W [14/Dec/2026:09:00:00 +0100] [Job 12] Printer DYMO_LabelWriter_450_Turbo is offline
        """

    @Test func filtersLogByQueueAndLimits() {
        #expect(CUPSParser.logLines(from: Self.errorLog, queue: "DYMO_LabelWriter_450_Turbo", limit: 10).count == 1)
        #expect(CUPSParser.logLines(from: Self.errorLog, queue: nil, limit: 10).count == 3)
        #expect(CUPSParser.logLines(from: Self.errorLog, queue: nil, limit: 2).first?.contains("NeoLabelTest_Dymo") == true)
    }
}

struct DiagnosticsServiceTests {
    let fake = FakeCommandRunner()
    let queue = "DYMO_LabelWriter_450_Turbo"
    var service: PrinterService { PrinterService(cups: CUPSService(runner: fake)) }

    @Test func healthReadsStateReasonsAndAccepting() async throws {
        fake.answer(["-p", queue], tool: "lpoptions",
                    with: "printer-is-accepting-jobs=false printer-state-reasons=paused,media-low-warning\n")
        let health = try await service.printerHealth(queue: queue)
        #expect(health.alerts.map(\.title) == ["Printer stopped", "Labels running low"])
        #expect(!health.acceptingJobs)
    }

    @Test func cancelAllRunsCancelAndReadsJobsAgain() async throws {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-o", queue], with: "")
        let remaining = try await service.cancelAllJobs(queue: queue)
        #expect(fake.calls.contains(["-a", queue]))
        #expect(fake.executables.contains(CUPSService.cancelPath))
        #expect(remaining.isEmpty)
    }

    @Test func cancelOnUnknownQueueRunsNothing() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        await #expect(throws: CUPSError.self) { _ = try await service.cancelAllJobs(queue: "-a") }
        #expect(!fake.executables.contains(CUPSService.cancelPath))
    }

    @Test func resumeEnablesAcceptsAndReadsStatus() async throws {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-p"], with: Fixtures.lpstatP)
        let status = try await service.resumePrinter(queue: queue)
        #expect(fake.executables.contains(CUPSService.cupsenablePath))
        #expect(fake.executables.contains(CUPSService.cupsacceptPath))
        #expect(status == .idle)
    }

    @Test func technicalRefusesAnythingButTheFixedReadOnlyCommands() async {
        let cups = CUPSService(runner: fake)
        await #expect(throws: CUPSError.self) {
            _ = try await cups.rawOutput(CUPSService.lpoptionsPath, ["-d", queue], queue: queue)   // would change the default
        }
        await #expect(throws: CUPSError.self) {
            _ = try await cups.rawOutput(CUPSService.cupsctlPath, ["--share-printers"], queue: queue)
        }
        #expect(fake.calls.isEmpty)
    }

    @Test func technicalReportKeepsGoingAfterAFailure() async {
        fake.fail(["-l", "-p", queue], stderr: "lpstat: Bad printer\n")
        let sections = await service.technicalReport(queue: queue)
        #expect(sections.map(\.title) == ["Printer attributes", "Driver options, raw", "Printer status",
                                          "Print jobs", "CUPS server settings", "Files"])
        #expect(sections[2].failed)
        #expect(!sections[3].failed)
    }
}

@MainActor
struct DiagnosticsViewModelTests {
    let fake = FakeCommandRunner()
    let queue = "DYMO_LabelWriter_450_Turbo"

    @Test func loadsTroubleshootingAndCancelsWithResult() async {
        fake.answer(["-p", queue], tool: "lpoptions", with: "printer-state-reasons=none\n")
        fake.answer(["-o", queue], with: DiagnosticsParserTests.lpstatO, "")
        fake.answer(["-e"], with: Fixtures.lpstatE)
        var refreshed = false
        let viewModel = DiagnosticsViewModel(service: PrinterService(cups: CUPSService(runner: fake))) {
            refreshed = true
        }

        await viewModel.loadTroubleshooting(queue: queue)
        #expect(viewModel.alerts.isEmpty)
        #expect(viewModel.jobs.count == 2)
        #expect(viewModel.cancelCommand == "/usr/bin/cancel -a \(queue)")

        await viewModel.cancelAllJobs()
        #expect(viewModel.actionResult?.succeeded == true)
        #expect(viewModel.jobs.isEmpty)
        #expect(refreshed)
    }

    @Test func switchingPrinterForgetsOldData() async {
        fake.answer(["-p", queue], tool: "lpoptions", with: "printer-state-reasons=media-empty-error\n")
        let viewModel = DiagnosticsViewModel(service: PrinterService(cups: CUPSService(runner: fake)))
        await viewModel.loadTroubleshooting(queue: queue)
        #expect(viewModel.alerts.count == 1)

        fake.fail(["-p", "Brother_QL_820NWB"], tool: "lpoptions", stderr: "lpoptions: Unknown printer\n")
        await viewModel.loadTroubleshooting(queue: "Brother_QL_820NWB")
        #expect(viewModel.alerts.isEmpty)
        #expect(viewModel.errorMessage != nil)
    }
}

@MainActor
struct PaneStateTests {
    @Test func startsInBeginnerLayout() {
        let pane = PaneState()
        #expect(pane.mode == .printer)
        #expect(!pane.showAllModes)
        #expect(PaneMode.visible(showAll: false) == [.printer, .troubleshooting])
    }

    @Test func menuOpensTechnicalModeAndLessLeavesIt() {
        let pane = PaneState()
        pane.show(.cupsLog)
        #expect(pane.showAllModes)
        #expect(pane.mode == .cupsLog)
        pane.toggleAllModes()
        #expect(!pane.showAllModes)
        #expect(pane.mode == .printer)
    }

    @Test func lessKeepsBeginnerMode() {
        let pane = PaneState()
        pane.show(.troubleshooting)
        pane.toggleAllModes()
        pane.toggleAllModes()
        #expect(pane.mode == .troubleshooting)
    }
}

@MainActor
struct CUPSLogFilterTests {
    @Test func emptyFilterStillCountsTheOtherLines() async throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("neolabel-test-error_log")
        try DiagnosticsParserTests.errorLog.write(to: log, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: log) }
        let cups = CUPSService(runner: FakeCommandRunner(), errorLogPath: log.path)
        let viewModel = DiagnosticsViewModel(service: PrinterService(cups: cups))

        await viewModel.loadLog(queue: "QL_820NWB1716")       // a queue the log never names
        #expect(viewModel.logLines.isEmpty)
        #expect(viewModel.otherLogLineCount == 3)

        await viewModel.loadLog(queue: "DYMO_LabelWriter_450_Turbo")
        #expect(viewModel.logLines.count == 1)
        #expect(viewModel.otherLogLineCount == 2)
    }
}

struct AlertKeywordTests {
    @Test func skipsTextThatIsNoKeyword() {
        let alerts = PrinterAlert.alerts(fromStateReasons: "ERROR:,door-open-report,other-error")
        #expect(alerts.map(\.keyword) == ["door-open-report", "other-error"])
    }
}
