//
//  CUPSParser.swift
//  NeoLabel
//
//  Pure functions that turn CUPS tool output (run with LC_ALL=C) into data.
//  No side effects, so they are easy to test with fixture text.
//

import Foundation

/// Status line of one queue from `lpstat -p`.
nonisolated struct QueueStatus: Equatable, Sendable {
    let status: PrinterStatus
    let detail: String
}

nonisolated enum CUPSParser {

    /// `lpstat -e`: one queue name per line.
    static func queueNames(from output: String) -> [String] {
        nonEmptyLines(output).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// `lpstat -l -e`: "<name> <type> <uri> [<device uri>]". Returns the
    /// printers macOS only found on the network (type other than "permanent"),
    /// with the printer's own network address. Example line:
    ///   Brother_Label_Printer_QL_820NWB network none ipp://Brother%20Label%20Printer%20QL-820NWB._ipp._tcp.local./
    static func networkPrinters(from output: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in nonEmptyLines(output) {
            let parts = line.split(separator: " ")
            guard parts.count >= 3, parts[1] != "permanent" else { continue }
            result[String(parts[0])] = String(parts[parts.count - 1])
        }
        return result
    }

    /// `lpstat -p`. Example lines:
    ///   printer Brother_QL is idle.  enabled since Wed Dec  2 17:20:52 2026
    ///   printer Brother_QL now printing Brother_QL-12.  enabled since ...
    ///   printer Brother_QL disabled since Wed Dec  2 ... -
    ///   	reason text (indented line belonging to the printer above)
    static func queueStatuses(from output: String) -> [String: QueueStatus] {
        var result: [String: QueueStatus] = [:]
        var lastQueue: String?

        for line in nonEmptyLines(output) {
            // Indented lines continue the previous printer (e.g. a disabled reason).
            if line.first == " " || line.first == "\t" {
                if let queue = lastQueue, let previous = result[queue] {
                    let detail = previous.detail + " " + collapseSpaces(line)
                    result[queue] = QueueStatus(status: previous.status, detail: detail)
                }
                continue
            }
            guard line.hasPrefix("printer ") else { continue }

            let rest = line.dropFirst("printer ".count)
            let name = String(rest.prefix { $0 != " " })
            let detail = collapseSpaces(String(rest.dropFirst(name.count)))
            result[name] = QueueStatus(status: status(fromDetail: detail), detail: detail)
            lastQueue = name
        }
        return result
    }

    /// `lpstat -v`: "device for <queue>: <uri>".
    static func deviceURIs(from output: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in nonEmptyLines(output) where line.hasPrefix("device for ") {
            let rest = line.dropFirst("device for ".count)
            guard let separator = rest.range(of: ": ") else { continue }
            let name = String(rest[..<separator.lowerBound])
            let uri = String(rest[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
            result[name] = uri
        }
        return result
    }

    /// `lpstat -d`: "system default destination: <queue>" or "no system default destination".
    static func defaultQueue(from output: String) -> String? {
        let prefix = "system default destination: "
        for line in nonEmptyLines(output) where line.hasPrefix(prefix) {
            return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// `lpoptions -p <queue> -l`. One line per option:
    ///   Key/Label: choice1 *currentChoice choice3 Custom.WIDTHxHEIGHT
    static func settings(from output: String) -> [PrinterSetting] {
        nonEmptyLines(output).compactMap(setting(fromLine:))
    }

    static func setting(fromLine line: String) -> PrinterSetting? {
        // The label can contain spaces ("Media Size"), choices cannot.
        guard let separator = line.range(of: ": ") else { return nil }
        let namePart = line[..<separator.lowerBound]
        let choicesPart = line[separator.upperBound...]

        let key: String
        let label: String
        if let slash = namePart.firstIndex(of: "/") {
            key = String(namePart[..<slash])
            label = String(namePart[namePart.index(after: slash)...])
        } else {
            key = String(namePart)
            label = key
        }
        guard !key.isEmpty else { return nil }

        var choices: [String] = []
        var current: String?

        for token in choicesPart.split(whereSeparator: \.isWhitespace) {
            var value = String(token)
            let isCurrent = value.hasPrefix("*")
            if isCurrent { value.removeFirst() }

            if value.hasPrefix("Custom.") {
                // Custom sizes need width/height input, which the app does not support: not a
                // choice, but kept as current value so the UI can say "Custom size".
                if isCurrent { current = value }
                continue
            }
            choices.append(value)
            if isCurrent { current = value }
        }

        return PrinterSetting(key: key, label: label, choices: choices,
                              currentValue: current)
    }

    /// `lpoptions -p <queue>` (without -l): space separated `key=value` pairs.
    /// Values may be quoted ('Brother QL-820NWB') or escape spaces with a backslash.
    static func attributes(from output: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var readingValue = false
        var quote: Character?
        var escaped = false

        func finishPair() {
            if !key.isEmpty { result[key] = value }
            key = ""
            value = ""
            readingValue = false
        }

        for char in output {
            if escaped {
                readingValue ? value.append(char) : key.append(char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if let open = quote {
                if char == open { quote = nil } else { value.append(char) }
            } else if (char == "'" || char == "\"") && readingValue {
                quote = char
            } else if char.isWhitespace {
                finishPair()
            } else if char == "=" && !readingValue {
                readingValue = true
            } else {
                readingValue ? value.append(char) : key.append(char)
            }
        }
        finishPair()
        return result
    }

    /// `lpinfo -v`: "<class> <uri>". Lines without "://" ("network ipp") only
    /// name an available backend, not a real device, so they are skipped.
    static func devices(from output: String) -> [DiscoveredDevice] {
        nonEmptyLines(output).compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, parts[1].contains("://") else { return nil }
            return DiscoveredDevice(deviceClass: String(parts[0]),
                                    uri: parts[1].trimmingCharacters(in: .whitespaces))
        }
    }

    /// `lpinfo -l -m`: one block per driver.
    ///   Model:  name = Library/Printers/PPDs/Contents/Resources/Brother QL-820NWB CUPS.gz
    ///           natural_language = en
    ///           make-and-model = Brother QL-820NWB CUPS
    ///           device-id = MFG: Brother;MDL: QL-820NWB;
    /// The short `lpinfo -m` puts name and description on one line, separated by
    /// a space, but names can contain spaces, so the long form is used.
    static func drivers(from output: String) -> [DriverModel] {
        var drivers: [DriverModel] = []
        for line in nonEmptyLines(output) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("Model:"), let start = text.range(of: "name = ") {
                let name = String(text[start.upperBound...])
                drivers.append(DriverModel(name: name, makeAndModel: name))
            } else if text.hasPrefix("make-and-model = "), let driver = drivers.popLast() {
                let model = String(text.dropFirst("make-and-model = ".count))
                drivers.append(DriverModel(name: driver.name, makeAndModel: model))
            }
        }
        return drivers
    }

    /// Readable names of option choices from a queue's PPD file. A choice line is
    ///   *PageSize w79h252/30252 Address: "<</PageSize[79 252]...>>setpagedevice"
    /// -> ["PageSize": ["w79h252": "30252 Address"]].
    /// Other lines (*OpenUI, *de.Translation, ...) also match the pattern, but
    /// their keys are never looked up, so they do no harm.
    static func choiceLabels(fromPPD text: String) -> [String: [String: String]] {
        var result: [String: [String: String]] = [:]
        for line in nonEmptyLines(text) where line.hasPrefix("*") {
            let body = line.dropFirst()
            guard let space = body.firstIndex(of: " "),
                  let slash = body[space...].firstIndex(of: "/"),
                  let colon = body[slash...].firstIndex(of: ":") else { continue }
            let key = String(body[..<space])
            let choice = String(body[body.index(after: space)..<slash])
            let label = body[body.index(after: slash)..<colon].trimmingCharacters(in: .whitespaces)
            guard !choice.isEmpty, !choice.contains(" "), !label.isEmpty else { continue }
            result[key, default: [:]][choice] = label
        }
        return result
    }

    /// `*APPrinterIconPath: "/Library/Printers/DYMO/Icons/LW450T.icns"` -> the path.
    /// Only absolute paths to .icns files are accepted.
    static func iconPath(fromPPD text: String) -> String? {
        for line in nonEmptyLines(text) where line.hasPrefix("*APPrinterIconPath:") {
            let path = line.dropFirst("*APPrinterIconPath:".count)
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            guard path.hasPrefix("/"), path.lowercased().hasSuffix(".icns") else { return nil }
            return path
        }
        return nil
    }

    /// `lpstat -o <queue>`, one job per line:
    ///   DYMO_LabelWriter_450_Turbo-12  user  1024  Mon Dec 14 10:00:00 2026
    static func jobs(from output: String) -> [PrintJob] {
        nonEmptyLines(output).compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 4, let size = Int(parts[2]) else { return nil }
            return PrintJob(id: parts[0], user: parts[1], size: size,
                            submitted: parts[3...].joined(separator: " "))
        }
    }

    /// The CUPS error log, newest line last. With a queue, only lines that
    /// mention it (CUPS writes the queue name into its messages).
    static func logLines(from text: String, queue: String?, limit: Int) -> [String] {
        let lines = nonEmptyLines(text).filter { line in
            guard let queue else { return true }
            return line.contains(queue)
        }
        return Array(lines.suffix(limit))
    }

    // MARK: - Helpers

    private static func status(fromDetail detail: String) -> PrinterStatus {
        if detail.hasPrefix("is idle") { return .idle }
        if detail.hasPrefix("now printing") { return .printing }
        if detail.hasPrefix("disabled") { return .disabled }
        return .unknown
    }

    private static func nonEmptyLines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// lpstat pads with double spaces ("idle.  enabled"); one space reads better.
    private static func collapseSpaces(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
