//
//  Printer.swift
//  NeoLabel
//
//  One CUPS queue, built from the output of `lpstat -e -p -v -d`.
//

import Foundation

// Models are plain data. They are marked `nonisolated` because the project
// defaults to the main actor, but parsers and tests create them anywhere.

/// One printer queue as the app shows it in the sidebar.
nonisolated struct Printer: Identifiable, Equatable, Sendable {
    let queueName: String
    var status: PrinterStatus
    /// The rest of the `lpstat -p` line, e.g. "is idle. enabled since ...".
    var statusDetail: String
    /// From `lpstat -v`. Nil for printers that CUPS only discovered on the network.
    var deviceURI: String?
    var isDefault: Bool
    /// `printer-make-and-model`, e.g. "DYMO LabelWriter 450 Turbo". Nil if lpoptions gave none.
    var makeAndModel: String? = nil
    /// Picture of the printer from its driver (`.icns`), if the driver has one.
    var iconPath: String? = nil
    /// Title of the first error the printer reports in `printer-state-reasons`,
    /// e.g. "Other problem". lpstat still says "idle" then, so this is shown instead.
    var problem: String? = nil
    /// Found on the network, not installed. macOS creates a temporary queue for
    /// it while it is used and deletes it a minute later, so it cannot be
    /// removed or changed, only installed as a permanent printer.
    var isManagedByMacOS = false

    var id: String { queueName }

    /// The model is easier to recognise than a queue name with underscores.
    var displayName: String { makeAndModel ?? queueName }

    /// Derived from the URI so it can never disagree with it.
    var connectionType: ConnectionType { ConnectionType(deviceURI: deviceURI) }
}

nonisolated enum PrinterStatus: Equatable, Sendable {
    case idle
    case printing
    case disabled
    /// A printer found on the network that is not in use right now.
    case onNetwork
    /// lpstat did not report this queue.
    case unknown

    var displayName: String {
        switch self {
        case .idle: "Idle"
        case .printing: "Printing"
        case .disabled: "Disabled"
        case .onNetwork: "On the network"
        case .unknown: "Unknown"
        }
    }
}

nonisolated enum ConnectionType: Equatable, Sendable {
    case usb
    case ippOverUSB
    case ipp
    case ipps
    case lpd
    case socket
    case bluetooth
    case dnssd
    case other(String)
    case unknown

    /// The URI scheme (the part before ":") decides the connection type.
    init(deviceURI: String?) {
        guard let uri = deviceURI, let colon = uri.firstIndex(of: ":") else {
            self = .unknown
            return
        }
        let scheme = uri[..<colon].lowercased()
        switch scheme {
        case "usb": self = .usb
        case "ippusb": self = .ippOverUSB
        case "ipp": self = .ipp
        case "ipps": self = .ipps
        case "lpd": self = .lpd
        case "socket": self = .socket
        case "bluetooth": self = .bluetooth
        case "dnssd", "mdns": self = .dnssd
        default: self = .other(scheme)
        }
    }

    var displayName: String {
        switch self {
        case .usb: "USB"
        case .ippOverUSB: "USB (IPP over USB)"
        case .ipp: "Network (IPP)"
        case .ipps: "Network (IPPS)"
        case .lpd: "Network (LPD)"
        case .socket: "Network (Socket)"
        case .bluetooth: "Bluetooth"
        case .dnssd: "Network (Bonjour)"
        case .other(let scheme): "Other (\(scheme))"
        case .unknown: "Unknown"
        }
    }
}
