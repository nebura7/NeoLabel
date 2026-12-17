//
//  LPAdmin.swift
//  NeoLabel
//
//  Everything about the system changing `lpadmin` commands: input validation,
//  the exact argument arrays (add, change, remove), which driver fits which
//  connection, the driver suggested for a device, and readable explanations
//  of lpadmin errors. Pure functions, so tests can check every array and rule
//  before anything touches the system.
//

import Foundation

nonisolated enum LPAdmin {
    static let path = "/usr/sbin/lpadmin"

    /// Backends allowed for new or changed queues.
    static let allowedSchemes = ["ipp", "ipps", "ippusb", "usb", "dnssd", "lpd", "socket", "http", "https"]

    // MARK: - Argument arrays

    /// `lpadmin -p <name> -E -v <uri> -m <model>`. -E enables the queue and accepts jobs.
    static func addArguments(name: String, uri: String, model: String) -> [String] {
        ["-p", name, "-E", "-v", uri, "-m", model]
    }

    /// `lpadmin -p <name> [-v <uri>] [-m <model>]`. Only the parts that change.
    static func changeArguments(name: String, uri: String?, model: String?) -> [String] {
        var arguments = ["-p", name]
        if let uri { arguments += ["-v", uri] }
        if let model { arguments += ["-m", model] }
        return arguments
    }

    /// `lpadmin -x <name>`. Deletes the queue and any jobs still waiting in it.
    /// The driver and the printer itself are not touched.
    static func removeArguments(name: String) -> [String] {
        ["-x", name]
    }

    // MARK: - Validation

    /// CUPS allows more, but this simple set is safe in every tool and URL.
    static func validateName(_ name: String, existingQueues: [String]) throws {
        guard name.range(of: "^[A-Za-z0-9_-]{1,127}$", options: .regularExpression) != nil else {
            throw CUPSError.invalidInput("Name must be 1 to 127 letters, digits, _ or -.")
        }
        guard !name.hasPrefix("-") else {
            throw CUPSError.invalidInput("Name must not start with \"-\".")
        }
        // CUPS compares queue names without case.
        guard !existingQueues.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw CUPSError.invalidInput("A printer named \"\(name)\" already exists.")
        }
    }

    /// Schemes that send print data unencrypted over the network. Labels often
    /// carry names or patient data, so the setup sheet warns before using them.
    static let unencryptedSchemes = ["ipp", "http", "socket", "lpd"]

    static func unencryptedWarning(for uri: String) -> String? {
        let scheme = uri.prefix { $0 != ":" }.lowercased()
        guard uri.contains("://"), unencryptedSchemes.contains(scheme) else { return nil }
        return "\(scheme):// sends labels unencrypted over the network. Anyone on the same network "
            + "could read them. Prefer USB or ipps:// if the printer supports it, "
            + "or keep the printer on a separate network."
    }

    /// ipp://192.0.2.1 without a path: most network printers only answer on a
    /// path such as /ipp/print, and adding or printing then fails. Bonjour names
    /// ("._ipp._tcp.local./") have no path on purpose, so they get no hint.
    static func missingPathHint(for uri: String) -> String? {
        guard let url = URL(string: uri), let scheme = url.scheme?.lowercased(),
              ["ipp", "ipps", "http", "https"].contains(scheme),
              let host = url.host(), !host.contains("._tcp"),
              url.path().isEmpty || url.path() == "/" else { return nil }
        return "Most network printers expect a path after the address, usually /ipp/print "
            + "(for example \(scheme)://\(host)/ipp/print). Without it, adding or printing can fail."
    }

    static func validateURI(_ uri: String) throws {
        guard !uri.isEmpty else { throw CUPSError.invalidInput("Choose a device or enter a URI.") }
        guard !uri.hasPrefix("-") else { throw CUPSError.invalidInput("URI must not start with \"-\".") }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard uri.unicodeScalars.allSatisfy({ !forbidden.contains($0) }) else {
            throw CUPSError.invalidInput("URI must not contain spaces or control characters (use %20).")
        }
        guard let separator = uri.range(of: "://"),
              !uri[separator.upperBound...].isEmpty,
              allowedSchemes.contains(uri[..<separator.lowerBound].lowercased()) else {
            throw CUPSError.invalidInput("URI must look like scheme://address with scheme one of: "
                                         + allowedSchemes.joined(separator: ", ") + ".")
        }
    }

    /// Only "everywhere" or a model name that `lpinfo -m` returned. Never free text.
    static func validateModel(_ model: String, available: [DriverModel]) throws {
        guard !model.hasPrefix("-"),
              model == DriverModel.everywhere.name || available.contains(where: { $0.name == model }) else {
            throw CUPSError.invalidInput("Driver \"\(model)\" is not in the list from lpinfo -m.")
        }
    }

    // MARK: - Driver and connection

    /// IPP Everywhere asks the printer itself for its capabilities over IPP.
    /// Tested on this Mac: with `usb://` lpadmin fails ("Unable to connect to
    /// “DYMO:0”"), and without any -v it fails with "Unable to copy PPD file".
    static let ippSchemes = ["ipp", "ipps", "dnssd", "ippusb"]

    /// Why this driver cannot work with this device URI, or nil if it can.
    /// An empty URI gives nil: then nothing can be submitted anyway.
    static func unsupportedReason(model: String?, uri: String) -> String? {
        guard model == DriverModel.everywhere.name else { return nil }
        guard !uri.isEmpty else { return "IPP Everywhere needs the printer's device URI." }
        let scheme = uri.prefix { $0 != ":" }.lowercased()
        guard !ippSchemes.contains(scheme) else { return nil }
        return "IPP Everywhere needs an IPP connection (ipp, ipps, dnssd or ippusb). "
            + "This device is connected via \(ConnectionType(deviceURI: uri).displayName). Choose a vendor driver instead."
    }

    static func validateDriver(model: String, uri: String) throws {
        if let reason = unsupportedReason(model: model, uri: uri) {
            throw CUPSError.invalidInput(reason)
        }
    }

    // MARK: - Driver suggestion

    /// The printer name inside a device URI, e.g.
    /// "usb://DYMO/LabelWriter%20450%20Turbo?serial=X" -> "DYMO LabelWriter 450 Turbo",
    /// "dnssd://Brother%20QL-820NWBc._ipp._tcp.local./" -> "Brother QL-820NWBc".
    static func deviceName(for uri: String) -> String {
        var text = uri
        if let separator = text.range(of: "://") { text = String(text[separator.upperBound...]) }
        text = String(text.prefix { $0 != "?" })
        text = text.removingPercentEncoding ?? text
        if let bonjour = text.range(of: "._") { text = String(text[..<bonjour.lowerBound]) }
        return text.replacingOccurrences(of: "/", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// The best driver for a device: a vendor driver whose make-and-model
    /// appears in the device name (the longest such name wins, so
    /// "450 Turbo" beats "450"), else IPP Everywhere if the connection is
    /// IPP, else nil. A driver must contain the device's model number, so a
    /// generic "DYMO LabelWriter" is never suggested for a "LabelWriter 450".
    static func suggestedDriver(for uri: String, in drivers: [DriverModel]) -> String? {
        let device = tokens(deviceName(for: uri))
        let modelNumbers = device.filter { $0.contains(where: \.isNumber) }

        let best = drivers
            .filter { $0.name != DriverModel.everywhere.name && !$0.isDriverless }
            .map { (driver: $0, tokens: tokens($0.makeAndModel)) }
            .filter { candidate in
                !candidate.tokens.isEmpty
                    && contains(device, candidate.tokens)
                    && modelNumbers.allSatisfy { number in
                        candidate.tokens.contains { tokenMatches(device: number, driver: $0) }
                    }
            }
            .max { $0.tokens.count < $1.tokens.count }
        if let best { return best.driver.name }
        return unsupportedReason(model: DriverModel.everywhere.name, uri: uri) == nil ? DriverModel.everywhere.name : nil
    }

    /// Lowercase words of letters and digits: "QL-820NWBc" -> ["ql", "820nwbc"].
    private static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Equal, or the device adds one letter for a regional variant
    /// ("820nwbc" is a "820nwb").
    private static func tokenMatches(device: String, driver: String) -> Bool {
        device == driver
            || (device.count == driver.count + 1 && device.hasPrefix(driver) && device.last?.isLetter == true)
    }

    /// True if `part` appears in `whole` as consecutive words.
    private static func contains(_ whole: [String], _ part: [String]) -> Bool {
        guard part.count <= whole.count else { return false }
        return (0...(whole.count - part.count)).contains { start in
            zip(whole[start...], part).allSatisfy { tokenMatches(device: $0, driver: $1) }
        }
    }

    // MARK: - Error text

    /// lpadmin prints this on every PPD driver use, also on success. Only a warning.
    static let deprecationWarning = "Printer drivers are deprecated"

    /// stderr without the deprecation warning.
    static func cleanedOutput(_ stderr: String) -> String {
        stderr.split(whereSeparator: \.isNewline)
            .filter { !$0.contains(deprecationWarning) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A plain sentence for the messages seen from lpadmin on this Mac.
    static func explanation(for stderr: String) -> String {
        if stderr.contains("Unable to copy PPD file") {
            return "CUPS could not install the selected driver."
        }
        if stderr.contains("Unable to connect to") {
            return "lpadmin could not reach the printer to ask for its capabilities. "
                + "IPP Everywhere only works over a network or IPP over USB connection."
        }
        if stderr.contains("Unable to query printer") {
            return "The printer did not answer. Check that it is switched on and reachable at this address."
        }
        if stderr.localizedCaseInsensitiveContains("bad device-uri") || stderr.localizedCaseInsensitiveContains("bad printer uri") {
            return "CUPS does not accept this device URI."
        }
        return "lpadmin could not set up the printer queue."
    }

    // MARK: - Name suggestion

    /// A valid queue name from a device URI, e.g.
    /// "usb://DYMO/LabelWriter%20450%20Turbo?serial=X" -> "DYMO_LabelWriter_450_Turbo",
    /// "dnssd://Brother%20QL-820NWB._ipp._tcp.local./" -> "Brother_QL-820NWB".
    static func suggestedName(for uri: String) -> String {
        var text = uri
        if let separator = text.range(of: "://") { text = String(text[separator.upperBound...]) }
        text = String(text.prefix { $0 != "?" })            // drop "?serial=..."
        text = text.removingPercentEncoding ?? text
        if let bonjour = text.range(of: "._") {             // drop "._ipp._tcp.local."
            text = String(text[..<bonjour.lowerBound])
        }
        if !uri.lowercased().hasPrefix("usb") {             // network: host only, no "/ipp/print"
            text = String(text.prefix { $0 != "/" })
        }

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        let replaced = String(text.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let name = replaced.split(separator: "_").joined(separator: "_")    // no "__" or edge "_"
        let trimmed = String(name.drop { $0 == "-" }.prefix(127))
        return trimmed.isEmpty ? "New_Printer" : trimmed
    }
}
