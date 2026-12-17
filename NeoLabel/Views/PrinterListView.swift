//
//  PrinterListView.swift
//  NeoLabel
//
//  Sidebar: one row per CUPS queue with model, queue name, status dot and connection.
//

import AppKit
import SwiftUI

struct PrinterListView: View {
    let viewModel: PrinterSettingsViewModel
    @State private var confirmingRemoval = false

    var body: some View {
        // Selection goes through the ViewModel so it can load the settings.
        let selection = Binding<String?>(
            get: { viewModel.selectedQueue },
            set: { queue in Task { await viewModel.select(queue) } }
        )

        List(selection: selection) {
            Section("Printers") {
                ForEach(viewModel.visiblePrinters) { printer in
                    let hidden = viewModel.isHidden(printer.queueName)
                    PrinterRow(printer: printer, isHidden: hidden)
                        .contextMenu {
                            Button(hidden ? "Show in NeoLabel" : "Hide in NeoLabel") {
                                Task { await viewModel.setHidden(!hidden, queue: printer.queueName) }
                            }
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Add Printer", systemImage: "plus") {
                    viewModel.startAddPrinter()
                }
                .help("Add a printer queue with lpadmin (needs admin rights)")
                Button("Remove", systemImage: "minus") {
                    confirmingRemoval = true
                }
                .disabled(viewModel.selectedPrinter == nil || viewModel.isBusy
                          || viewModel.selectedPrinter?.isManagedByMacOS == true)
                .help(viewModel.selectedPrinter?.isManagedByMacOS == true
                      ? "macOS manages this network printer and adds it again while it is on the network. Hide it instead (right click)."
                      : "Remove the selected printer queue with lpadmin -x (asks first)")
                Spacer()
                // Short label so it fits next to Add and Remove; the icon shows the state.
                Button("Hidden (\(viewModel.hiddenQueues.count))",
                       systemImage: viewModel.showHidden ? "eye.slash" : "eye") {
                    Task { await viewModel.toggleShowHidden() }
                }
                .help(viewModel.showHidden
                      ? "Stop listing hidden printers."
                      : "List hidden printers. Hide one with right click > Hide in NeoLabel. Only affects this app, not CUPS.")
            }
            .padding(10)
        }
        // Removing affects every app on this Mac, so ask first and say exactly what happens.
        // The queue name, not the model: two queues can share one model.
        .alert("Remove \(viewModel.selectedQueue ?? "printer")?",
               isPresented: $confirmingRemoval) {
            Button("Remove", role: .destructive) {
                Task { await viewModel.removeSelectedPrinter() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(viewModel.removalWarning)
        }
    }
}

private struct PrinterRow: View {
    let printer: Printer
    let isHidden: Bool

    var body: some View {
        HStack(spacing: 10) {
            PrinterIconView(path: printer.iconPath, size: 36) {
                Image(systemName: "printer")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
            }
            details
        }
        .padding(.vertical, 2)
        // Hidden printers are only listed when "Show Hidden" is on; grey them out.
        .opacity(isHidden ? 0.5 : 1)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                if isHidden {
                    Image(systemName: "eye.slash")
                }
                Text(printer.displayName)
                    .fontWeight(.medium)
                    .lineLimit(1)
                if printer.isDefault {
                    Text("Default")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            // The model is the title; the queue name stays visible, because two
            // queues can use the same printer (e.g. AirPrint and vendor driver).
            if printer.displayName != printer.queueName {
                Text(printer.queueName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack(spacing: 6) {
                StatusDot(status: printer.status, hasProblem: printer.problem != nil)
                Text(printer.problem == nil ? printer.status.displayName : "Problem")
                if printer.status == .unknown {
                    Text("(\(printer.statusDetail))")
                }
                Text("·")
                Text(printer.connectionType.displayName)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

/// The printer picture from its driver, as in System Settings > Printers & Scanners.
/// Shows `fallback` when the driver has none (e.g. AirPrint without an icon).
struct PrinterIconView<Fallback: View>: View {
    let path: String?
    let size: CGFloat
    @ViewBuilder let fallback: () -> Fallback

    var body: some View {
        if let image = Self.image(at: path) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            fallback()
                .frame(width: size, height: size)
        }
    }

    private static func image(at path: String?) -> NSImage? {
        guard let path else { return nil }
        if let image = PrinterIconCache.images[path] { return image }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        PrinterIconCache.images[path] = image
        return image
    }
}

/// .icns files hold many sizes; load each one once, not on every redraw.
/// (A generic view cannot have a stored static, hence this separate type.)
private enum PrinterIconCache {
    static var images: [String: NSImage] = [:]
}

/// Small colored circle used in the list and the overview.
struct StatusDot: View {
    let status: PrinterStatus
    /// The printer reports an error, even if lpstat says "idle".
    var hasProblem = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
    }

    private var color: Color {
        if hasProblem { return .orange }
        return switch status {
        case .idle: .green
        case .printing: .blue
        case .disabled: .red
        case .onNetwork, .unknown: .gray
        }
    }
}
