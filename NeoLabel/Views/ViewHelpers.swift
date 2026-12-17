//
//  ViewHelpers.swift
//  NeoLabel
//
//  Small helpers that several views share, so each exists only once.
//

import AppKit
import SwiftUI

/// Puts text on the clipboard. Used by every Copy button and menu.
func copyToClipboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

extension View {
    /// The popup every action ends with: "✓ …" when it worked, "✗ …" when not.
    /// It shows while `result` is set and clears it when closed.
    func actionResultAlert(_ result: Binding<ActionResult?>) -> some View {
        alert(result.wrappedValue?.title ?? "",
              isPresented: Binding(get: { result.wrappedValue != nil },
                                   set: { if !$0 { result.wrappedValue = nil } }),
              presenting: result.wrappedValue) { _ in
            Button("OK") {}
        } message: { result in
            Text((result.succeeded ? "✓ " : "✗ ") + result.message)
        }
    }
}
