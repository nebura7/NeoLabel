//
//  ContentView.swift
//  NeoLabel
//
//  Main window: printer list on the left, overview and settings on the right.
//

import AppKit
import Combine
import SwiftUI

struct ContentView: View {
    @Bindable var viewModel: PrinterSettingsViewModel
    let diagnostics: DiagnosticsViewModel
    let commandLog: CommandLog
    /// Not saved: every launch starts in Printer mode with two modes.
    @Bindable var pane: PaneState

    var body: some View {
        NavigationSplitView {
            PrinterListView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            VStack(spacing: 0) {
                if let message = viewModel.errorMessage {
                    ErrorBanner(message: message) { viewModel.errorMessage = nil }
                }
                modeBar
                // Fill the rest from the top, so the mode bar and the buttons
                // below it stay in place when a mode is empty (e.g. after Clear).
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            // Same title in every mode, not only in Printer mode.
            .navigationTitle(viewModel.selectedPrinter?.displayName ?? "NeoLabel")
        }
        .toolbar {

            ToolbarItem {
                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Reload printers and settings")
                .disabled(viewModel.isBusy)
            }
        }
        .sheet(item: $viewModel.setupModel) { setupModel in
            PrinterSetupView(viewModel: setupModel)
        }
        // Every action ends with this popup: success or failure.
        .actionResultAlert($viewModel.actionResult)
        .task { await viewModel.refresh() }
        // Printers may have been plugged in or changed in Terminal while the app was in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await viewModel.refresh() }
        }
        .frame(minWidth: 760, minHeight: 480)
    }

    /// Mode switcher at the top right of the pane. It sits here and not in the
    /// toolbar, because five modes do not fit next to the window title. In a
    /// narrow window the segments show only icons (the titles stay as tooltips
    /// and for VoiceOver).
    private var modeBar: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                modePicker(iconsOnly: false)
                modePicker(iconsOnly: true)
            }
            Button {
                pane.toggleAllModes()
            } label: {
                Label(pane.showAllModes ? "Less" : "More",
                      systemImage: pane.showAllModes ? "chevron.left.circle" : "ellipsis.circle")
            }
            .help(pane.showAllModes ? "Show only Printer and Troubleshooting"
                               : "Show the technical modes: CUPS Log, Technical and Commands")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func modePicker(iconsOnly: Bool) -> some View {
        Picker("View", selection: $pane.mode) {
            ForEach(PaneMode.visible(showAll: pane.showAllModes)) { mode in
                Group {
                    if iconsOnly {
                        Image(systemName: mode.symbol).accessibilityLabel(mode.title)
                    } else {
                        Label(mode.title, systemImage: mode.symbol)
                    }
                }
                .tag(mode)
                .help(mode.help)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    @ViewBuilder
    private var detailContent: some View {
        if pane.mode == .commands {
            CommandLogView(log: commandLog)
        } else if let printer = viewModel.selectedPrinter {
            switch pane.mode {
            case .printer, .commands:
                PrinterSettingsView(viewModel: viewModel, printer: printer)
            case .troubleshooting:
                TroubleshootingView(diagnostics: diagnostics, printer: printer)
            case .cupsLog:
                CUPSLogView(diagnostics: diagnostics, queue: printer.queueName)
            case .technical:
                TechnicalView(diagnostics: diagnostics, queue: printer.queueName)
            }
        } else if !viewModel.printers.isEmpty && viewModel.visiblePrinters.isEmpty {
            ContentUnavailableView {
                Label("All Printers Hidden", systemImage: "eye.slash")
            } description: {
                Text("Press \"Show Hidden\" in the sidebar to list them again.")
            }
        } else if viewModel.printers.isEmpty {
            ContentUnavailableView {
                Label("No Printers", systemImage: "printer")
            } description: {
                Text("Add a printer in System Settings > Printers & Scanners, then press Refresh.")
            }
        } else {
            ContentUnavailableView("Select a Printer", systemImage: "sidebar.left")
        }
    }
}

/// Red bar at the top of the detail area for failed or timed out commands.
private struct ErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", action: onDismiss)
        }
        .padding(10)
        .foregroundStyle(.white)
        .background(.red.opacity(0.85))
    }
}
