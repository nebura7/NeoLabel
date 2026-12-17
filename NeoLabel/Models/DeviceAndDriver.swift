//
//  DeviceAndDriver.swift
//  NeoLabel
//
//  The two independent parts of a CUPS queue: how it connects (device URI)
//  and how jobs are converted for it (driver / model). Also `QueueCheck`, the
//  result of reading a queue back after adding or changing it.
//

import Foundation

/// One line of `lpinfo -v`, e.g. `direct usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX`.
nonisolated struct DiscoveredDevice: Identifiable, Equatable, Sendable {
    /// "direct" (USB), "network", "serial", ...
    let deviceClass: String
    let uri: String

    var id: String { uri }
    var connectionType: ConnectionType { ConnectionType(deviceURI: uri) }

    /// URI without the "%20" encoding, easier to read in a list.
    var displayName: String { Redaction.hidingPasswords(uri.removingPercentEncoding ?? uri) }
}

/// One driver from `lpinfo -l -m`, e.g. name `everywhere`, make and model `IPP Everywhere`.
nonisolated struct DriverModel: Identifiable, Equatable, Sendable {
    /// What `lpadmin -m` expects: "everywhere", "drv:///sample.drv/dymo.ppd", ...
    let name: String
    /// Human readable description, also what `printer-make-and-model` shows later.
    let makeAndModel: String

    var id: String { name }

    static let everywhere = DriverModel(name: "everywhere", makeAndModel: "IPP Everywhere")

    /// Driverless entries other than "everywhere" (shown in their own group).
    var isDriverless: Bool {
        let text = (name + " " + makeAndModel).lowercased()
        return name != Self.everywhere.name && (text.contains("driverless") || text.contains("airprint"))
    }
}

/// Outcome of the checks after adding or changing a queue.
nonisolated struct QueueCheck: Equatable, Sendable {
    /// Things that did not match. Empty means verified.
    var problems: [String] = []
    /// Neutral facts worth showing, e.g. the driver name CUPS now reports.
    var notes: [String] = []

    var isVerified: Bool { problems.isEmpty }
}
