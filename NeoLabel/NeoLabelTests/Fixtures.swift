//
//  Fixtures.swift
//  NeoLabelTests
//
//  Real CUPS output captured with LC_ALL=C on a Mac with a Brother QL-820NWB
//  and a Dymo LabelWriter 450 Turbo. Sanitised: serial -> XXXX, UUID -> zeros,
//  IP -> 192.0.2.1 (documentation range), user names removed.
//

import Foundation

enum Fixtures {
    static let lpstatE = """
        Brother_Label_Printer_QL_820NWB
        Brother_QL_820NWB
        DYMO_LabelWriter_450_Turbo

        """

    /// `lpstat -l -e` for the same queues: the first one is a printer macOS only
    /// found on the network (type "network", no printer URI, its own address).
    static let lpstatLE = """
        Brother_Label_Printer_QL_820NWB network none ipp://Brother%20Label%20Printer%20QL-820NWB._ipp._tcp.local./
        Brother_QL_820NWB permanent ipp://localhost/printers/Brother_QL_820NWB ippusb://Brother%20Label%20Printer%20QL-820NWB._ipp._tcp.local./?uuid=00000000-0000-0000-0000-000000000000
        DYMO_LabelWriter_450_Turbo permanent ipp://localhost/printers/DYMO_LabelWriter_450_Turbo usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX

        """

    static let lpstatP = """
        printer Brother_QL_820NWB is idle.  enabled since Wed Dec  2 17:20:52 2026
        printer DYMO_LabelWriter_450_Turbo is idle.  enabled since Wed Nov  4 19:16:38 2026

        """

    /// Not captured live: built from the CUPS lpstat format to cover the other states.
    static let lpstatPBusyAndDisabled = """
        printer Brother_QL_820NWB now printing Brother_QL_820NWB-12.  enabled since Wed Dec  2 17:20:52 2026
        printer DYMO_LabelWriter_450_Turbo disabled since Wed Nov  4 19:16:38 2026 -
        \tPaused

        """

    static let lpstatV = """
        device for Brother_QL_820NWB: ippusb://Brother%20Label%20Printer%20QL-820NWB._ipp._tcp.local./?uuid=00000000-0000-0000-0000-000000000000
        device for DYMO_LabelWriter_450_Turbo: usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX
        device for BrotherQL820NWB-Label: ipp://192.0.2.1/ipp/print

        """

    static let lpstatD = "system default destination: Brother_QL_820NWB\n"
    static let lpstatDNone = "no system default destination\n"

    /// Official Brother driver (from the earlier analysis).
    static let brotherOfficialOptions = """
        PageSize/Media Size: 12x12mm 17x54mm 17x87mm 23x23mm 24x24mm 29x42mm 29x52mm 29x54mm 29x62mm *29x90mm 38x90mm 39x48mm 58x58mm 60x86mm 62x100mm Custom.WIDTHxHEIGHT
        MediaType/Media Type: *Labels Roll
        ColorModel/Output Mode: *Gray
        CutMedia/CutMedia: None Auto *EndOfPage EndOfJob
        cupsPrintQuality/cupsPrintQuality: Draft *Normal High

        """

    /// Brother via AirPrint (IPP over USB), captured live.
    static let brotherAirPrintOptions = """
        ColorModel/Color Mode: *Gray
        cupsPrintQuality/Quality: *Normal High
        CutMedia/CutMedia: None *EndOfPage EndOfJob
        PageSize/Media Size: *12x12mm 17x54mm 17x87mm 23x23mm 24x24mm 29x42mm 29x52mm 29x54mm 29x62mm 29x90mm 38x90mm 39x48mm 58x58mm 60x86mm 62x100mm Custom.WIDTHxHEIGHT
        MediaType/MediaType: labels roll *any

        """

    /// Same as above after `-o cupsPrintQuality=High`, to simulate a successful write.
    static let brotherAirPrintOptionsHigh = brotherAirPrintOptions
        .replacingOccurrences(of: "*Normal High", with: "Normal *High")

    /// Dymo LabelWriter 450 Turbo, captured live (shortened PageSize list).
    static let dymoOptions = """
        PageSize/Media Size: w154h64 w72h154 w72h72 30334_2-1_4_in_x_1-1_4_in w167h288.1 *w176h292 w36h144 Custom.WIDTHxHEIGHT
        DymoContinuousPaper/Continuous Paper: *0 1
        Resolution/Output Resolution: *300dpi 300x600dpi
        DymoHalftoning/Halftoning: Default *ErrorDiffusion NLL
        DymoPrintDensity/Print Density: Light Medium *Normal Dark
        DymoPrintQuality/Print Quality: *Text Graphics

        """

    static let dymoAttributes = """
        copies=1 device-uri=usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX finishings=3 job-sheets=none,none PageSize=w176h292 printer-info='DYMO LabelWriter 450 Turbo' printer-is-shared=false printer-location printer-make-and-model='DYMO LabelWriter 450 Turbo' printer-state=3

        """

    /// `lpinfo -v`, captured live (serials replaced). "network ipp" lines are
    /// backends without a device and must be skipped.
    static let lpinfoV = """
        direct usb://Brother/QL-820NWB?serial=XXXX
        direct usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX
        network smb
        network https
        network ipps
        network ipp
        network http
        network lpd
        network socket

        """

    /// `lpinfo -l -m`, a shortened live capture. The Brother vendor driver has
    /// spaces in its name, which is why the long form is read.
    static let lpinfoM = """
        Model:  name = drv:///sample.drv/dymo.ppd
                natural_language = en
                make-and-model = DYMO Label Printer
                device-id = 
        Model:  name = Library/Printers/PPDs/Contents/Resources/lw450.ppd.gz
                natural_language = en
                make-and-model = DYMO LabelWriter 450
                device-id = 
        Model:  name = Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz
                natural_language = en
                make-and-model = DYMO LabelWriter 450 Turbo
                device-id = 
        Model:  name = Library/Printers/PPDs/Contents/Resources/lw550.ppd.gz
                natural_language = en
                make-and-model = DYMO LabelWriter 550
                device-id = 
        Model:  name = Library/Printers/PPDs/Contents/Resources/Brother QL-820NWB CUPS.gz
                natural_language = en
                make-and-model = Brother QL-820NWB CUPS
                device-id = MFG: Brother;MDL: QL-820NWB;
        Model:  name = drv:///sample.drv/generic.ppd
                natural_language = en
                make-and-model = Generic PostScript Printer
                device-id = CMD:PS;
        Model:  name = raw
                natural_language = en
                make-and-model = Raw Queue
                device-id = 
        Model:  name = drv:///sample.drv/zebra.ppd
                natural_language = en
                make-and-model = Zebra ZPL Label Printer
                device-id = 
        Model:  name = everywhere
                natural_language = en_US
                make-and-model = IPP Everywhere™
                device-id = CMD:PwgRaster

        """

    /// Not captured (none installed here): a driverless entry as cups-filters lists it.
    static let lpinfoMDriverless = lpinfoM + """
        Model:  name = driverless:ipp://192.0.2.1/ipp/print
                natural_language = en
                make-and-model = Brother QL-820NWB, driverless, cups-filters 2.0
                device-id = 

        """
}
