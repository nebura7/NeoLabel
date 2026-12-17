//
//  CommandLogView.swift
//  NeoLabel
//
//  The Commands mode: every executed command with exit code and output.
//  For live debugging and for the project documentation.
//

import SwiftUI

struct CommandLogView: View {
    let log: CommandLog

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Command Log").font(.title2.bold())
                Spacer()
                Button("Copy All", systemImage: "doc.on.doc") { copyToClipboard(log.allText) }
                    .disabled(log.entries.isEmpty)
                Button("Clear", systemImage: "trash") { log.clear() }
                    .disabled(log.entries.isEmpty)
            }

            if log.entries.isEmpty {
                // Centred in the free space; the header above stays where it is.
                ContentUnavailableView("No Commands Yet", systemImage: "terminal")
                    .frame(maxHeight: .infinity)
            } else {
                // Newest first, because recent commands matter most.
                List(log.entries.reversed()) { entry in
                    EntryRow(entry: entry)
                }
            }
        }
        .padding()
    }
}

private struct EntryRow: View {
    let entry: CommandLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.date.formatted(date: .omitted, time: .standard))
                    .foregroundStyle(.secondary)
                if let result = entry.result {
                    Text(result.timedOut ? "timed out" : "exit \(result.exitCode)")
                        .foregroundStyle(result.exitCode == 0 && !result.timedOut ? .green : .red)
                } else {
                    Text("note").foregroundStyle(.orange)
                }
            }
            .font(.caption)

            if let result = entry.result {
                Text(result.commandLine)
                    .font(.body.monospaced())
                if !result.stdout.isEmpty {
                    Text(result.stdout.trimmingCharacters(in: .newlines))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                if !result.stderr.isEmpty {
                    Text(result.stderr.trimmingCharacters(in: .newlines))
                        .font(.caption.monospaced())
                        .foregroundStyle(.red)
                }
            } else {
                Text(entry.note ?? "")
                    .font(.body.monospaced())
            }
        }
        .textSelection(.enabled)
        .padding(.vertical, 4)
    }
}
