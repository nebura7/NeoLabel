//
//  PrinterSettingsView.swift
//  NeoLabel
//
//  Right side: "Printer Overview" card and "Printer Settings" list.
//

import SwiftUI

struct PrinterSettingsView: View {
    let viewModel: PrinterSettingsViewModel
    let printer: Printer
    @State private var confirmingTestPrint = false

    var body: some View {
        Form {
            overviewSection
            connectionSection
            settingsSection
        }
        .formStyle(.grouped)
    }

    // MARK: - Overview

    /// Only what no other section shows: connection, driver and the options
    /// have their own sections below.
    private var overviewSection: some View {
        Section("Printer Overview") {
            LabeledContent {
                Text(printer.queueName)
                    .textSelection(.enabled)
            } label: {
                Label {
                    HStack(spacing: 6) {
                        Text("Queue Name")
                        HelpButton(title: "Queue Name", text: HelpText.queueName)
                    }
                } icon: {
                    PrinterIconView(path: printer.iconPath, size: RowIconView.size) {
                        RowIconView(icon: .symbol("printer"))
                    }
                }
            }
            LabeledContent {
                VStack(alignment: .trailing) {
                    HStack(spacing: 6) {
                        StatusDot(status: printer.status, hasProblem: printer.problem != nil)
                        Text(printer.problem == nil ? printer.status.displayName : "Problem")
                    }
                    if let problem = printer.problem {
                        Text("\(problem). Details in Troubleshooting.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    // lpstat's full line ("is idle. enabled since ...") only
                    // helps when something is wrong; otherwise it is a tooltip.
                    if printer.status == .disabled || printer.status == .unknown || printer.isManagedByMacOS {
                        Text(printer.statusDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .help(printer.statusDetail)
            } label: {
                IconLabel("Status", icon: .symbol("info.circle"), help: HelpText.status)
            }
            LabeledContent {
                // Readable without "%20"; the tooltip and Copy keep the exact URI.
                // Shown and copied without a password, if the URI contains one.
                let uri = printer.deviceURI.map(Redaction.hidingPasswords)
                Text(uri.map { $0.removingPercentEncoding ?? $0 } ?? "Not reported")
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(uri ?? "")
                    .contextMenu {
                        if let uri {
                            Button("Copy Device URI") { copyToClipboard(uri) }
                        }
                    }
            } label: {
                IconLabel("Device URI", icon: .symbol("link"), help: HelpText.deviceURI)
            }
            LabeledContent {
                VStack(alignment: .trailing) {
                    if printer.isDefault {
                        Text("Yes")
                    } else {
                        Button("Set as Default") {
                            Task { await viewModel.makeSelectedDefault() }
                        }
                        .disabled(viewModel.isBusy)
                    }
                    verificationLabel(for: PrinterSettingsViewModel.defaultPrinterKey)
                }
            } label: {
                IconLabel("Default Printer", icon: .symbol(printer.isDefault ? "star.fill" : "star"),
                          help: HelpText.defaultPrinter)
            }
            LabeledContent {
                VStack(alignment: .trailing) {
                    Button("Print Test Label…") { confirmingTestPrint = true }
                        .disabled(viewModel.isBusy)
                    if let message = viewModel.testPrintMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            } label: {
                IconLabel("Test Print", icon: .testPrint, help: HelpText.testPrint)
            }
        }
        // Labels cost money, so never print without asking.
        .confirmationDialog("Print a test label on \(printer.displayName)?",
                            isPresented: $confirmingTestPrint) {
            Button("Print") { Task { await viewModel.printTestLabel() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Uses one label with media size \(viewModel.currentMediaSizeText).")
        }
    }

    // MARK: - Connection and driver

    /// Changing these runs lpadmin on the system queue, so it happens in a
    /// sheet with the exact command and a confirmation.
    private var connectionSection: some View {
        Section("Connection and Driver") {
            connectionRow
            if viewModel.selectedPrinter?.isManagedByMacOS == true {
                managedByMacOSRows
            } else {
                systemQueueRows
            }
        }
    }

    /// A printer macOS found on the network: its driver is always IPP Everywhere,
    /// and it can only be installed, not changed or removed.
    @ViewBuilder private var managedByMacOSRows: some View {
        LabeledContent {
            Text("IPP Everywhere, chosen by macOS")
        } label: {
            IconLabel("Driver", icon: Self.driverIcon, help: HelpText.driver)
        }
        LabeledContent {
            Button("Install as Permanent Printer…") {
                viewModel.startInstallPermanently()
            }
            .disabled(viewModel.isBusy)
        } label: {
            IconLabel("System queue", icon: .symbol("wrench.and.screwdriver"), help: HelpText.managedByMacOS)
        }
        Text("macOS found this printer on the network and manages it by itself. To choose the driver "
             + "or keep the printer when it is offline, install it as a permanent printer.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var systemQueueRows: some View {
        LabeledContent {
            Text(viewModel.driverName ?? "Unknown")
        } label: {
            IconLabel("Driver", icon: Self.driverIcon, help: HelpText.driver)
        }
        LabeledContent {
            Button("Change Connection or Driver…") {
                viewModel.startChangeConnectionAndDriver()
            }
            .disabled(viewModel.isBusy)
        } label: {
            IconLabel("System queue", icon: .symbol("wrench.and.screwdriver"), help: HelpText.systemQueue)
        }
        Text("Changes the system printer queue with lpadmin (admin rights) and may reset printer specific options.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    static let driverIcon = RowIcon.symbol("doc.badge.gearshape")

    /// How the printer is connected, with an icon for that connection type.
    private var connectionRow: some View {
        LabeledContent {
            Text(printer.connectionType.displayName)
        } label: {
            IconLabel("Connection", icon: .forConnection(printer.connectionType), help: HelpText.connection)
        }
    }

    // MARK: - Settings

    private var settingsSection: some View {
        Section("Printer Settings") {
            if viewModel.settings.isEmpty {
                Text("No settings reported for this printer.")
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.settings) { setting in
                VStack(alignment: .leading, spacing: 4) {
                    Picker(selection: binding(for: setting)) {
                        ForEach(pickerValues(for: setting), id: \.self) { value in
                            Text(PrinterSettingsViewModel.displayValue(value, of: setting)).tag(value)
                        }
                    } label: {
                        IconLabel(setting.label, icon: .forOption(key: setting.key),
                                  help: HelpText.forOption(key: setting.key, label: setting.label))
                    }
                    .disabled(viewModel.isBusy)

                    if setting.isCustomSizeSelected {
                        Text("Custom size, not editable yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    verificationLabel(for: setting.key)
                }
            }
        }
    }

    /// Reading shows the current value; writing starts the change-and-verify loop.
    private func binding(for setting: PrinterSetting) -> Binding<String> {
        Binding(
            get: { setting.currentValue ?? "" },
            set: { newValue in Task { await viewModel.change(setting, to: newValue) } }
        )
    }

    /// The Picker needs a tag for the current value, even when it is a custom
    /// size or missing, otherwise SwiftUI shows an empty selection.
    private func pickerValues(for setting: PrinterSetting) -> [String] {
        var values = setting.choices
        let current = setting.currentValue ?? ""
        if !values.contains(current) {
            values.insert(current, at: 0)
        }
        return values
    }

    @ViewBuilder
    private func verificationLabel(for key: String) -> some View {
        if viewModel.lastVerifiedKey == key, let result = viewModel.lastVerification {
            switch result {
            case .verified:
                Label("Applied and verified", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.caption)
            case .mismatch(let expected, let actual):
                Label("Printer still reports \(viewModel.displayValue(actual, key: key)) "
                      + "(requested \(viewModel.displayValue(expected, key: key)))",
                      systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
    }
}
