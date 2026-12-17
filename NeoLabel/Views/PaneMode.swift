//
//  PaneMode.swift
//  NeoLabel
//
//  The modes of the right pane, switched in the toolbar. Beginners see only
//  Printer and Troubleshooting; the "More" button adds the technical modes.
//

import Foundation

enum PaneMode: String, CaseIterable, Identifiable {
    case printer, troubleshooting, cupsLog, technical, commands

    var id: String { rawValue }

    var title: String {
        switch self {
        case .printer: "Printer"
        case .troubleshooting: "Troubleshooting"
        case .cupsLog: "CUPS Log"
        case .technical: "Technical"
        case .commands: "Commands"
        }
    }

    var symbol: String {
        switch self {
        case .printer: "printer"
        case .troubleshooting: "stethoscope"
        case .cupsLog: "doc.text.magnifyingglass"
        case .technical: "cpu"
        case .commands: "terminal"
        }
    }

    var help: String {
        switch self {
        case .printer: "Printer overview and settings"
        case .troubleshooting: "Printer alerts, waiting print jobs and common causes when nothing prints"
        case .cupsLog: "Warnings and errors the printing system (CUPS) wrote for this printer"
        case .technical: "Raw output of the CUPS commands, for support and experts"
        case .commands: "Every command NeoLabel ran, with exit code and output (⇧⌘L)"
        }
    }

    /// Only shown after "More" was pressed.
    var isAdvanced: Bool {
        switch self {
        case .printer, .troubleshooting: false
        case .cupsLog, .technical, .commands: true
        }
    }

    static func visible(showAll: Bool) -> [PaneMode] {
        allCases.filter { showAll || !$0.isAdvanced }
    }
}

/// Which mode the right pane shows. Kept in memory only, so every launch starts
/// in the beginner layout (Printer, two modes). Shared by the toolbar switcher
/// and the View menu.
@Observable
final class PaneState {
    var mode: PaneMode = .printer
    var showAllModes = false

    /// Technical modes are opened from the menu even when only two modes are shown.
    func show(_ newMode: PaneMode) {
        if newMode.isAdvanced { showAllModes = true }
        mode = newMode
    }

    /// "More" / "Less". Going back to two modes leaves a technical mode.
    func toggleAllModes() {
        showAllModes.toggle()
        if !showAllModes && mode.isAdvanced { mode = .printer }
    }
}
