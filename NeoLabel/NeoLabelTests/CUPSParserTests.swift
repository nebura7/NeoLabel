//
//  CUPSParserTests.swift
//  NeoLabelTests
//
//  Parser tests with real (sanitised) CUPS output from Fixtures.swift.
//

import Testing
@testable import NeoLabel

struct CUPSParserTests {

    @Test func parsesQueueNames() {
        #expect(CUPSParser.queueNames(from: Fixtures.lpstatE) == [
            "Brother_Label_Printer_QL_820NWB", "Brother_QL_820NWB", "DYMO_LabelWriter_450_Turbo",
        ])
    }

    @Test func parsesIdleStatus() {
        let statuses = CUPSParser.queueStatuses(from: Fixtures.lpstatP)
        #expect(statuses.count == 2)
        #expect(statuses["Brother_QL_820NWB"]?.status == .idle)
        #expect(statuses["Brother_QL_820NWB"]?.detail == "is idle. enabled since Wed Dec 2 17:20:52 2026")
    }

    @Test func parsesPrintingAndDisabledStatusWithReason() {
        let statuses = CUPSParser.queueStatuses(from: Fixtures.lpstatPBusyAndDisabled)
        #expect(statuses["Brother_QL_820NWB"]?.status == .printing)
        #expect(statuses["DYMO_LabelWriter_450_Turbo"]?.status == .disabled)
        #expect(statuses["DYMO_LabelWriter_450_Turbo"]?.detail.hasSuffix("Paused") == true)
    }

    @Test func parsesDeviceURIsAndConnectionTypes() {
        let uris = CUPSParser.deviceURIs(from: Fixtures.lpstatV)
        #expect(uris["DYMO_LabelWriter_450_Turbo"] == "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX")
        #expect(ConnectionType(deviceURI: uris["DYMO_LabelWriter_450_Turbo"]) == .usb)
        #expect(ConnectionType(deviceURI: uris["Brother_QL_820NWB"]) == .ippOverUSB)
        #expect(ConnectionType(deviceURI: uris["BrotherQL820NWB-Label"]) == .ipp)
        #expect(ConnectionType(deviceURI: "dnssd://Foo._ipp._tcp.local./") == .dnssd)
        #expect(ConnectionType(deviceURI: nil) == .unknown)
    }

    @Test func parsesDefaultQueue() {
        #expect(CUPSParser.defaultQueue(from: Fixtures.lpstatD) == "Brother_QL_820NWB")
        #expect(CUPSParser.defaultQueue(from: Fixtures.lpstatDNone) == nil)
    }

    @Test func parsesBrotherOfficialOptions() throws {
        let settings = CUPSParser.settings(from: Fixtures.brotherOfficialOptions)
        #expect(settings.map(\.key) == ["PageSize", "MediaType", "ColorModel", "CutMedia", "cupsPrintQuality"])

        let pageSize = try #require(settings.first)
        #expect(pageSize.label == "Media Size")
        #expect(pageSize.currentValue == "29x90mm")
        #expect(pageSize.choices.count == 15)
        #expect(!pageSize.choices.contains { $0.hasPrefix("Custom.") })

        let mediaType = settings[1]
        #expect(mediaType.choices == ["Labels", "Roll"])
        #expect(mediaType.currentValue == "Labels")
    }

    @Test func parsesBrotherAirPrintOptions() {
        let settings = CUPSParser.settings(from: Fixtures.brotherAirPrintOptions)
        let quality = settings.first { $0.key == "cupsPrintQuality" }
        #expect(quality?.label == "Quality")
        #expect(quality?.choices == ["Normal", "High"])
        #expect(quality?.currentValue == "Normal")
    }

    @Test func parsesDymoOptionsWithoutHardcodedNames() {
        let settings = CUPSParser.settings(from: Fixtures.dymoOptions)
        #expect(settings.count == 6)
        let density = settings.first { $0.key == "DymoPrintDensity" }
        #expect(density?.label == "Print Density")
        #expect(density?.choices == ["Light", "Medium", "Normal", "Dark"])
        #expect(density?.currentValue == "Normal")
        #expect(settings.first?.currentValue == "w176h292")
    }

    @Test func ignoresLinesWithoutSeparator() {
        #expect(CUPSParser.setting(fromLine: "garbage") == nil)
    }

    @Test func parsesQuotedAttributes() {
        let attributes = CUPSParser.attributes(from: Fixtures.dymoAttributes)
        #expect(attributes["printer-make-and-model"] == "DYMO LabelWriter 450 Turbo")
        #expect(attributes["PageSize"] == "w176h292")
        #expect(attributes["printer-location"] == "")
        #expect(CUPSParser.attributes(from: "a=b\\ c")["a"] == "b c")
    }
}

struct NoPrinterTests {
    @Test func lpstatWithoutPrintersIsAnEmptyList() async throws {
        let fake = FakeCommandRunner()
        fake.fail(["-e"], tool: "lpstat", stderr: "lpstat: No destinations added.\n")
        #expect(try await CUPSService(runner: fake).queueNames().isEmpty)
    }

    @Test func sameTextFromAnotherToolStaysAnError() async {
        let fake = FakeCommandRunner()
        fake.fail(["-p", "Q"], tool: "lpoptions", stderr: "lpoptions: No destinations added.\n")
        await #expect(throws: CUPSError.self) {
            _ = try await CUPSService(runner: fake).attributes(for: "Q")
        }
    }
}
