//
//  PrinterSettingsViewModel.swift
//  NeoLabel
//
//  Holds everything the screen shows and turns button presses into
//  PrinterService calls. Runs on the main actor (project default).
//

import Foundation
import Observation

@Observable
final class PrinterSettingsViewModel {
    /// The green "Applied and verified" line appears under the row that was
    /// changed last; `lastVerifiedKey` names that row by its option key, such
    /// as "PageSize". "Set as Default" is not a driver option, so it uses this
    /// made-up key instead, written so that no real driver option is called that.
    static let defaultPrinterKey = "__default_printer__"

    // MARK: - State shown by the views

    var printers: [Printer] = []
    private(set) var selectedQueue: String?
    var settings: [PrinterSetting] = []
    /// Readable driver of the selected queue (`printer-make-and-model`), e.g.
    /// "DYMO LabelWriter 450 Turbo". Not the value passed to `lpadmin -m`.
    var driverName: String?
    /// True while a command runs. Views disable controls so writes do not overlap.
    var isBusy = false
    var errorMessage: String?
    var lastVerification: VerificationResult?
    /// Which setting row the verification result belongs to.
    var lastVerifiedKey: String?
    /// lp's answer after a test print, e.g. "request id is Q-12 (1 file(s))".
    var testPrintMessage: String?
    /// The open "Add Printer" / "Change Connection and Driver" sheet, nil when closed.
    var setupModel: PrinterSetupViewModel?

    private let service: PrinterService

    // MARK: - Show/Hide (app preference only, CUPS is not changed)

    static let hiddenQueuesKey = "hiddenQueues"
    /// Queue names the user hid in NeoLabel. Stored in UserDefaults.
    private(set) var hiddenQueues: Set<String>
    /// When true, hidden printers are listed too (greyed out).
    private(set) var showHidden = false
    @ObservationIgnored private let defaults: UserDefaults

    /// `defaults` is injectable so tests do not touch the real preferences.
    init(service: PrinterService, defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
        hiddenQueues = Set(defaults.stringArray(forKey: Self.hiddenQueuesKey) ?? [])
    }

    /// What the sidebar lists.
    var visiblePrinters: [Printer] {
        Self.visiblePrinters(printers, hidden: hiddenQueues, showHidden: showHidden)
    }

    func isHidden(_ queue: String) -> Bool {
        hiddenQueues.contains(queue)
    }

    func setHidden(_ hidden: Bool, queue: String) async {
        if hidden { hiddenQueues.insert(queue) } else { hiddenQueues.remove(queue) }
        defaults.set(hiddenQueues.sorted(), forKey: Self.hiddenQueuesKey)
        await keepSelectionVisible()
    }

    func toggleShowHidden() async {
        showHidden.toggle()
        await keepSelectionVisible()
    }

    static func visiblePrinters(_ printers: [Printer], hidden: Set<String>, showHidden: Bool) -> [Printer] {
        showHidden ? printers : printers.filter { !hidden.contains($0.queueName) }
    }

    /// If the selected printer is no longer listed, pick the next listed one
    /// below it, else the one above, so the selection never just vanishes.
    static func selectionAfterFiltering(current: String?, all: [Printer], visible: [Printer]) -> String? {
        let visibleNames = Set(visible.map(\.queueName))
        guard let current, !visibleNames.contains(current) else { return current }
        guard let index = all.firstIndex(where: { $0.queueName == current }) else {
            return visible.first?.queueName
        }
        let below = all[(index + 1)...].first { visibleNames.contains($0.queueName) }
        let above = all[..<index].last { visibleNames.contains($0.queueName) }
        return (below ?? above)?.queueName
    }

    private func keepSelectionVisible() async {
        let next = Self.selectionAfterFiltering(current: selectedQueue, all: printers, visible: visiblePrinters)
        if next != selectedQueue {
            await select(next)
        }
    }

    var selectedPrinter: Printer? {
        printers.first { $0.queueName == selectedQueue }
    }

    /// Current media size, readable, for the test print confirmation.
    var currentMediaSizeText: String {
        guard let setting = settings.first(where: { $0.key == "PageSize" }),
              let value = setting.currentValue else { return "printer default" }
        return Self.displayValue(value, of: setting)
    }

    // MARK: - Display text for option values

    /// What the UI shows for a choice. Only the text changes; the raw value is
    /// what goes to lpoptions. Order: readable name from the PPD, then the app's own
    /// formatting, then the raw value.
    static func displayValue(_ value: String, of setting: PrinterSetting) -> String {
        if value.isEmpty { return "Not set" }
        if value.hasPrefix("Custom.") { return "Custom size" }
        let label = setting.choiceLabels[value]
        if setting.key == "PageSize" { return MediaSize.displayName(for: value, label: label) }
        return label ?? OptionValueNames.displayName(for: value, key: setting.key)
    }

    /// Display text for a value of the option `key` of the selected printer
    /// (used by "Printer still reports ..." after a write).
    func displayValue(_ value: String, key: String) -> String {
        guard let setting = settings.first(where: { $0.key == key }) else { return value }
        return Self.displayValue(value, of: setting)
    }

    // MARK: - Actions

    /// Reloads printers and the settings of the selected printer.
    func refresh() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        errorMessage = nil
        await reloadPrinters()
        await reloadSettings()
    }

    func select(_ queue: String?) async {
        guard queue != selectedQueue else { return }
        setSelection(queue)
        await reloadSettings()
    }

    /// Picker changed: write, verify, then show what the printer now reports.
    func change(_ setting: PrinterSetting, to value: String) async {
        guard let queue = selectedQueue, value != setting.currentValue, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        do {
            let result = try await service.changeSetting(queue: queue, key: setting.key, value: value)
            // The user may have clicked another printer while lpoptions ran.
            if selectedQueue == queue {
                lastVerification = result
                lastVerifiedKey = setting.key
            }
            actionResult = Self.result(of: result, setting: setting)
        } catch {
            actionResult = .failed("\(setting.label) Not Changed", error)
        }
        await reloadSettings()
    }

    func makeSelectedDefault() async {
        guard let queue = selectedQueue, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        do {
            let result = try await service.makeDefault(queue: queue)
            if selectedQueue == queue {
                lastVerification = result
                lastVerifiedKey = Self.defaultPrinterKey
            }
            switch result {
            case .verified:
                actionResult = ActionResult(succeeded: true, title: "Default Printer Set",
                                            message: "\(queue) is now the default printer. CUPS confirms it.")
            case .mismatch(_, let actual):
                actionResult = ActionResult(succeeded: false, title: "Default Printer Not Set",
                                            message: "CUPS still reports \(actual.isEmpty ? "no default printer" : actual) as the default.")
            }
        } catch {
            actionResult = .failed("Default Printer Not Set", error)
        }
        await reloadPrinters()
    }

    /// The view asks for confirmation before calling this (labels cost money).
    func printTestLabel() async {
        guard let queue = selectedQueue, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        do {
            let answer = try await service.printTestLabel(queue: queue)
            if selectedQueue == queue {
                testPrintMessage = answer.isEmpty ? "Test label sent." : "Sent: \(answer)"
            }
            actionResult = ActionResult(succeeded: true, title: "Test Label Sent",
                                        message: answer.isEmpty ? "CUPS accepted the job for \(queue)."
                                                                : "CUPS accepted the job for \(queue): \(answer)")
        } catch {
            actionResult = .failed("Test Label Not Sent", error)
        }
    }

    // MARK: - Result popup

    /// Shown as a popup after every action, so each one ends with a clear
    /// success or failure. Load errors (refresh) still use the red banner.
    var actionResult: ActionResult?

    static func result(of verification: VerificationResult, setting: PrinterSetting) -> ActionResult {
        switch verification {
        case .verified(let value):
            ActionResult(succeeded: true, title: "\(setting.label) Changed",
                         message: "\(setting.label) is now \(displayValue(value, of: setting)). The printer reports the new value.")
        case .mismatch(let expected, let actual):
            ActionResult(succeeded: false, title: "\(setting.label) Not Changed",
                         message: "The printer still reports \(displayValue(actual, of: setting)) "
                                  + "(requested \(displayValue(expected, of: setting))).")
        }
    }

    // MARK: - Remove printer

    /// Shown in the confirmation, so the user sees exactly what runs.
    var removeCommand: String? {
        selectedQueue.map { ([LPAdmin.path] + LPAdmin.removeArguments(name: $0)).joined(separator: " ") }
    }

    /// Text of the confirmation popup: what is removed, what happens to jobs
    /// and the default printer, and the exact command.
    var removalWarning: String {
        guard let printer = selectedPrinter, let command = removeCommand else { return "" }
        var lines = ["Deletes the queue \(printer.queueName) for all apps on this Mac. "
                     + "Print jobs still waiting in it are cancelled."]
        if printer.isDefault {
            lines.append("It is the default printer; afterwards this Mac has no default printer until you set one.")
        }
        lines.append("The printer and its driver stay installed. You can add it again with Add Printer.")
        lines.append("Runs: \(command)")
        return lines.joined(separator: "\n\n")
    }

    /// The view asks for confirmation before calling this. Deletes the system
    /// queue with lpadmin -x, then selects another printer.
    func removeSelectedPrinter() async {
        guard let queue = selectedQueue, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        do {
            try await service.removePrinter(name: queue)
            // A removed queue no longer needs to be remembered as hidden.
            if hiddenQueues.remove(queue) != nil {
                defaults.set(hiddenQueues.sorted(), forKey: Self.hiddenQueuesKey)
            }
            actionResult = ActionResult(succeeded: true, title: "Printer Removed",
                                        message: "\(queue) was removed. CUPS no longer lists it.")
        } catch {
            actionResult = .failed("Printer Not Removed", error)
        }
        await reloadPrinters()
        await reloadSettings()
    }

    // MARK: - Add printer / change connection and driver

    func startAddPrinter() {
        setupModel = PrinterSetupViewModel(mode: .add, service: service) { [weak self] queue in
            await self?.showQueueAfterSetup(queue)
        }
    }

    func startChangeConnectionAndDriver() {
        guard let printer = selectedPrinter else { return }
        let mode = PrinterSetupViewModel.Mode.change(queue: printer.queueName,
                                                     currentURI: printer.deviceURI,
                                                     currentDriverName: driverName)
        setupModel = PrinterSetupViewModel(mode: mode, service: service) { [weak self] queue in
            await self?.showQueueAfterSetup(queue)
        }
    }

    /// Add Printer, with the network address of a printer macOS manages already filled in.
    func startInstallPermanently() {
        guard let printer = selectedPrinter, printer.isManagedByMacOS, let address = printer.deviceURI else { return }
        startAddPrinter()
        setupModel?.manualURI = address
    }

    /// After lpadmin: reload everything and show the new or changed queue.
    private func showQueueAfterSetup(_ queue: String) async {
        await reloadPrinters()
        if printers.contains(where: { $0.queueName == queue }) {
            setSelection(queue)
        }
        await reloadSettings()
    }

    // MARK: - Loading helpers (no busy check, called from the actions above)

    /// Changes the selection and forgets everything that belonged to the old
    /// printer, so no result or setting is ever shown for the wrong printer.
    private func setSelection(_ queue: String?) {
        selectedQueue = queue
        settings = []
        driverName = nil
        lastVerification = nil
        lastVerifiedKey = nil
        testPrintMessage = nil
    }

    /// Does not clear `errorMessage`, so an error from the action that called
    /// it stays visible. `refresh()` clears it before reloading.
    private func reloadPrinters() async {
        do {
            printers = try await service.loadPrinters()
            // Keep the selection if the queue still exists, otherwise pick a sensible one.
            let visible = visiblePrinters
            if selectedPrinter == nil || !visible.contains(where: { $0.queueName == selectedQueue }) {
                let next = visible.first(where: \.isDefault)?.queueName ?? visible.first?.queueName
                if next != selectedQueue { setSelection(next) }
            }
        } catch {
            // Keep the old list so the user still sees something; show the error.
            errorMessage = error.localizedDescription
        }
    }

    private func reloadSettings() async {
        guard let queue = selectedQueue else {
            settings = []
            driverName = nil
            return
        }
        do {
            let loadedSettings = try await service.loadSettings(queue: queue)
            // A late answer for a printer that is no longer selected is dropped.
            guard selectedQueue == queue else { return }
            settings = loadedSettings
        } catch {
            guard selectedQueue == queue else { return }
            settings = []
            driverName = nil
            errorMessage = error.localizedDescription
            return
        }
        // Separate, so a failed driver read keeps the settings that did load.
        do {
            let loadedDriver = try await service.loadDriver(queue: queue)
            guard selectedQueue == queue else { return }
            driverName = loadedDriver
        } catch {
            guard selectedQueue == queue else { return }
            driverName = nil
            errorMessage = "Could not read the driver of \(queue). " + error.localizedDescription
        }
    }
}

/// Outcome of one user action, shown as a popup.
nonisolated struct ActionResult: Equatable, Sendable {
    let succeeded: Bool
    let title: String
    let message: String

    static func failed(_ title: String, _ error: Error) -> ActionResult {
        ActionResult(succeeded: false, title: title, message: error.localizedDescription)
    }
}
