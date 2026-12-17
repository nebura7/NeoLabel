//
//  DiagnosticsViews.swift
//  NeoLabel
//
//  The Troubleshooting, CUPS Log and Technical modes of the right pane.
//  Troubleshooting is written for everyone; the other two are for support
//  and technical users.
//

import SwiftUI

// MARK: - Troubleshooting

struct TroubleshootingView: View {
    @Bindable var diagnostics: DiagnosticsViewModel
    let printer: Printer
    @State private var confirmingCancel = false
    @State private var confirmingResume = false

    var body: some View {
        Form {
            alertsSection
            jobsSection
            causesSection
        }
        .formStyle(.grouped)
        .task(id: printer.queueName) { await diagnostics.loadTroubleshooting(queue: printer.queueName) }
        .alert("Cancel all print jobs for \(printer.queueName)?", isPresented: $confirmingCancel) {
            Button("Cancel All Jobs", role: .destructive) { Task { await diagnostics.cancelAllJobs() } }
            Button("Keep Jobs", role: .cancel) {}
        } message: {
            Text("Removes every waiting print job of this printer. Labels that were not printed yet are lost and must be printed again.\n\nRuns: \(diagnostics.cancelCommand)")
        }
        .alert("Resume \(printer.queueName)?", isPresented: $confirmingResume) {
            Button("Resume") { Task { await diagnostics.resumePrinter() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The printer prints again and accepts new print jobs. Waiting jobs start printing.\n\nRuns:\n\(diagnostics.resumeCommands)")
        }
        .actionResultAlert($diagnostics.actionResult)
    }

    private var alertsSection: some View {
        Section {
            if let message = diagnostics.errorMessage {
                Label(message, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if diagnostics.alerts.isEmpty {
                Label("No alerts. The printer reports no problem.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            ForEach(diagnostics.alerts) { alert in
                VStack(alignment: .leading, spacing: 4) {
                    Label(alert.title, systemImage: Self.symbol(for: alert.severity))
                        .foregroundStyle(Self.color(for: alert.severity))
                        .font(.headline)
                    Text(alert.explanation)
                    Text("Reported as: \(alert.keyword)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)
            }
        } header: {
            HStack {
                Text("Printer Alerts")
                Spacer()
                Button("Reload", systemImage: "arrow.clockwise") {
                    Task { await diagnostics.loadTroubleshooting(queue: printer.queueName) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Read alerts and print jobs again")
            }
        } footer: {
            Text("What the printer last reported to macOS. Many USB label printers report very little, so no alert does not always mean no problem: also check the printer's lights.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var jobsSection: some View {
        Section("Print Jobs") {
            if printer.status == .disabled || !diagnostics.acceptingJobs {
                LabeledContent {
                    Button("Resume Printer…") { confirmingResume = true }
                        .disabled(diagnostics.isBusy)
                } label: {
                    Label("The printer is stopped and does not print.", systemImage: "pause.circle.fill")
                        .foregroundStyle(.orange)
                }
            }
            if diagnostics.jobs.isEmpty {
                Text("No print jobs waiting.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(diagnostics.jobs) { job in
                    LabeledContent {
                        Text(job.submitted).foregroundStyle(.secondary)
                    } label: {
                        Text(job.id).font(.body.monospaced())
                        Text("\(job.user) · \(ByteCountFormatter.string(fromByteCount: Int64(job.size), countStyle: .file))")
                    }
                }
                LabeledContent {
                    Button("Cancel All Jobs…", role: .destructive) { confirmingCancel = true }
                        .disabled(diagnostics.isBusy)
                } label: {
                    Text("A stuck job can block every label after it.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var causesSection: some View {
        Section("Nothing Prints? Check These First") {
            ForEach(Self.commonCauses, id: \.self) { cause in
                Label(cause, systemImage: "checkmark.circle")
            }
        }
    }

    static let commonCauses = [
        "The printer is switched on, and the cable (or network) is connected.",
        "A label roll is inserted, the right way round, and not empty.",
        "The cover is closed and no label is stuck at the output.",
        "Media Size (Printer mode) matches the labels in the printer.",
        "No old print job is stuck above. If one is, cancel it and print again.",
        "Print a test label in Printer mode to see if the printer works at all.",
    ]

    static func symbol(for severity: PrinterAlert.Severity) -> String {
        switch severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }

    static func color(for severity: PrinterAlert.Severity) -> Color {
        switch severity {
        case .error: .red
        case .warning: .orange
        case .info: .blue
        }
    }
}

// MARK: - CUPS Log

struct CUPSLogView: View {
    @Bindable var diagnostics: DiagnosticsViewModel
    let queue: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("CUPS Log").font(.title2.bold())
                Spacer()
                Toggle("Only this printer", isOn: $diagnostics.logOnlyThisPrinter)
                    .toggleStyle(.checkbox)
                    .onChange(of: diagnostics.logOnlyThisPrinter) {
                        Task { await diagnostics.loadLog(queue: queue) }
                    }
                Button("Copy All", systemImage: "doc.on.doc") {
                    copyToClipboard(diagnostics.logLines.joined(separator: "\n"))
                }
                .disabled(diagnostics.logLines.isEmpty)
                Button("Reload", systemImage: "arrow.clockwise") {
                    Task { await diagnostics.loadLog(queue: queue) }
                }
            }
            Text("Warnings and errors the printing system wrote to \(CUPSService.systemErrorLogPath), newest first. CUPS on macOS only logs problems here, not every print job.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let message = diagnostics.errorMessage {
                Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            } else if diagnostics.logLines.isEmpty {
                ContentUnavailableView {
                    Label("No Log Entries", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text(emptyLogText)
                } actions: {
                    if diagnostics.logOnlyThisPrinter && diagnostics.otherLogLineCount > 0 {
                        Button("Show All \(diagnostics.otherLogLineCount) Lines") {
                            diagnostics.logOnlyThisPrinter = false
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                List(diagnostics.logLines, id: \.self) { line in
                    Text(line)
                        .font(.caption.monospaced())
                        .foregroundStyle(line.hasPrefix("E ") ? .red : (line.hasPrefix("W ") ? .orange : .primary))
                        .textSelection(.enabled)
                }
            }
        }
        .padding()
        .task(id: queue) { await diagnostics.loadLog(queue: queue) }
    }

    /// CUPS logs by queue name, not by device: lines from an older queue of the
    /// same printer do not match. Say so, instead of a bare "nothing found".
    private var emptyLogText: String {
        guard diagnostics.logOnlyThisPrinter else { return "The CUPS log is empty." }
        let others = diagnostics.otherLogLineCount
        guard others > 0 else { return "CUPS logged no warnings or errors for \(queue)." }
        return "CUPS logged nothing under the queue name \(queue). The log has \(others) other "
            + "\(others == 1 ? "line" : "lines"), about other or earlier printer queues or about no printer at all. "
            + "CUPS logs by queue name, so lines from an older queue of the same printer do not appear here."
    }
}

// MARK: - Technical

struct TechnicalView: View {
    let diagnostics: DiagnosticsViewModel
    let queue: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Technical").font(.title2.bold())
                Spacer()
                Button("Copy All", systemImage: "doc.on.doc") { copyToClipboard(allText) }
                    .disabled(diagnostics.technical.isEmpty)
                Button("Reload", systemImage: "arrow.clockwise") {
                    Task { await diagnostics.loadTechnical(queue: queue) }
                }
            }
            Text("Raw output of read-only CUPS commands for \(queue). Useful for support: Copy All and paste it into a message.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(diagnostics.technical) { section in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(section.title).font(.headline)
                        Spacer()
                        Button("Copy", systemImage: "doc.on.doc") { copyToClipboard(section.output) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Copy this output")
                    }
                    if !section.command.isEmpty {
                        Text(section.command)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Text(section.output.trimmingCharacters(in: .newlines))
                        .font(.caption.monospaced())
                        .foregroundStyle(section.failed ? .red : .primary)
                }
                .textSelection(.enabled)
                .padding(.vertical, 4)
            }
        }
        .padding()
        .task(id: queue) { await diagnostics.loadTechnical(queue: queue) }
    }

    private var allText: String {
        diagnostics.technical.map { section in
            ["== \(section.title)", section.command, section.output].filter { !$0.isEmpty }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}
