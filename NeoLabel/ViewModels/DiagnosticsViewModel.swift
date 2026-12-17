//
//  DiagnosticsViewModel.swift
//  NeoLabel
//
//  State of the Troubleshooting, CUPS Log and Technical modes for the
//  selected printer. Talks only to PrinterService, like the other ViewModels.
//

import Foundation
import Observation

@MainActor
@Observable
final class DiagnosticsViewModel {
    private let service: PrinterService
    /// Called after a change (cancel jobs, resume), so the main list reloads.
    private let onChanged: () async -> Void

    init(service: PrinterService, onChanged: @escaping () async -> Void = {}) {
        self.service = service
        self.onChanged = onChanged
    }

    /// The queue the data below belongs to. Data for another queue is never shown.
    private(set) var queue: String?
    var isBusy = false
    /// Loading errors, shown inside the mode.
    var errorMessage: String?
    /// Popup after Cancel All Jobs or Resume Printer.
    var actionResult: ActionResult?

    // Troubleshooting
    private(set) var alerts: [PrinterAlert] = []
    private(set) var acceptingJobs = true
    private(set) var jobs: [PrintJob] = []

    // CUPS Log
    var logOnlyThisPrinter = true
    private(set) var logLines: [String] = []
    /// Lines that are not about this queue (other or older queues, or no queue
    /// at all). Shown when the filtered list is empty, so it does not look broken.
    private(set) var otherLogLineCount = 0

    // Technical
    private(set) var technical: [TechnicalSection] = []

    /// Shown in the confirmations, so the user sees exactly what runs.
    var cancelCommand: String {
        CommandResult.displayCommand(CUPSService.cancelPath, ["-a", queue ?? ""])
    }
    var resumeCommands: String {
        [CommandResult.displayCommand(CUPSService.cupsenablePath, [queue ?? ""]),
         CommandResult.displayCommand(CUPSService.cupsacceptPath, [queue ?? ""])].joined(separator: "\n")
    }

    /// Switching printers forgets everything about the old one first.
    private func use(_ newQueue: String) {
        guard newQueue != queue else { return }
        queue = newQueue
        alerts = []
        acceptingJobs = true
        jobs = []
        logLines = []
        otherLogLineCount = 0
        technical = []
        errorMessage = nil
    }

    // MARK: - Loading

    func loadTroubleshooting(queue: String) async {
        use(queue)
        do {
            let health = try await service.printerHealth(queue: queue)
            let loadedJobs = try await service.jobs(queue: queue)
            guard self.queue == queue else { return }
            alerts = health.alerts
            acceptingJobs = health.acceptingJobs
            jobs = loadedJobs
            errorMessage = nil
        } catch {
            guard self.queue == queue else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadLog(queue: String) async {
        use(queue)
        do {
            // Newest first, because recent entries matter most when troubleshooting.
            let allLines = try service.cupsLog(queue: nil)
            let shown = logOnlyThisPrinter ? try service.cupsLog(queue: queue) : allLines
            logLines = shown.reversed()
            otherLogLineCount = allLines.count - shown.count
            errorMessage = nil
        } catch {
            logLines = []
            otherLogLineCount = 0
            errorMessage = error.localizedDescription
        }
    }

    func loadTechnical(queue: String) async {
        use(queue)
        let sections = await service.technicalReport(queue: queue)
        guard self.queue == queue else { return }
        technical = sections
    }

    // MARK: - Actions (the view asks for confirmation first)

    func cancelAllJobs() async {
        guard let queue, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let remaining = try await service.cancelAllJobs(queue: queue)
            actionResult = remaining.isEmpty
                ? ActionResult(succeeded: true, title: "Print Jobs Cancelled",
                               message: "No print jobs are waiting for \(queue) any more.")
                : ActionResult(succeeded: false, title: "Some Jobs Are Still There",
                               message: "\(remaining.count) job(s) are still waiting. Jobs of other users can only be cancelled by an admin.")
        } catch {
            actionResult = .failed("Print Jobs Not Cancelled", error)
        }
        await onChanged()
        await loadTroubleshooting(queue: queue)
    }

    func resumePrinter() async {
        guard let queue, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let status = try await service.resumePrinter(queue: queue)
            actionResult = status == .disabled || status == .unknown
                ? ActionResult(succeeded: false, title: "Printer Still Stopped",
                               message: "CUPS still reports \(queue) as \(status.displayName.lowercased()).")
                : ActionResult(succeeded: true, title: "Printer Resumed",
                               message: "\(queue) is \(status.displayName.lowercased()) and accepts print jobs again.")
        } catch {
            actionResult = .failed("Printer Not Resumed", error)
        }
        await onChanged()
        await loadTroubleshooting(queue: queue)
    }
}
