//
//  PrinterSetting.swift
//  NeoLabel
//
//  One option line from `lpoptions -p <queue> -l`.
//

import Foundation

/// Example source line: `PageSize/Media Size: 12x12mm *29x90mm Custom.WIDTHxHEIGHT`
nonisolated struct PrinterSetting: Identifiable, Equatable, Sendable {
    /// The CUPS key, used when writing (`-o PageSize=...`).
    let key: String
    /// The human readable label shown in the UI.
    let label: String
    /// All selectable values, without the `Custom.` entry.
    let choices: [String]
    /// The value marked with `*`. Nil if the driver marks none.
    let currentValue: String?
    /// Readable names of the choices from the queue's PPD, e.g. "w79h252" -> "30252 Address".
    /// Empty when the queue has no PPD. Only for display; CUPS gets the raw choice.
    var choiceLabels: [String: String] = [:]

    var id: String { key }

    /// True only when the printer currently uses a custom size, which the app cannot edit.
    var isCustomSizeSelected: Bool { currentValue?.hasPrefix("Custom.") == true }
}

/// Readable names for option values that drivers only report as codes.
/// Only the text in the UI changes; the raw value is still sent to CUPS.
nonisolated enum OptionValueNames {
    /// From the DYMO PPDs, e.g. lw450t.ppd.gz:
    /// `*DymoContinuousPaper 0/Disabled` and `*DymoContinuousPaper 1/Enabled`.
    static let names: [String: [String: String]] = [
        "DymoContinuousPaper": ["0": "Disabled", "1": "Enabled"],
    ]

    /// The readable name, or the raw value if none is known.
    static func displayName(for value: String, key: String) -> String {
        names[key]?[value] ?? value
    }
}

/// Result of reading a value back after writing it.
nonisolated enum VerificationResult: Equatable, Sendable {
    case verified(value: String)
    case mismatch(expected: String, actual: String)
}
