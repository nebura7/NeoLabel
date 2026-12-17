//
//  NeoLabelApp.swift
//  NeoLabel
//
//  Created by nebura7 on 12.11.2026.
//
//  App entry point. Builds the service chain once and hands the ViewModel
//  to the window:
//  CommandRunner -> LoggingCommandRunner -> CUPSService -> PrinterService -> ViewModels
//  (PrinterSettingsViewModel for the printer pane, DiagnosticsViewModel for
//  Troubleshooting, CUPS Log and Technical).
//

import AppKit
import SwiftUI

@main
struct NeoLabelApp: App {
    @State private var commandLog: CommandLog
    @State private var viewModel: PrinterSettingsViewModel
    @State private var diagnostics: DiagnosticsViewModel
    @State private var pane = PaneState()

    init() {
        let log = CommandLog()
        let runner = LoggingCommandRunner(wrapped: CommandRunner(), log: log)
        let cups = CUPSService(runner: runner, ppdDirectory: CUPSService.systemPPDDirectory,
                               errorLogPath: CUPSService.systemErrorLogPath)
        let service = PrinterService(cups: cups, log: log)
        _commandLog = State(initialValue: log)
        let viewModel = PrinterSettingsViewModel(service: service)
        _viewModel = State(initialValue: viewModel)
        // After cancelling jobs or resuming, the main list reloads to show the new status.
        _diagnostics = State(initialValue: DiagnosticsViewModel(service: service) {
            await viewModel.refresh()
        })
    }

    var body: some Scene {
        WindowGroup {
            ContentView(viewModel: viewModel, diagnostics: diagnostics, commandLog: commandLog, pane: pane)
        }
        // Every launch starts with the default window: macOS does not restore
        // the size, position or layout of the last session.
        .defaultSize(width: 1000, height: 680)
        .restorationBehavior(.disabled)
        .commands {
            // The standard About window, without the build number in brackets
            // ("Version 1.0.0" instead of "Version 1.0.0 (1.0.0)").
            CommandGroup(replacing: .appInfo) {
                Button("About NeoLabel") {
                    NSApplication.shared.orderFrontStandardAboutPanel(options: [.version: ""])
                }
            }
            // View menu: every mode by keyboard (⌘1 to ⌘5), ⇧⌘L as before for the log.
            CommandGroup(before: .sidebar) {
                ForEach(Array(PaneMode.allCases.enumerated()), id: \.element) { index, paneMode in
                    Button(paneMode.title) { pane.show(paneMode) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
                Button("Command Log") { pane.show(.commands) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Divider()
            }
        }
    }
}
