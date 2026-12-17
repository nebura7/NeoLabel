//
//  PrinterSetupView.swift
//  NeoLabel
//
//  Sheet for "Add Printer" and "Change Connection and Driver":
//  device (connection), driver, name, the exact lpadmin command, result.
//

import SwiftUI

struct PrinterSetupView: View {
    @Bindable var viewModel: PrinterSetupViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingChange = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                deviceSection
                driverSection
                nameSection
                commandSection
            }
            .formStyle(.grouped)
            // Nothing can change while lpadmin runs: what runs is what was shown.
            .disabled(viewModel.isWorking)

            // Outside the Form, so errors and results are always visible
            // and never scrolled away below the driver list.
            resultArea
            buttons
        }
        .frame(minWidth: 640, minHeight: 640)
        // Drivers load fast, the device scan takes ~15 s: start both at once.
        .task { await viewModel.loadDrivers() }
        .task { await viewModel.scanDevices() }
        // Every add or change ends with a popup. On success OK closes the window,
        // on failure the window stays open with the details below.
        .alert(viewModel.outcomeTitle, isPresented: $viewModel.showingOutcome) {
            Button("OK") {
                if viewModel.successMessage != nil { dismiss() }
            }
        } message: {
            Text(viewModel.outcomeMessage)
        }
        .alert("Change the system printer queue?", isPresented: $confirmingChange) {
            Button("Apply", role: .destructive) { Task { await viewModel.submit() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(viewModel.commandPreview)\n\nThis changes the system printer queue and may reset printer specific options.")
        }
    }

    // MARK: - Device

    private var deviceSection: some View {
        Section {
            if viewModel.isScanning && viewModel.devices.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Scanning with lpinfo -v (up to 30 s)…").foregroundStyle(.secondary)
                }
            } else if viewModel.devices.isEmpty {
                Text("No devices found.").foregroundStyle(.secondary)
            }

            // Change mode: the current URI is always offered first.
            if case .change(_, let currentURI?, _) = viewModel.mode,
               !viewModel.devices.contains(where: { $0.uri == currentURI }) {
                deviceRow(uri: currentURI, title: "Current: " + Redaction.hidingPasswords(currentURI.removingPercentEncoding ?? currentURI),
                          scheme: ConnectionType(deviceURI: currentURI).displayName)
            }
            ForEach(viewModel.devices) { device in
                deviceRow(uri: device.uri, title: device.displayName,
                          scheme: "\(device.deviceClass) · \(device.connectionType.displayName)")
            }

            TextField("Manual URI", text: $viewModel.manualURI,
                      prompt: Text("ipp://printer-address/ipp/print"))
            LabeledContent {
                Text(viewModel.connectionType.displayName)
            } label: {
                IconLabel("Connection type", icon: .forConnection(viewModel.connectionType))
            }
            if let hint = viewModel.missingPathHint {
                Label(hint, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if let warning = viewModel.unencryptedWarning {
                Label(warning, systemImage: "lock.open")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        } header: {
            HStack {
                Text("Device")
                Spacer()
                if viewModel.isScanning { ProgressView().controlSize(.small) }
                Button("Rescan") { Task { await viewModel.scanDevices() } }
                    .disabled(viewModel.isScanning)
            }
        }
    }

    private func deviceRow(uri: String, title: String, scheme: String) -> some View {
        Button {
            viewModel.selectedDeviceURI = uri
            viewModel.manualURI = ""
        } label: {
            HStack {
                Image(systemName: isSelectedDevice(uri) ? "checkmark.circle.fill" : "circle")
                VStack(alignment: .leading) {
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Text(scheme).font(.caption).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func isSelectedDevice(_ uri: String) -> Bool {
        viewModel.manualURI.isEmpty && viewModel.selectedDeviceURI == uri
    }

    // MARK: - Driver

    private var driverSection: some View {
        Section("Driver") {
            if viewModel.isLoadingDrivers {
                ProgressView().controlSize(.small)
            }
            if case .change(_, _, let currentDriverName) = viewModel.mode {
                driverRow(model: viewModel.initialDriver,
                          title: "Keep current driver",
                          detail: currentDriverName ?? "unknown")
            }

            if let suggested = viewModel.suggestedDriverEntry {
                Text("Suggested for this device").font(.headline)
                driverRow(model: suggested.name, title: suggested.makeAndModel, detail: suggested.name)
            }

            Text("IPP Everywhere").font(.headline)
            driverRow(model: DriverModel.everywhere.name, title: "IPP Everywhere", detail: "everywhere")

            if !viewModel.driverlessDrivers.isEmpty {
                Text("Driverless / AirPrint style").font(.headline)
                ForEach(viewModel.driverlessDrivers) { driver in
                    driverRow(model: driver.name, title: driver.makeAndModel, detail: driver.name)
                }
            }

            Text("Vendor drivers").font(.headline)
            TextField("Search", text: $viewModel.driverSearch, prompt: Text("e.g. DYMO, Brother, Zebra"))
            ForEach(viewModel.visibleVendorDrivers) { driver in
                driverRow(model: driver.name, title: driver.makeAndModel, detail: driver.name)
            }
            let total = viewModel.matchingVendorDrivers.count
            if total > viewModel.visibleVendorDrivers.count {
                Text("Showing \(viewModel.visibleVendorDrivers.count) of \(total). Refine the search.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// A driver that cannot work with the chosen device is greyed out and says why.
    private func driverRow(model: String?, title: String, detail: String) -> some View {
        let reason = viewModel.unsupportedReason(for: model)
        return Button {
            viewModel.selectedDriver = model
        } label: {
            HStack {
                Image(systemName: viewModel.selectedDriver == model ? "checkmark.circle.fill" : "circle")
                VStack(alignment: .leading) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                    if let reason {
                        Label(reason, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(reason != nil)
    }

    // MARK: - Name, command, result

    private var nameSection: some View {
        Section("Name") {
            if viewModel.isChangeMode {
                LabeledContent {
                    Text(viewModel.name)
                } label: {
                    IconLabel("Queue", icon: .symbol("printer"))
                }
            } else {
                TextField("Queue name", text: $viewModel.name,
                          prompt: Text("Letters, digits, _ and - only"))
            }
        }
    }

    private var commandSection: some View {
        Section("Command that will run") {
            Text(viewModel.commandPreview)
                .font(.callout.monospaced())
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var resultArea: some View {
        let driverProblem = viewModel.queueCheck == nil ? viewModel.selectedDriverProblem : nil
        if viewModel.errorMessage != nil || viewModel.queueCheck != nil || driverProblem != nil
            || !viewModel.loadErrors.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if let driverProblem {
                        Label(driverProblem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    ForEach(viewModel.loadErrors, id: \.self) { message in
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                    if let message = viewModel.errorMessage {
                        Label(message, systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                    if let success = viewModel.successMessage {
                        Label(success, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.headline)
                    }
                    if let check = viewModel.queueCheck {
                        ForEach(check.problems, id: \.self) { problem in
                            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        ForEach(check.notes, id: \.self) { note in
                            Text(note).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.top, 10)
            }
            .frame(maxHeight: 160)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var buttons: some View {
        HStack {
            if viewModel.isWorking { ProgressView().controlSize(.small) }
            Spacer()
            Button(viewModel.queueCheck == nil ? "Cancel" : "Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(viewModel.isChangeMode ? "Apply…" : "Add") {
                if viewModel.isChangeMode {
                    confirmingChange = true
                } else {
                    Task { await viewModel.submit() }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!viewModel.canSubmit)
        }
        .padding()
    }
}
