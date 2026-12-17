//
//  MediaSizeTests.swift
//  NeoLabelTests
//
//  Dymo point names to millimetres, Brother names unchanged, custom size flag.
//

import AppKit
import CoreGraphics
import Testing
@testable import NeoLabel

struct MediaSizeTests {

    @Test func dymoPointsAreShownInMillimetres() {
        // 79 pt = 27.87 mm, 252 pt = 88.9 mm (72 pt = 1 inch = 25.4 mm)
        #expect(MediaSize.displayName(for: "w79h252") == "28 × 89 mm (w79h252)")
        #expect(MediaSize.displayName(for: "w154h64") == "54 × 23 mm (w154h64)")
        // The ".1" suffix is a variant of the same size, not a decimal.
        #expect(MediaSize.displayName(for: "w167h288.1") == "59 × 102 mm (w167h288.1)")
    }

    @Test func otherNamesKeepTheirName() {
        #expect(MediaSize.displayName(for: "30334_2-1_4_in_x_1-1_4_in") == "30334_2-1_4_in_x_1-1_4_in")
        #expect(MediaSize.displayName(for: "29x90mm") == "29 × 90 mm")
        #expect(MediaSize.displayName(for: "Custom.WIDTHxHEIGHT") == "Custom.WIDTHxHEIGHT")
        #expect(MediaSize.displayName(for: "wide") == "wide")
    }

    @Test func pointsForBothStyles() {
        #expect(MediaSize.points(for: "w79h252") == CGSize(width: 79, height: 252))
        let brother = MediaSize.points(for: "62x100mm")
        #expect(abs((brother?.width ?? 0) - 175.7) < 0.1)
        #expect(MediaSize.points(for: "30334_2-1_4_in_x_1-1_4_in") == nil)
    }

    @Test func customHintOnlyWhenCustomSizeIsCurrent() throws {
        let normal = try #require(CUPSParser.setting(fromLine: "PageSize/Media Size: *29x90mm Custom.WIDTHxHEIGHT"))
        #expect(!normal.isCustomSizeSelected)

        let custom = try #require(CUPSParser.setting(fromLine: "PageSize/Media Size: 29x90mm *Custom.62x40mm"))
        #expect(custom.isCustomSizeSelected)
    }
}

struct OptionValueNameTests {
    /// The real line from `lpoptions -p DYMO_LabelWriter_450_Turbo -l` on a real Mac.
    @Test func continuousPaperIsReadableButStaysRawForCUPS() throws {
        let setting = try #require(CUPSParser.setting(fromLine: "DymoContinuousPaper/Continuous Paper: *0 1"))
        #expect(setting.choices == ["0", "1"])          // what goes to lpoptions -o
        #expect(setting.currentValue == "0")
        #expect(setting.choices.map { OptionValueNames.displayName(for: $0, key: setting.key) }
                == ["Disabled", "Enabled"])
    }

    @Test func otherOptionsAreUnchanged() {
        #expect(OptionValueNames.displayName(for: "Medium", key: "DymoPrintDensity") == "Medium")
        #expect(OptionValueNames.displayName(for: "2", key: "DymoContinuousPaper") == "2")
    }
}

struct RowIconTests {
    @Test func optionKeysFromBothDrivers() {
        #expect(RowIcon.forOption(key: "PageSize") == .mediaSize)
        #expect(RowIcon.forOption(key: "DymoContinuousPaper") == .continuousPaper)
        #expect(RowIcon.forOption(key: "DymoHalftoning") == .halftoning)
        #expect(RowIcon.forOption(key: "cupsPrintQuality") == RowIcon.forOption(key: "DymoPrintQuality"))
        #expect(RowIcon.forOption(key: "CutMedia") == .symbol("scissors"))
        #expect(RowIcon.forOption(key: "SomethingNew") == RowIcon.fallbackOption)
    }

    @Test func connectionIcons() {
        #expect(RowIcon.forConnection(.usb) == .symbol("cable.connector"))
        #expect(RowIcon.forConnection(.ipp) == .symbol("network"))
        #expect(RowIcon.forConnection(.dnssd) == .symbol("bonjour"))
        #expect(RowIcon.forConnection(.unknown) == .symbol("questionmark.circle"))
    }

    /// Every icon the code can show must exist: SF Symbols on this macOS,
    /// custom tiles in the asset catalog.
    @Test func allIconsExist() {
        let keys = ["PageSize", "DymoContinuousPaper", "Resolution", "DymoHalftoning", "DymoPrintDensity",
                    "DymoPrintQuality", "cupsPrintQuality", "ColorModel", "CutMedia", "MediaType", "Other"]
        let connections: [ConnectionType] = [.usb, .ippOverUSB, .ipp, .ipps, .lpd, .socket, .bluetooth,
                                             .dnssd, .other("x"), .unknown]
        let fixed: [RowIcon] = [.symbol("printer"), .symbol("info.circle"), PrinterSettingsView.driverIcon,
                                .symbol("link"), .symbol("sparkles"), .symbol("star"), .symbol("star.fill"),
                                .symbol("wrench.and.screwdriver"), .testPrint]
        for icon in keys.map(RowIcon.forOption) + connections.map(RowIcon.forConnection) + fixed {
            switch icon {
            case .symbol(let name):
                #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
            case .asset(let name):
                #expect(NSImage(named: name) != nil, "\(name)")
            }
        }
    }
}

struct ReadableValueTests {
    /// Lines from /private/etc/cups/ppd/DYMO_LabelWriter_450_Turbo.ppd on a real Mac.
    let ppd = """
        *OpenUI *PageSize/Media Size: PickOne
        *PageSize w79h252/30252 Address: "<</PageSize[79 252]/ImagingBBox null/cupsInteger0 0>>setpagedevice"
        *PageSize w154h198/30258 Diskette: "<</PageSize[154 198]/ImagingBBox null/cupsInteger0 0>>setpagedevice"
        *DymoHalftoning NLL/Nonlinear Dithering: "<</cupsColorOrder 0/cupsColorSpace 1/cupsBitsPerColor 8>>setpagedevice"
        *Resolution 300x600dpi/300x600 DPI: "<</HWResolution[300 600]>>setpagedevice"
        *de.DymoContinuousPaper 0/Deaktiviert: ""
        """

    @Test func parsesChoiceLabelsFromPPD() {
        let labels = CUPSParser.choiceLabels(fromPPD: ppd)
        #expect(labels["PageSize"] == ["w79h252": "30252 Address", "w154h198": "30258 Diskette"])
        #expect(labels["DymoHalftoning"]?["NLL"] == "Nonlinear Dithering")
        #expect(labels["Resolution"]?["300x600dpi"] == "300x600 DPI")
    }

    @Test func mediaSizeUsesLabelAndMillimetres() {
        #expect(MediaSize.displayName(for: "w79h252", label: "30252 Address") == "30252 Address · 28 × 89 mm")
        #expect(MediaSize.displayName(for: "29x90mm", label: "29 x 90 mm") == "29 x 90 mm")   // no "mm" twice
        #expect(MediaSize.displayName(for: "30334_2-1_4_in_x_1-1_4_in", label: "30334 Multi-Purpose")
                == "30334 Multi-Purpose")
    }

    @Test func displayValueOrder() {
        var setting = PrinterSetting(key: "DymoHalftoning", label: "Halftoning", choices: ["Default", "NLL"],
                                     currentValue: "NLL")
        #expect(PrinterSettingsViewModel.displayValue("NLL", of: setting) == "NLL")       // no PPD: raw
        setting.choiceLabels = ["NLL": "Nonlinear Dithering"]
        #expect(PrinterSettingsViewModel.displayValue("NLL", of: setting) == "Nonlinear Dithering")

        let paper = PrinterSetting(key: "DymoContinuousPaper", label: "Continuous Paper", choices: ["0", "1"],
                                   currentValue: "0")
        #expect(PrinterSettingsViewModel.displayValue("1", of: paper) == "Enabled")     // built-in fallback
        #expect(PrinterSettingsViewModel.displayValue("", of: paper) == "Not set")
    }

    @Test func printerShowsModelWhenKnown() {
        var printer = Printer(queueName: "DYMO_LabelWriter_450_Turbo", status: .idle, statusDetail: "",
                              deviceURI: nil, isDefault: false)
        #expect(printer.displayName == "DYMO_LabelWriter_450_Turbo")
        printer.makeAndModel = "DYMO LabelWriter 450 Turbo"
        #expect(printer.displayName == "DYMO LabelWriter 450 Turbo")
    }
}

struct PrinterIconPathTests {
    @Test func readsIconPathFromPPD() {
        let ppd = """
            *ShortNickName: "DYMO LabelWriter 450 Turbo"
            *APPrinterIconPath: "/Library/Printers/DYMO/Icons/LW450T.icns"
            """
        #expect(CUPSParser.iconPath(fromPPD: ppd) == "/Library/Printers/DYMO/Icons/LW450T.icns")
    }

    @Test func ignoresMissingOrOddIconPaths() {
        #expect(CUPSParser.iconPath(fromPPD: "*ShortNickName: \"x\"") == nil)
        #expect(CUPSParser.iconPath(fromPPD: "*APPrinterIconPath: \"Icons/x.icns\"") == nil)   // relative
        #expect(CUPSParser.iconPath(fromPPD: "*APPrinterIconPath: \"/etc/passwd\"") == nil)    // no .icns
    }

    @Test func noPPDFolderMeansNoIcon() {
        let cups = CUPSService(runner: FakeCommandRunner())
        #expect(cups.iconPath(for: "DYMO_LabelWriter_450_Turbo") == nil)
    }
}

struct HelpTextTests {
    /// Every option that has its own icon also has its own help text.
    @Test func knownOptionsHaveOwnHelp() {
        for key in ["PageSize", "MediaType", "DymoContinuousPaper", "Resolution", "DymoHalftoning",
                    "DymoPrintDensity", "DymoPrintQuality", "cupsPrintQuality", "ColorModel", "CutMedia"] {
            #expect(HelpText.options[key] != nil, "missing help for \(key)")
            #expect(RowIcon.forOption(key: key) != RowIcon.fallbackOption, "missing icon for \(key)")
        }
    }

    @Test func unknownOptionGetsGeneralHelpWithItsName() {
        let text = HelpText.forOption(key: "BrMirror", label: "Mirror Printing")
        #expect(text.hasPrefix("\"Mirror Printing\" is a setting of this printer's driver."))
    }
}
