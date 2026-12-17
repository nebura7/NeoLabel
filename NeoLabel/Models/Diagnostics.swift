//
//  Diagnostics.swift
//  NeoLabel
//
//  Data for the Troubleshooting, CUPS Log and Technical modes: printer alerts
//  in plain language, waiting print jobs, and raw command output.
//

import Foundation

/// One entry of `printer-state-reasons`, e.g. "media-empty-error", explained.
nonisolated struct PrinterAlert: Identifiable, Equatable, Sendable {
    enum Severity: Equatable, Sendable {
        case error, warning, info
    }

    /// The keyword as CUPS reports it, e.g. "media-empty-error".
    let keyword: String
    let severity: Severity
    let title: String
    let explanation: String

    var id: String { keyword }

    /// `printer-state-reasons=media-empty-error,cover-open-warning` -> two alerts.
    /// "none" means no alert. Some drivers also put text such as "ERROR:" there;
    /// that is not a keyword and says nothing, so it is left out.
    static func alerts(fromStateReasons value: String?) -> [PrinterAlert] {
        guard let value else { return [] }
        return value.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "none" && isKeyword($0) }
            .map(alert(for:))
    }

    /// IPP keywords are lowercase letters, digits, "-", "_" and ".".
    static func isKeyword(_ text: String) -> Bool {
        text.allSatisfy { ($0.isLetter && $0.isLowercase) || $0.isNumber || "-_.".contains($0) }
    }

    /// IPP adds "-error", "-warning" or "-report" to a reason. The suffix gives the
    /// severity, the rest is looked up in `explanations`.
    static func alert(for keyword: String) -> PrinterAlert {
        var base = keyword
        var severity = Severity.warning
        for (suffix, level) in [("-error", Severity.error), ("-warning", .warning), ("-report", .info)]
        where keyword.hasSuffix(suffix) {
            base = String(keyword.dropLast(suffix.count))
            severity = level
        }
        if let (title, explanation) = explanations[base] {
            return PrinterAlert(keyword: keyword, severity: severity, title: title, explanation: explanation)
        }
        return PrinterAlert(keyword: keyword, severity: severity, title: keyword,
                            explanation: "The printer or CUPS reported \"\(keyword)\". Search for this word in the printer's manual or on the maker's website.")
    }

    /// Common IPP and CUPS reasons (RFC 8011 and CUPS), in plain language.
    static let explanations: [String: (String, String)] = [
        "offline": ("Printer offline",
                    "The printer was not reachable the last time CUPS tried: switched off, unplugged, asleep or not on the network. For USB printers this message often stays until the next print job, even if the printer is back."),
        "media-empty": ("Out of labels", "Insert a new label roll."),
        "media-low": ("Labels running low", "The label roll will be empty soon."),
        "media-needed": ("Labels needed", "Load labels, or the size the print job asks for."),
        "media-jam": ("Label jam", "A label is stuck. Open the printer, remove the stuck label and load the roll again."),
        "cover-open": ("Cover open", "Close the printer's cover."),
        "door-open": ("Door open", "Close the printer's door or cover."),
        "input-tray-missing": ("Label roll missing", "The roll or its holder is not inserted."),
        "output-area-full": ("Output full", "Remove the printed labels."),
        "paused": ("Printer stopped", "The printer was stopped in CUPS and does not print. Use \"Resume Printer\" below."),
        "connecting-to-device": ("Connecting", "CUPS is connecting to the printer."),
        "spool-area-full": ("No room for print jobs", "The printer's memory or the Mac's disk is full. Cancel waiting jobs and switch the printer off and on. If that does not help, free some disk space on the Mac."),
        "cups-missing-filter": ("Driver part missing", "A part of the printer driver is missing, so CUPS cannot convert print jobs. Install the printer driver again or choose another driver."),
        "cups-insecure-filter": ("Driver part not trusted", "A part of the printer driver has unsafe file permissions, so CUPS does not use it. Install the printer driver again."),
        "cups-waiting-for-job-completed": ("Finishing a job", "CUPS is waiting for the printer to finish the last job."),
        "marker-supply-low": ("Supply low", "Ink, ribbon or toner is running low."),
        "marker-supply-empty": ("Supply empty", "Ink, ribbon or toner is empty."),
        "other": ("Other problem", "The printer reports a problem without saying which. Look at the printer's display or lights."),
    ]
}

/// One line of `lpstat -o`, a job that is waiting or printing.
nonisolated struct PrintJob: Identifiable, Equatable, Sendable {
    /// e.g. "DYMO_LabelWriter_450_Turbo-12"
    let id: String
    let user: String
    /// Bytes
    let size: Int
    /// As lpstat prints it, e.g. "Mon Dec 14 10:00:00 2026".
    let submitted: String
}

/// One block of the Technical mode: a command and what it printed.
nonisolated struct TechnicalSection: Identifiable, Equatable, Sendable {
    let title: String
    /// Shown above the output, e.g. "/usr/bin/lpoptions -p DYMO". Empty for file reads.
    let command: String
    /// The output, or the error if the command failed.
    let output: String
    let failed: Bool

    var id: String { title }
}
