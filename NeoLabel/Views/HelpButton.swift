//
//  HelpButton.swift
//  NeoLabel
//
//  The (?) next to a row title. Hovering for 2 seconds or clicking shows a
//  short explanation. It is a real button, so it also works with the keyboard
//  and VoiceOver reads the text, not only mouse users see it.
//

import SwiftUI

struct HelpButton: View {
    let title: String
    let text: String

    /// How long the pointer has to rest on the (?) before the text appears.
    static let hoverDelay: Duration = .seconds(2)

    @State private var isShowing = false
    @State private var openedByHover = false
    @State private var hoverTask: Task<Void, Never>?

    var body: some View {
        Button {
            openedByHover = false
            isShowing.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .onHover { inside in
            hoverTask?.cancel()
            if inside {
                hoverTask = Task {
                    try? await Task.sleep(for: Self.hoverDelay)
                    guard !Task.isCancelled, !isShowing else { return }
                    openedByHover = true
                    isShowing = true
                }
            } else if openedByHover {
                // Opened by resting the pointer: close again when it leaves.
                // Opened by click: stays until the user clicks elsewhere.
                isShowing = false
                openedByHover = false
            }
        }
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: 300, alignment: .leading)
        }
        .accessibilityLabel("Help: \(title)")
        .accessibilityHint(text)
    }
}
