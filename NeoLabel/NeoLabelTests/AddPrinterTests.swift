//
//  AddPrinterTests.swift
//  NeoLabelTests
//
//  lpinfo parsers, lpadmin validation and argument arrays, the add and
//  change flows with a fake runner, and the setup sheet's ViewModel.
//

import Foundation
import Testing
@testable import NeoLabel

struct LPInfoParserTests {

    @Test func parsesDevicesAndSkipsBareBackends() {
        let devices = CUPSParser.devices(from: Fixtures.lpinfoV)
        #expect(devices.map(\.uri) == ["usb://Brother/QL-820NWB?serial=XXXX",
                                       "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX"])
        #expect(devices[1].deviceClass == "direct")
        #expect(devices[1].connectionType == .usb)
        #expect(devices[1].displayName == "usb://DYMO/LabelWriter 450 Turbo?serial=XXXX")
    }

    @Test func parsesDrivers() {
        let drivers = CUPSParser.drivers(from: Fixtures.lpinfoM)
        #expect(drivers.count == 9)
        #expect(drivers.last?.name == DriverModel.everywhere.name)
        #expect(drivers[2] == DriverModel(name: "Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz",
                                          makeAndModel: "DYMO LabelWriter 450 Turbo"))
        #expect(drivers.first(where: { $0.name == "raw" })?.makeAndModel == "Raw Queue")
        #expect(drivers.filter(\.isDriverless).isEmpty)
    }

    /// The bug from 16.12.: the short `lpinfo -m` was split at the first space,
    /// so lpadmin got ".../Resources/Brother" and CUPS failed with "empty PPD file".
    @Test func keepsSpacesInDriverNames() {
        let brother = CUPSParser.drivers(from: Fixtures.lpinfoM).first { $0.makeAndModel == "Brother QL-820NWB CUPS" }
        #expect(brother?.name == "Library/Printers/PPDs/Contents/Resources/Brother QL-820NWB CUPS.gz")
    }

    @Test func recognisesDriverlessEntries() {
        let drivers = CUPSParser.drivers(from: Fixtures.lpinfoMDriverless)
        #expect(drivers.filter(\.isDriverless).count == 1)
        #expect(!DriverModel.everywhere.isDriverless)
    }
}

struct LPAdminTests {
    let queues = CUPSParser.queueNames(from: Fixtures.lpstatE)
    let drivers = CUPSParser.drivers(from: Fixtures.lpinfoM)

    // MARK: Argument arrays (exact)

    @Test func buildsAddArguments() {
        #expect(LPAdmin.addArguments(name: "Brother_QL_820NWB_Everywhere", uri: "ipp://192.0.2.1/ipp/print",
                                     model: "everywhere")
                == ["-p", "Brother_QL_820NWB_Everywhere", "-E", "-v", "ipp://192.0.2.1/ipp/print", "-m", "everywhere"])
    }

    @Test func buildsRemoveArguments() {
        #expect(LPAdmin.removeArguments(name: "NeoLabelTest_Dymo") == ["-x", "NeoLabelTest_Dymo"])
    }

    @Test func buildsChangeArguments() {
        #expect(LPAdmin.changeArguments(name: "Q", uri: "ipp://192.0.2.1/ipp/print", model: nil)
                == ["-p", "Q", "-v", "ipp://192.0.2.1/ipp/print"])
        #expect(LPAdmin.changeArguments(name: "Q", uri: nil, model: "everywhere")
                == ["-p", "Q", "-m", "everywhere"])
        #expect(LPAdmin.changeArguments(name: "Q", uri: "usb://X", model: "raw")
                == ["-p", "Q", "-v", "usb://X", "-m", "raw"])
    }

    // MARK: Name

    @Test func acceptsValidNames() throws {
        try LPAdmin.validateName("Brother_QL_820NWB_Everywhere", existingQueues: queues)
        try LPAdmin.validateName("a", existingQueues: queues)
        try LPAdmin.validateName(String(repeating: "x", count: 127), existingQueues: queues)
    }

    @Test(arguments: ["", "with space", "Ümlaut", "a/b", "-p", "-evil", "a#b", String(repeating: "x", count: 128)])
    func rejectsInvalidNames(_ name: String) {
        #expect(throws: CUPSError.self) { try LPAdmin.validateName(name, existingQueues: queues) }
    }

    @Test func rejectsExistingNameIgnoringCase() {
        #expect(throws: CUPSError.invalidInput("A printer named \"dymo_labelwriter_450_turbo\" already exists.")) {
            try LPAdmin.validateName("dymo_labelwriter_450_turbo", existingQueues: queues)
        }
    }

    // MARK: URI

    @Test(arguments: ["ipp://192.0.2.1/ipp/print", "ipps://192.0.2.1:631/ipp/print", "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX",
                      "ippusb://Brother._ipp._tcp.local./?uuid=0", "dnssd://Brother%20QL._ipp._tcp.local./", "lpd://192.0.2.1/queue",
                      "socket://192.0.2.1:9100", "HTTP://192.0.2.1/"])
    func acceptsAllowedURIs(_ uri: String) throws {
        try LPAdmin.validateURI(uri)
    }

    @Test(arguments: ["", "-v", "-ipp://x", "file:///dev/null", "smb://server/share", "ipp://", "ipp://a b",
                      "ipp://a\tb", "ipp://a\nb", "ipp:192.0.2.1", "192.0.2.1", "ipp://x\u{7}"])
    func rejectsBadURIs(_ uri: String) {
        #expect(throws: CUPSError.self) { try LPAdmin.validateURI(uri) }
    }

    // MARK: Model

    @Test func acceptsOnlyListedModels() throws {
        try LPAdmin.validateModel("everywhere", available: [])
        try LPAdmin.validateModel("drv:///sample.drv/dymo.ppd", available: drivers)
        #expect(throws: CUPSError.self) { try LPAdmin.validateModel("DYMO LabelWriter 450", available: drivers) }
        #expect(throws: CUPSError.self) { try LPAdmin.validateModel("-m", available: drivers) }
        #expect(throws: CUPSError.self) { try LPAdmin.validateModel("", available: drivers) }
    }

    // MARK: Suggested name

    @Test func suggestsSafeNames() throws {
        #expect(LPAdmin.suggestedName(for: "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX") == "DYMO_LabelWriter_450_Turbo")
        #expect(LPAdmin.suggestedName(for: "usb://Brother/QL-820NWB?serial=XXXX") == "Brother_QL-820NWB")
        #expect(LPAdmin.suggestedName(for: "dnssd://Brother%20QL-820NWB._ipp._tcp.local./") == "Brother_QL-820NWB")
        #expect(LPAdmin.suggestedName(for: "ipp://192.0.2.1/ipp/print") == "192_0_2_1")
        #expect(LPAdmin.suggestedName(for: "ipp://") == "New_Printer")
        for uri in ["usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX", "ipp://192.0.2.1/ipp/print", "socket://-x"] {
            try LPAdmin.validateName(LPAdmin.suggestedName(for: uri), existingQueues: [])
        }
    }

    @Test func displayCommandIsSafeToPaste() {
        #expect(CommandResult.displayCommand("/usr/sbin/lpadmin", ["-p", "Q", "-v", "usb://D/L%20450?serial=X"])
                == "/usr/sbin/lpadmin -p Q -v 'usb://D/L%20450?serial=X'")
        #expect(CommandResult.displayCommand("/bin/echo", ["it's"]) == "/bin/echo 'it'\\''s'")
    }
}

@MainActor
struct AddPrinterFlowTests {
    let fake = FakeCommandRunner()
    let newName = "Brother_QL_820NWB_Everywhere"
    let uri = "ipp://192.0.2.1/ipp/print"

    var service: PrinterService { PrinterService(cups: CUPSService(runner: fake)) }

    init() {
        fake.answer(["-l", "-m"], tool: "lpinfo", with: Fixtures.lpinfoM)
        fake.answer(["-v"], tool: "lpinfo", with: Fixtures.lpinfoV)
    }

    @Test func addsAndVerifies() async throws {
        fake.answer(["-e"], with: Fixtures.lpstatE, Fixtures.lpstatE + newName + "\n")
        fake.answer(["-v"], tool: "lpstat", with: "device for \(newName): \(uri)\n")
        fake.answer(["-p", newName, "-l"], with: Fixtures.brotherAirPrintOptions)
        fake.answer(["-p", newName], with: "printer-make-and-model='Brother QL-820NWB'")

        let check = try await service.addPrinter(name: newName, uri: uri, model: "everywhere")

        #expect(check.isVerified)
        #expect(check.notes.contains("Driver reported: Brother QL-820NWB"))
        let index = try #require(fake.executables.firstIndex(of: "/usr/sbin/lpadmin"))
        #expect(fake.calls[index] == ["-p", newName, "-E", "-v", uri, "-m", "everywhere"])
    }

    @Test func reportsURIMismatchAndMissingOptions() async throws {
        fake.answer(["-e"], with: Fixtures.lpstatE, Fixtures.lpstatE + newName + "\n")
        fake.answer(["-v"], tool: "lpstat", with: "device for \(newName): ipp://192.0.2.1/other\n")

        let check = try await service.addPrinter(name: newName, uri: uri, model: "everywhere")

        #expect(!check.isVerified)
        #expect(check.problems.contains("lpstat -v reports ipp://192.0.2.1/other, expected \(uri)."))
        #expect(check.problems.contains("lpoptions -l returned no options that could be parsed."))
    }

    @Test func rejectsBeforeRunningLPAdmin() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        await #expect(throws: CUPSError.self) {
            try await service.addPrinter(name: "DYMO_LabelWriter_450_Turbo", uri: uri, model: "everywhere")
        }
        await #expect(throws: CUPSError.self) {
            try await service.addPrinter(name: newName, uri: "file:///etc/passwd", model: "everywhere")
        }
        await #expect(throws: CUPSError.self) {
            try await service.addPrinter(name: newName, uri: uri, model: "free text driver")
        }
        #expect(!fake.executables.contains("/usr/sbin/lpadmin"))
    }

    @Test func authorizationErrorShowsTerminalCommand() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.fail(["-p", newName, "-E", "-v", uri, "-m", "everywhere"],
                  stderr: "lpadmin: Forbidden\n")
        await #expect(throws: CUPSError.notAuthorized(
            command: "/usr/sbin/lpadmin -p \(newName) -E -v \(uri) -m everywhere")) {
            try await service.addPrinter(name: newName, uri: uri, model: "everywhere")
        }
    }

    @Test func otherLPAdminErrorsKeepStderr() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.fail(["-p", newName, "-E", "-v", uri, "-m", "everywhere"],
                  stderr: "lpadmin: Unable to query printer: No route to host\n")
        await #expect(throws: CUPSError.lpadminFailed(
            command: "/usr/sbin/lpadmin -p \(newName) -E -v \(uri) -m everywhere", exitCode: 1,
            explanation: "The printer did not answer. Check that it is switched on and reachable at this address.",
            details: "lpadmin: Unable to query printer: No route to host")) {
            try await service.addPrinter(name: newName, uri: uri, model: "everywhere")
        }
    }

    @Test func changeLogsOldValuesAndChecksDriver() async throws {
        let queue = "DYMO_LabelWriter_450_Turbo"
        let log = CommandLog()
        let service = PrinterService(cups: CUPSService(runner: fake), log: log)
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-v"], tool: "lpstat", with: Fixtures.lpstatV)
        fake.answer(["-p", queue], with: Fixtures.dymoAttributes, "printer-make-and-model='DYMO Label Printer'")
        fake.answer(["-p", queue, "-l"], with: Fixtures.dymoOptions)

        let check = try await service.changeQueue(name: queue, uri: nil, model: "drv:///sample.drv/dymo.ppd")

        #expect(check.isVerified)
        #expect(fake.calls.contains(["-p", queue, "-m", "drv:///sample.drv/dymo.ppd"]))
        let note = try #require(log.entries.first?.note)
        #expect(note.contains("printer-make-and-model=DYMO LabelWriter 450 Turbo"))
        #expect(note.contains("device-uri=usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX"))
    }

    @Test func changeReportsDriverMismatch() async throws {
        let queue = "DYMO_LabelWriter_450_Turbo"
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-p", queue], with: Fixtures.dymoAttributes)
        fake.answer(["-p", queue, "-l"], with: Fixtures.dymoOptions)

        let check = try await service.changeQueue(name: queue, uri: nil, model: "drv:///sample.drv/dymo.ppd")

        #expect(check.problems == ["Driver reports DYMO LabelWriter 450 Turbo, expected DYMO Label Printer."])
    }

    @Test func addChecksPPDDriver() async throws {
        fake.answer(["-e"], with: Fixtures.lpstatE, Fixtures.lpstatE + newName + "\n")
        fake.answer(["-v"], tool: "lpstat", with: "device for \(newName): \(uri)\n")
        fake.answer(["-p", newName, "-l"], with: Fixtures.dymoOptions)
        fake.answer(["-p", newName], with: "printer-make-and-model='Generic PostScript Printer'")

        let check = try await service.addPrinter(name: newName, uri: uri, model: "drv:///sample.drv/dymo.ppd")

        #expect(check.problems == ["Driver reports Generic PostScript Printer, expected DYMO Label Printer."])
    }

    @Test func connectionOnlyChangeSkipsDriverList() async {
        let queue = "DYMO_LabelWriter_450_Turbo"
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-v"], tool: "lpstat", with: Fixtures.lpstatV, "device for \(queue): usb://DYMO/Y\n")
        fake.answer(["-p", queue], with: Fixtures.dymoAttributes)
        fake.answer(["-p", queue, "-l"], with: Fixtures.dymoOptions)
        let mode = PrinterSetupViewModel.Mode.change(queue: queue, currentURI: "usb://DYMO/X",
                                                     currentDriverName: "DYMO LabelWriter 450 Turbo")
        let model = PrinterSetupViewModel(mode: mode, service: service) { _ in }

        model.manualURI = "usb://DYMO/Y"
        await model.submit()

        #expect(model.errorMessage == nil)
        #expect(model.queueCheck?.isVerified == true)
        #expect(fake.calls.contains(["-p", queue, "-v", "usb://DYMO/Y"]))
        #expect(!fake.executables.contains("/usr/sbin/lpinfo"))
    }

    // MARK: Setup sheet ViewModel

    @Test func setupModelBuildsPreviewAndFiltersDrivers() async {
        let model = PrinterSetupViewModel(mode: .add, service: service) { _ in }
        await model.loadDrivers()
        await model.scanDevices()

        #expect(model.devices.count == 2)
        #expect(model.commandPreview == "Choose a device and a driver.")

        model.selectedDeviceURI = model.devices[1].uri
        #expect(model.name == "DYMO_LabelWriter_450_Turbo")
        #expect(model.connectionType == .usb)

        model.manualURI = "  ipp://192.0.2.1/ipp/print "
        #expect(model.uri == "ipp://192.0.2.1/ipp/print")
        #expect(model.name == "192_0_2_1")

        model.name = "My_Label"
        model.manualURI = "ipp://192.0.2.2/ipp/print"
        #expect(model.name == "My_Label")    // typed names are kept

        model.selectedDriver = "everywhere"
        #expect(model.commandPreview == "/usr/sbin/lpadmin -p My_Label -E -v ipp://192.0.2.2/ipp/print -m everywhere")

        model.driverSearch = "450"
        #expect(model.visibleVendorDrivers.map(\.makeAndModel) == ["DYMO LabelWriter 450", "DYMO LabelWriter 450 Turbo"])
        #expect(model.driverlessDrivers.isEmpty)
    }

    @Test func changeModePreselectsMatchingDriverAndOnlySendsChanges() async {
        let mode = PrinterSetupViewModel.Mode.change(queue: "DYMO_LabelWriter_450_Turbo",
                                                     currentURI: "usb://DYMO/X",
                                                     currentDriverName: "DYMO LabelWriter 450 Turbo")
        let model = PrinterSetupViewModel(mode: mode, service: service) { _ in }
        await model.loadDrivers()

        #expect(model.selectedDriver == "Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz")
        #expect(model.arguments == nil)       // nothing changed yet

        // IPP Everywhere always gets -v, and is blocked for a USB device.
        model.selectedDriver = "everywhere"
        #expect(model.arguments == ["-p", "DYMO_LabelWriter_450_Turbo", "-v", "usb://DYMO/X", "-m", "everywhere"])
        #expect(model.selectedDriverProblem != nil)
        #expect(!model.canSubmit)

        model.selectedDriver = model.initialDriver
        model.manualURI = "usb://DYMO/Y"
        #expect(model.arguments == ["-p", "DYMO_LabelWriter_450_Turbo", "-v", "usb://DYMO/Y"])
    }

    @Test func driverPickedBeforeListLoadsIsKept() async {
        let mode = PrinterSetupViewModel.Mode.change(queue: "DYMO_LabelWriter_450_Turbo",
                                                     currentURI: uri,
                                                     currentDriverName: "DYMO LabelWriter 450 Turbo")
        let model = PrinterSetupViewModel(mode: mode, service: service) { _ in }

        // IPP Everywhere is clickable before lpinfo -m has answered.
        model.selectedDriver = "everywhere"
        await model.loadDrivers()

        #expect(model.selectedDriver == "everywhere")
        #expect(model.initialDriver == "Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz")
        #expect(model.arguments == ["-p", "DYMO_LabelWriter_450_Turbo", "-v", uri, "-m", "everywhere"])
        #expect(model.canSubmit)
    }

    // MARK: Driver checks and errors (Part A)

    @Test func addRejectsEverywhereOverUSBBeforeLPAdmin() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        await #expect(throws: CUPSError.self) {
            try await service.addPrinter(name: newName, uri: "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX",
                                         model: "everywhere")
        }
        #expect(!fake.executables.contains("/usr/sbin/lpadmin"))
    }

    @Test func changeToEverywhereAddsCurrentURI() async throws {
        let queue = "DYMO_LabelWriter_450_Turbo"
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-v"], tool: "lpstat", with: "device for \(queue): \(uri)\n")
        fake.answer(["-p", queue], with: Fixtures.dymoAttributes)
        fake.answer(["-p", queue, "-l"], with: Fixtures.dymoOptions)

        _ = try await service.changeQueue(name: queue, uri: nil, model: "everywhere")

        #expect(fake.calls.contains(["-p", queue, "-v", uri, "-m", "everywhere"]))
    }

    @Test func changeToEverywhereOnUSBQueueIsRejected() async {
        let queue = "DYMO_LabelWriter_450_Turbo"
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-v"], tool: "lpstat", with: Fixtures.lpstatV)
        await #expect(throws: CUPSError.self) {
            try await service.changeQueue(name: queue, uri: nil, model: "everywhere")
        }
        #expect(!fake.executables.contains("/usr/sbin/lpadmin"))
    }

    /// The exact stderr from `lpadmin -p <queue> -m everywhere` on a real Mac.
    @Test func explainsRealLPAdminErrorWithoutDeprecationLine() async {
        let queue = "DYMO_LabelWriter_450_Turbo"
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-v"], tool: "lpstat", with: "device for \(queue): \(uri)\n")
        fake.fail(["-p", queue, "-v", uri, "-m", "everywhere"], stderr: """
            lpadmin: Printer drivers are deprecated and will stop working in a future version of CUPS.
            lpadmin: Unable to copy PPD file.

            """)
        let model = PrinterSetupViewModel(mode: .change(queue: queue, currentURI: uri, currentDriverName: nil),
                                          service: service) { _ in }
        model.selectedDriver = "everywhere"
        await model.submit()

        let message = model.errorMessage ?? ""
        #expect(message.hasPrefix("CUPS could not install the selected driver."))
        #expect(message.contains("lpadmin: Unable to copy PPD file."))
        #expect(!message.contains("deprecated"))
        #expect(model.queueCheck == nil)
    }

    @Test func refreshesMainListAlsoAfterError() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.fail(["-p", newName, "-E", "-v", uri, "-m", "everywhere"], stderr: "lpadmin: Unable to query printer\n")
        var finished: [String] = []
        let model = PrinterSetupViewModel(mode: .add, service: service) { finished.append($0) }
        model.manualURI = uri
        model.name = newName
        model.selectedDriver = "everywhere"

        await model.submit()

        #expect(model.errorMessage != nil)
        #expect(finished == [newName])
    }

    @Test func verifiedAddShowsSuccessAndCloses() async {
        fake.answer(["-e"], with: Fixtures.lpstatE, Fixtures.lpstatE + newName + "\n")
        fake.answer(["-v"], tool: "lpstat", with: "device for \(newName): \(uri)\n")
        fake.answer(["-p", newName, "-l"], with: Fixtures.brotherAirPrintOptions)
        fake.answer(["-p", newName], with: "printer-make-and-model='Brother QL-820NWB'")
        let model = PrinterSetupViewModel(mode: .add, service: service) { _ in }
        model.manualURI = uri
        model.name = newName
        model.selectedDriver = "everywhere"

        await model.submit()

        #expect(model.successMessage == "Printer \"\(newName)\" was added and verified.")
        #expect(model.showingOutcome)
        #expect(model.outcomeTitle == "Printer Added")
        #expect(model.outcomeMessage.hasPrefix("✓"))
    }

    @Test func failedAddStaysOpenWithoutSuccess() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.fail(["-p", newName, "-E", "-v", uri, "-m", "everywhere"], stderr: "lpadmin: Unable to query printer\n")
        let model = PrinterSetupViewModel(mode: .add, service: service) { _ in }
        model.manualURI = uri
        model.name = newName
        model.selectedDriver = "everywhere"

        await model.submit()

        #expect(model.successMessage == nil)
        #expect(model.showingOutcome)
        #expect(model.outcomeTitle == "Printer Not Added")
        #expect(model.outcomeMessage.contains("did not answer") || model.outcomeMessage.contains("query"))
    }

    @Test func loadErrorsAreKeptApartAndSurviveSubmit() async {
        fake.fail(["-v"], tool: "lpinfo", stderr: "lpinfo: Unable to connect\n")
        fake.fail(["-l", "-m"], tool: "lpinfo", stderr: "lpinfo: Internal error\n")
        fake.answer(["-e"], with: Fixtures.lpstatE)
        let model = PrinterSetupViewModel(mode: .add, service: service) { _ in }

        await model.scanDevices()
        await model.loadDrivers()
        #expect(model.loadErrors.count == 2)                  // second does not overwrite the first
        #expect(model.loadErrors[0].hasPrefix("Device scan failed"))
        #expect(model.loadErrors[1].hasPrefix("Loading drivers failed"))

        model.manualURI = uri
        model.name = newName
        model.selectedDriver = "everywhere"
        await model.submit()
        #expect(model.loadErrors.count == 2)                  // submit keeps them
    }

    @Test func addCannotRunTwice() async {
        fake.answer(["-e"], with: Fixtures.lpstatE, Fixtures.lpstatE + newName + "\n")
        fake.answer(["-v"], tool: "lpstat", with: "device for \(newName): ipp://192.0.2.1/other\n")
        let model = PrinterSetupViewModel(mode: .add, service: service) { _ in }
        model.manualURI = uri
        model.name = newName
        model.selectedDriver = "everywhere"

        await model.submit()

        #expect(model.queueCheck?.isVerified == false)    // added, but with problems
        #expect(!model.canSubmit)
        #expect(model.successMessage == nil)
        #expect(model.outcomeTitle == "Printer Not Added")   // popup says it, window stays open
        #expect(model.outcomeMessage.hasPrefix("✗"))
    }
}

struct DriverRuleTests {
    @Test(arguments: ["ipp://192.0.2.1/ipp/print", "ipps://192.0.2.1/ipp/print",
                      "dnssd://Brother%20QL-820NWB._ipp._tcp.local./", "ippusb://Brother/QL-820NWB", "IPP://x"])
    func everywhereAllowedOverIPP(_ uri: String) {
        #expect(LPAdmin.unsupportedReason(model: "everywhere", uri: uri) == nil)
    }

    @Test(arguments: ["usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX", "socket://192.0.2.1:9100",
                      "lpd://192.0.2.1/q", "https://192.0.2.1/", ""])
    func everywhereBlockedOtherwise(_ uri: String) {
        #expect(LPAdmin.unsupportedReason(model: "everywhere", uri: uri) != nil)
    }

    @Test func vendorDriversAreNeverBlocked() {
        #expect(LPAdmin.unsupportedReason(model: "Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz",
                                          uri: "usb://DYMO/X") == nil)
        #expect(LPAdmin.unsupportedReason(model: nil, uri: "usb://DYMO/X") == nil)
    }

    @Test func usbReasonNamesTheConnection() {
        let reason = LPAdmin.unsupportedReason(model: "everywhere", uri: "usb://DYMO/X") ?? ""
        #expect(reason.contains("USB"))
    }

    @Test func deprecationLineIsOnlyAWarning() {
        #expect(LPAdmin.cleanedOutput(
            "lpadmin: Printer drivers are deprecated and will stop working in a future version of CUPS.\n") == "")
        #expect(LPAdmin.explanation(for: "lpadmin: Unable to connect to “DYMO:0”: nodename nor servname provided, or not known")
                .contains("IPP Everywhere"))
    }
}

struct DriverSuggestionTests {
    /// Drivers from a real Mac (2026-12-13), plus one Brother driver as a
    /// vendor might name it.
    let drivers = [
        DriverModel(name: "drv:///sample.drv/dymo.ppd", makeAndModel: "DYMO Label Printer"),
        DriverModel(name: "Library/Printers/PPDs/Contents/Resources/lw.ppd.gz", makeAndModel: "DYMO LabelWriter"),
        DriverModel(name: "Library/Printers/PPDs/Contents/Resources/lw450.ppd.gz", makeAndModel: "DYMO LabelWriter 450"),
        DriverModel(name: "Library/Printers/PPDs/Contents/Resources/lw450dl.ppd.gz", makeAndModel: "DYMO LabelWriter 450 DUO Label"),
        DriverModel(name: "Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz", makeAndModel: "DYMO LabelWriter 450 Turbo"),
        DriverModel(name: "Library/Printers/PPDs/Contents/Resources/lw450tt.ppd.gz", makeAndModel: "DYMO LabelWriter 450 Twin Turbo"),
        DriverModel(name: "Library/Printers/PPDs/Contents/Resources/lw4xl.ppd.gz", makeAndModel: "DYMO LabelWriter 4XL"),
        DriverModel(name: "Library/Printers/PPDs/Contents/Resources/brother_ql820nwb.ppd", makeAndModel: "Brother QL-820NWB"),
        DriverModel(name: "everywhere", makeAndModel: "IPP Everywhere"),
    ]

    @Test func deviceNames() {
        #expect(LPAdmin.deviceName(for: "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX")
                == "DYMO LabelWriter 450 Turbo")
        #expect(LPAdmin.deviceName(for: "dnssd://Brother%20QL-820NWBc._ipp._tcp.local./?uuid=X")
                == "Brother QL-820NWBc")
    }

    @Test func dymoTurboGetsTurboDriver() {
        #expect(LPAdmin.suggestedDriver(for: "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX", in: drivers)
                == "Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz")
        #expect(LPAdmin.suggestedDriver(for: "usb://DYMO/LabelWriter%20450?serial=X", in: drivers)
                == "Library/Printers/PPDs/Contents/Resources/lw450.ppd.gz")
    }

    @Test func brotherVariantMatchesVendorDriver() {
        #expect(LPAdmin.suggestedDriver(for: "dnssd://Brother%20QL-820NWBc._ipp._tcp.local./", in: drivers)
                == "Library/Printers/PPDs/Contents/Resources/brother_ql820nwb.ppd")
        #expect(LPAdmin.suggestedDriver(for: "usb://Brother/QL-820NWB?serial=X", in: drivers)
                == "Library/Printers/PPDs/Contents/Resources/brother_ql820nwb.ppd")
    }

    @Test func withoutVendorDriverIPPGetsEverywhereUSBGetsNothing() {
        let noBrother = drivers.filter { !$0.makeAndModel.hasPrefix("Brother") }
        #expect(LPAdmin.suggestedDriver(for: "dnssd://Brother%20QL-820NWBc._ipp._tcp.local./", in: noBrother)
                == "everywhere")
        #expect(LPAdmin.suggestedDriver(for: "usb://Brother/QL-820NWB?serial=X", in: noBrother) == nil)
        #expect(LPAdmin.suggestedDriver(for: "ipp://192.0.2.1/ipp/print", in: drivers) == "everywhere")
    }

    @Test func genericDriverIsNotSuggestedForUnknownModel() {
        #expect(LPAdmin.suggestedDriver(for: "usb://DYMO/LabelWriter%20999?serial=X", in: drivers) == nil)
    }

    @MainActor @Test func suggestionFollowsDeviceUntilUserPicks() async {
        let fake = FakeCommandRunner()
        fake.answer(["-l", "-m"], tool: "lpinfo", with: Fixtures.lpinfoM)
        let model = PrinterSetupViewModel(mode: .add, service: PrinterService(cups: CUPSService(runner: fake))) { _ in }
        await model.loadDrivers()

        model.selectedDeviceURI = "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX"
        #expect(model.selectedDriver == "Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz")
        #expect(model.suggestedDriverEntry?.makeAndModel == "DYMO LabelWriter 450 Turbo")

        model.manualURI = "ipp://192.0.2.1/ipp/print"
        #expect(model.selectedDriver == "everywhere")

        model.selectedDriver = "drv:///sample.drv/dymo.ppd"      // the user's own pick
        model.manualURI = ""
        #expect(model.selectedDriver == "drv:///sample.drv/dymo.ppd")
    }

    @MainActor @Test func deviceChosenBeforeDriversLoadGetsSuggestionAfterLoad() async {
        let fake = FakeCommandRunner()
        fake.answer(["-l", "-m"], tool: "lpinfo", with: Fixtures.lpinfoM)
        let model = PrinterSetupViewModel(mode: .add, service: PrinterService(cups: CUPSService(runner: fake))) { _ in }

        model.selectedDeviceURI = "usb://DYMO/LabelWriter%20450%20Turbo?serial=XXXX"
        #expect(model.selectedDriver == nil)
        await model.loadDrivers()
        #expect(model.selectedDriver == "Library/Printers/PPDs/Contents/Resources/lw450t.ppd.gz")
    }
}

@MainActor
struct RemovePrinterTests {
    let fake = FakeCommandRunner()
    let queue = "Brother_QL_820NWB"
    /// lpstat -e after the Brother queue is gone.
    let lpstatEAfter = """
        Brother_Label_Printer_QL_820NWB
        DYMO_LabelWriter_450_Turbo

        """

    var service: PrinterService { PrinterService(cups: CUPSService(runner: fake)) }

    @Test func removesQueueAndChecksItIsGone() async throws {
        fake.answer(["-e"], with: Fixtures.lpstatE, lpstatEAfter)
        try await service.removePrinter(name: queue)
        #expect(fake.calls.contains(["-x", queue]))
        #expect(fake.executables.contains(LPAdmin.path))
    }

    @Test func unknownQueueNeverRunsLPAdmin() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        await #expect(throws: CUPSError.self) {
            try await service.removePrinter(name: "-x")
        }
        #expect(!fake.executables.contains(LPAdmin.path))
    }

    @Test func queueStillListedAfterwardsIsAnError() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)   // CUPS keeps listing it
        await #expect(throws: CUPSError.self) {
            try await service.removePrinter(name: queue)
        }
    }

    @Test func lpadminErrorIsShownAndQueueStays() async {
        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.fail(["-x", queue], stderr: "lpadmin: Forbidden\n")
        let viewModel = PrinterSettingsViewModel(service: service)
        await viewModel.refresh()
        await viewModel.select(queue)
        await viewModel.removeSelectedPrinter()
        #expect(viewModel.actionResult?.succeeded == false)
        #expect(viewModel.actionResult?.title == "Printer Not Removed")
        #expect(viewModel.selectedQueue == queue)
    }

    @Test func viewModelRemovesSelectedSelectsNextAndForgetsHidden() async throws {
        let suite = "NeoLabelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        fake.answer(["-e"], with: Fixtures.lpstatE)
        fake.answer(["-p"], with: Fixtures.lpstatP)
        fake.answer(["-d"], with: Fixtures.lpstatD)
        let viewModel = PrinterSettingsViewModel(service: service, defaults: defaults)
        await viewModel.refresh()
        await viewModel.toggleShowHidden()
        await viewModel.setHidden(true, queue: queue)
        await viewModel.select(queue)
        #expect(viewModel.selectedQueue == queue)
        #expect(viewModel.removeCommand == "/usr/sbin/lpadmin -x \(queue)")
        #expect(viewModel.removalWarning.contains("default printer"))   // Brother is the default here
        #expect(viewModel.removalWarning.hasSuffix("Runs: /usr/sbin/lpadmin -x \(queue)"))

        fake.answer(["-e"], with: lpstatEAfter)   // used from the check after lpadmin on
        await viewModel.removeSelectedPrinter()

        #expect(fake.calls.contains(["-x", queue]))
        #expect(viewModel.actionResult == ActionResult(succeeded: true, title: "Printer Removed",
                                                       message: "\(queue) was removed. CUPS no longer lists it."))
        #expect(viewModel.selectedQueue != queue)
        #expect(!viewModel.printers.contains { $0.queueName == queue })
        #expect(!viewModel.isHidden(queue))
        #expect(defaults.stringArray(forKey: PrinterSettingsViewModel.hiddenQueuesKey) == [])
    }
}

struct MissingPathHintTests {
    @Test(arguments: ["ipp://192.0.2.1", "ipp://192.0.2.1/", "ipps://printer.local"])
    func hintsWithoutPath(uri: String) {
        #expect(LPAdmin.missingPathHint(for: uri) != nil)
    }

    @Test(arguments: ["ipp://192.0.2.1/ipp/print", "socket://192.0.2.1:9100", "usb://DYMO/LabelWriter%20450",
                      "ipp://Brother%20Label%20Printer%20QL-820NWB._ipp._tcp.local./", "", "ipp://"])
    func noHintOtherwise(uri: String) {
        #expect(LPAdmin.missingPathHint(for: uri) == nil)
    }

    @Test func hintNamesTheFullURI() {
        #expect(LPAdmin.missingPathHint(for: "ipp://192.0.2.1")?.contains("ipp://192.0.2.1/ipp/print") == true)
    }
}
