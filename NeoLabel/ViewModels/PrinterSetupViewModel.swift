//
//  PrinterSetupViewModel.swift
//  NeoLabel
//
//  State of the "Add Printer" sheet, also used to change the connection
//  and driver of an existing queue (same device list, same driver picker).
//

import Foundation
import Observation

@Observable
final class PrinterSetupViewModel: Identifiable {
    enum Mode: Equatable {
        case add
        /// Existing queue with its current URI and printer-make-and-model.
        case change(queue: String, currentURI: String?, currentDriverName: String?)
    }

    /// Vendor driver lists can have thousands of entries; a Form stays fast with 100.
    static let maxDriverRows = 100

    let mode: Mode

    // MARK: Device (connection)
    var devices: [DiscoveredDevice] = []
    var isScanning = false
    var selectedDeviceURI: String? {
        didSet { suggestNameIfUnedited(); suggestDriverIfUnpicked() }
    }
    var manualURI = "" {
        didSet { suggestNameIfUnedited(); suggestDriverIfUnpicked() }
    }

    // MARK: Driver
    /// `lpinfo -l -m`, read once per sheet and filtered in memory.
    var drivers: [DriverModel] = []
    var isLoadingDrivers = false
    var driverSearch = ""
    /// Naming: a "driver" here is the value for `lpadmin -m` (`DriverModel.name`,
    /// e.g. "everywhere" or a PPD path); a "driver name" is the readable
    /// `printer-make-and-model`; a `DriverModel` is one driver from `lpinfo -l -m`.
    var selectedDriver: String?
    /// Add mode: the driver picked automatically for the device. It follows
    /// the device until the user picks a driver themselves.
    private(set) var suggestedDriver: String?
    /// Change mode: the driver matched to the current make-and-model, if any.
    private(set) var initialDriver: String?

    // MARK: Name and result
    var name = ""
    private var lastSuggestedName = ""
    var isWorking = false
    var errorMessage: String?
    /// Errors from loading the window's lists (lpinfo -v, lpinfo -m). Kept apart
    /// from `errorMessage`, so they neither overwrite each other nor vanish on submit.
    private(set) var scanError: String?
    private(set) var driversError: String?
    var loadErrors: [String] { [scanError, driversError].compactMap { $0 } }
    var queueCheck: QueueCheck?

    private let service: PrinterService
    /// Called after lpadmin ran, so the main window can refresh and select the queue.
    private let onFinished: (String) async -> Void

    init(mode: Mode, service: PrinterService, onFinished: @escaping (String) async -> Void) {
        self.mode = mode
        self.service = service
        self.onFinished = onFinished
        if case .change(let queue, let currentURI, _) = mode {
            name = queue
            selectedDeviceURI = currentURI
        }
    }

    // MARK: - Derived values

    var isChangeMode: Bool { mode != .add }

    /// A typed URI wins over the selected device.
    var uri: String {
        let typed = manualURI.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? (selectedDeviceURI ?? "") : typed
    }

    var connectionType: ConnectionType { ConnectionType(deviceURI: uri.isEmpty ? nil : uri) }

    /// Shown under the device list for ipp://, http://, socket:// and lpd://.
    var unencryptedWarning: String? { LPAdmin.unencryptedWarning(for: uri) }

    /// Shown under the device list for ipp://address without a path.
    var missingPathHint: String? { LPAdmin.missingPathHint(for: uri) }

    var driverlessDrivers: [DriverModel] { drivers.filter(\.isDriverless) }

    /// Everything that is neither "everywhere" nor driverless, filtered by the search text.
    var matchingVendorDrivers: [DriverModel] {
        let search = driverSearch.trimmingCharacters(in: .whitespaces)
        return drivers.filter { driver in
            driver.name != DriverModel.everywhere.name && !driver.isDriverless
                && (search.isEmpty
                    || driver.makeAndModel.localizedCaseInsensitiveContains(search)
                    || driver.name.localizedCaseInsensitiveContains(search))
        }
    }

    var visibleVendorDrivers: [DriverModel] {
        Array(matchingVendorDrivers.prefix(Self.maxDriverRows))
    }

    /// The exact lpadmin arguments the button will run (nil if nothing to do yet).
    var arguments: [String]? {
        switch mode {
        case .add:
            guard !uri.isEmpty, let model = selectedDriver else { return nil }
            return LPAdmin.addArguments(name: name, uri: uri, model: model)
        case .change(let queue, _, _):
            guard let change = pendingChange else { return nil }
            return LPAdmin.changeArguments(name: queue, uri: change.uri, model: change.model)
        }
    }

    /// Change mode: what differs from the queue now. Nil means "keep as is";
    /// the whole value is nil when nothing changed. Used for the preview and
    /// for submit, so both always agree.
    var pendingChange: (uri: String?, model: String?)? {
        guard case .change(_, let currentURI, _) = mode else { return nil }
        var newURI = uri.isEmpty || uri == currentURI ? nil : uri
        let newModel = selectedDriver == initialDriver ? nil : selectedDriver
        guard newURI != nil || newModel != nil else { return nil }
        // `lpadmin -m everywhere` needs -v, even if the URI stays the same.
        if newModel == DriverModel.everywhere.name, newURI == nil, !uri.isEmpty { newURI = uri }
        return (newURI, newModel)
    }

    /// Why a driver cannot work with the chosen device, or nil.
    func unsupportedReason(for model: String?) -> String? {
        LPAdmin.unsupportedReason(model: model, uri: uri)
    }

    /// The reason the selected driver is blocked, shown above the buttons.
    var selectedDriverProblem: String? {
        unsupportedReason(for: selectedDriver)
    }

    var commandPreview: String {
        guard let arguments else {
            return isChangeMode ? "Nothing changed yet." : "Choose a device and a driver."
        }
        return CommandResult.displayCommand(LPAdmin.path, arguments)
    }

    /// Shown in green after lpadmin succeeded and every check passed.
    var successMessage: String? {
        guard errorMessage == nil, queueCheck?.isVerified == true else { return nil }
        return isChangeMode
            ? "Printer \"\(name)\" was changed and verified."
            : "Printer \"\(name)\" was added and verified."
    }

    /// After lpadmin ran, a popup shows the outcome. On success its OK button
    /// closes the window; on failure the window stays open with the details.
    var showingOutcome = false

    var outcomeTitle: String {
        if successMessage != nil { return isChangeMode ? "Printer Changed" : "Printer Added" }
        return isChangeMode ? "Printer Not Changed" : "Printer Not Added"
    }

    var outcomeMessage: String {
        if let successMessage { return "✓ " + successMessage }
        let details = [errorMessage].compactMap { $0 } + (queueCheck?.problems ?? [])
        return "✗ " + (details.isEmpty ? "lpadmin finished, but the queue could not be verified." : details.joined(separator: "\n"))
    }

    /// After lpadmin ran once (`queueCheck` is set) the sheet is done: a second
    /// "Add" would only fail with "already exists" and hide the first result.
    var canSubmit: Bool {
        arguments != nil && !isWorking && queueCheck == nil && selectedDriverProblem == nil
            && !(mode == .add && name.isEmpty)
    }

    // MARK: - Actions

    func scanDevices() async {
        isScanning = true
        defer { isScanning = false }
        do {
            devices = try await service.discoverDevices()
            scanError = nil
        } catch {
            scanError = "Device scan failed: " + error.localizedDescription
        }
    }

    func loadDrivers() async {
        isLoadingDrivers = true
        defer { isLoadingDrivers = false }
        do {
            drivers = try await service.availableDrivers()
            preselectCurrentDriver()
            suggestDriverIfUnpicked()
            driversError = nil
        } catch {
            driversError = "Loading drivers failed: " + error.localizedDescription
        }
    }

    /// Runs lpadmin, then shows the read-back check. Validation happens in the service.
    func submit() async {
        guard canSubmit else { return }
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        queueCheck = nil

        // Read the inputs once: the values the preview showed are the values that run.
        let queue = name
        let uri = uri
        let model = selectedDriver ?? ""
        let change = pendingChange
        do {
            if mode == .add {
                queueCheck = try await service.addPrinter(name: queue, uri: uri, model: model)
            } else if let change {
                queueCheck = try await service.changeQueue(name: queue, uri: change.uri, model: change.model)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        // Also after an error: reload the main list, so it never shows an outdated state.
        await onFinished(queue)
        showingOutcome = true
    }

    // MARK: - Helpers

    /// Fills the name from the device, until the user types their own.
    private func suggestNameIfUnedited() {
        guard mode == .add, name == lastSuggestedName, !uri.isEmpty else { return }
        lastSuggestedName = LPAdmin.suggestedName(for: uri)
        name = lastSuggestedName
    }

    /// Add mode: suggest a driver from the device name, unless the user has
    /// picked one (anything other than the last suggestion).
    private func suggestDriverIfUnpicked() {
        guard mode == .add, selectedDriver == suggestedDriver else { return }
        suggestedDriver = uri.isEmpty ? nil : LPAdmin.suggestedDriver(for: uri, in: drivers)
        selectedDriver = suggestedDriver
    }

    /// The suggested driver, for its own row at the top of the driver list,
    /// so it is visible even when a search hides it.
    var suggestedDriverEntry: DriverModel? {
        guard let suggestedDriver else { return nil }
        return suggestedDriver == DriverModel.everywhere.name
            ? .everywhere
            : drivers.first { $0.name == suggestedDriver }
    }

    /// Change mode: select the current driver only if its name matches exactly,
    /// and only if the user has not picked a driver while the list was loading.
    private func preselectCurrentDriver() {
        guard case .change(_, _, let currentDriverName) = mode, let currentDriverName else { return }
        initialDriver = drivers.first {
            $0.makeAndModel.caseInsensitiveCompare(currentDriverName) == .orderedSame
        }?.name
        if selectedDriver == nil {
            selectedDriver = initialDriver
        }
    }
}
