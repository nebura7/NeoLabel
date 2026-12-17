//
//  RowIcon.swift
//  NeoLabel
//
//  Small icon tiles in front of the rows in the printer overview and
//  settings: a white symbol on a neutral grey gradient, like the grey
//  System Settings icons. Most use SF Symbols; four use images made with Gemini.
//  The icon only adds to the row text and is hidden from VoiceOver.
//

import SwiftUI

/// Which icon a row shows. Pure data, so the mapping can be tested.
nonisolated enum RowIcon: Equatable, Sendable {
    /// An SF Symbol drawn white on the gradient tile.
    case symbol(String)
    /// An image from the asset catalog that already is a full tile.
    case asset(String)

    // Custom tiles in Assets.xcassets, 256 px copies of Design/Icons/Inbox/grey_v2.
    static let mediaSize = RowIcon.asset("SettingMediaSize")
    static let continuousPaper = RowIcon.asset("SettingContinuousPaper")
    static let halftoning = RowIcon.asset("SettingHalftoning")
    static let testPrint = RowIcon.asset("ActionTestPrint")

    static let fallbackOption = RowIcon.symbol("slider.horizontal.3")

    /// The icon for a driver option, by its CUPS key (`lpoptions -l`).
    /// Keys from the DYMO and Brother drivers; anything else gets a slider.
    static func forOption(key: String) -> RowIcon {
        switch key {
        case "PageSize": mediaSize
        case "DymoContinuousPaper": continuousPaper
        case "DymoHalftoning": halftoning
        case "Resolution": .symbol("circle.grid.3x3")
        case "DymoPrintDensity": .symbol("drop.halffull")
        case "DymoPrintQuality", "cupsPrintQuality": .symbol("sparkles")
        case "ColorModel": .symbol("paintpalette")
        case "CutMedia": .symbol("scissors")
        case "MediaType": .symbol("tag")
        default: fallbackOption
        }
    }

    /// The icon for how a printer is connected.
    static func forConnection(_ type: ConnectionType) -> RowIcon {
        switch type {
        case .usb, .ippOverUSB: .symbol("cable.connector")
        case .ipp, .ipps, .lpd, .socket: .symbol("network")
        case .dnssd: .symbol("bonjour")
        case .bluetooth: .symbol("antenna.radiowaves.left.and.right")
        case .other, .unknown: .symbol("questionmark.circle")
        }
    }
}

/// The tile itself: rounded square, same corner shape for both kinds.
struct RowIconView: View {
    /// Points. Close to the 20–22 pt of native macOS lists, a bit larger so the
    /// Gemini icons stay readable (they were checked at 28 pt).
    static let size: CGFloat = 24
    /// Matches the grey Gemini icons (Design/Icons/Inbox/grey_v2) as they appear on
    /// screen. Their corners measure #C7C6CB -> #AAA9AD, but a SwiftUI gradient with
    /// those end colours renders lighter, so these were darkened until a screenshot
    /// showed the same grey in both kinds of tile.
    static let gradient = LinearGradient(colors: [Color(red: 0xBD / 255, green: 0xBC / 255, blue: 0xC1 / 255),
                                                  Color(red: 0x97 / 255, green: 0x96 / 255, blue: 0x99 / 255)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)

    let icon: RowIcon

    var body: some View {
        tile
            .frame(width: Self.size, height: Self.size)
            .clipShape(RoundedRectangle(cornerRadius: Self.size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var tile: some View {
        switch icon {
        case .symbol(let name):
            Self.gradient.overlay {
                Image(systemName: name)
                    .font(.system(size: Self.size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
        case .asset(let name):
            Image(name)
                .resizable()
                .interpolation(.high)
        }
    }
}

/// Row title with its icon, for LabeledContent and Picker labels.
struct IconLabel: View {
    let title: String
    let icon: RowIcon
    /// Plain-language explanation behind a (?) next to the title. Nil: no (?).
    let help: String?

    init(_ title: String, icon: RowIcon, help: String? = nil) {
        self.title = title
        self.icon = icon
        self.help = help
    }

    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text(title)
                if let help {
                    HelpButton(title: title, text: help)
                }
            }
        } icon: {
            RowIconView(icon: icon)
        }
    }
}
