//
//  SecurityTests.swift
//  NeoLabelTests
//
//  Passwords in printer URIs never reach the screen or a log.
//

import Foundation
import Testing
@testable import NeoLabel

struct RedactionTests {
    @Test func hidesPasswordKeepsUserAndHost() {
        #expect(Redaction.hidingPasswords("ipp://anna:secret@10.0.0.5/ipp/print")
                == "ipp://anna:•••@10.0.0.5/ipp/print")
        #expect(Redaction.hidingPasswords("device for Q: socket://u:p%40ss@printer:9100")
                == "device for Q: socket://u:•••@printer:9100")
    }

    @Test func leavesUrisWithoutPasswordAlone() {
        for text in ["usb://DYMO/LabelWriter%20450%20Turbo?serial=1",
                     "ipp://anna@host/ipp", "socket://10.0.0.5:9100",
                     "dnssd://Brother._ipp._tcp.local./?uuid=1"] {
            #expect(Redaction.hidingPasswords(text) == text)
        }
    }

    @Test func commandLineIsRedactedButArgumentsStayReal() {
        let result = CommandResult(executable: LPAdmin.path,
                                   arguments: ["-p", "Q", "-v", "ipp://anna:secret@host/ipp"],
                                   exitCode: 0, stdout: "", stderr: "", timedOut: false)
        #expect(!result.commandLine.contains("secret"))
        #expect(result.arguments.contains("ipp://anna:secret@host/ipp"))
    }
}

@MainActor
struct RedactedLogTests {
    @Test func logAndCopyAllNeverContainThePassword() async {
        let log = CommandLog()
        let fake = FakeCommandRunner()
        fake.answer(["-v"], with: "device for Q: ipp://anna:secret@host/ipp\n")
        let runner = LoggingCommandRunner(wrapped: fake, log: log)

        let result = await runner.run(CUPSService.lpstatPath, ["-v"], timeout: 1)
        log.note("Before changing Q: device-uri=ipp://anna:secret@host/ipp")

        #expect(result.stdout.contains("secret"))       // the app itself still gets the real value
        #expect(!log.allText.contains("secret"))
        #expect(log.allText.contains("anna:•••@host"))
    }

    @Test func failedCommandMessageIsRedacted() async {
        let fake = FakeCommandRunner()
        let arguments = ["-p", "Q", "-v", "ipp://anna:secret@host/ipp"]
        fake.fail(arguments, tool: "lpadmin", stderr: "lpadmin: Unable to connect to ipp://anna:secret@host/ipp\n")
        let cups = CUPSService(runner: fake)
        do {
            try await cups.runLPAdmin(arguments)
            Issue.record("expected an error")
        } catch {
            #expect(!error.localizedDescription.contains("secret"))
        }
    }
}

struct UnencryptedWarningTests {
    @Test func warnsOnlyForUnencryptedNetworkSchemes() {
        for uri in ["ipp://10.0.0.5/ipp/print", "IPP://host/ipp", "http://host:631/ipp",
                    "socket://10.0.0.5:9100", "lpd://host/queue"] {
            #expect(LPAdmin.unencryptedWarning(for: uri) != nil, "\(uri)")
        }
        for uri in ["ipps://host/ipp/print", "usb://DYMO/LabelWriter", "ippusb://x",
                    "dnssd://Brother._ipps._tcp.local./", "", "ipp"] {
            #expect(LPAdmin.unencryptedWarning(for: uri) == nil, "\(uri)")
        }
    }
}
