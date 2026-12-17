//
//  HelpText.swift
//  NeoLabel
//
//  Plain-language explanations behind the (?) buttons in the printer pane.
//  Written for people who are not printer experts: what the row means and
//  when to change it. Kept in one place so they are easy to review and translate.
//

import Foundation

nonisolated enum HelpText {
    // MARK: - Overview and connection rows

    static let queueName = "The name macOS uses for this printer setup. Apps and the Terminal use it to send labels to this printer. You can have several setups for the same printer, each with its own name."
    static let status = "Idle: ready to print. Printing: a label is being printed. Disabled: the printer was stopped and does not accept labels. Hover over the status to see the full message from the printing system."
    static let deviceURI = "The address the Mac uses to reach the printer, for example a USB port or a network address. Right click to copy it, e.g. for support."
    static let defaultPrinter = "The printer apps choose first when you print. Set it here if you mostly print labels."
    static let testPrint = "Prints one small label with the current media size, so you can check that size and position are right. Uses one label."
    static let connection = "How the printer is connected to this Mac: USB cable or network (Wi-Fi or Ethernet)."
    static let driver = "The software that turns what you print into commands this printer understands. The wrong driver can print nothing, or print the wrong size."
    static let managedByMacOS = "macOS lists printers it finds on the network and sets them up for a minute whenever an app uses them. Such a printer cannot be removed or changed; it disappears when it leaves the network. Install it to keep it and to choose its driver. Needs an admin account."
    static let systemQueue = "Change the connection (for example from USB to network) or the driver of this printer setup. Needs an admin account. Printer options may go back to their defaults."

    // MARK: - Driver options

    /// Help for one option of `lpoptions -l`. Unknown options get a general text
    /// with the driver's own name for it.
    static func forOption(key: String, label: String) -> String {
        options[key] ?? "\"\(label)\" is a setting of this printer's driver. If you are not sure what it does, keep the current value; the test label shows its effect."
    }

    static let options: [String: String] = [
        "PageSize": "The size of the labels loaded in the printer. Choose the size printed on the label roll or its box. If it does not match, labels are cut off, printed across two labels, or the printer skips labels.",
        "MediaType": "The kind of labels loaded: single labels with gaps between them, or a continuous roll. It must match the roll in the printer.",
        "DymoContinuousPaper": "Enabled: for a continuous tape without gaps; the label is as long as what you print. Disabled: for normal single labels with gaps between them. With the wrong setting the printer feeds too far or stops in the middle of a label.",
        "Resolution": "How many dots per inch the printer uses. A higher number is sharper (small text, barcodes) but prints a bit slower.",
        "DymoHalftoning": "How grey areas and pictures are turned into black dots. Default is best for text. Error Diffusion or Nonlinear Dithering can make photos and logos look smoother.",
        "DymoPrintDensity": "How dark the print is. Choose Dark if the print looks pale or faded, Light if it looks smeared or too thick.",
        "DymoPrintQuality": "Text Only prints faster and is enough for plain text. Barcodes and Graphics uses a higher resolution, so barcodes scan reliably and pictures look sharp.",
        "cupsPrintQuality": "Draft is fastest, High is sharpest but slower. Normal fits most labels.",
        "ColorModel": "Which colours are printed. Some Brother printers can print black and red, but only on special two-colour label rolls.",
        "CutMedia": "When the built-in cutter cuts the label: after every label, after the whole print job, or never (then you tear it off).",
    ]
}
