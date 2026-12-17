//
//  NeoLabelUITests.swift
//  NeoLabelUITests
//
//  Starts the real app and checks that the main window comes up with the
//  sidebar buttons. Only reads CUPS (lpstat, lpoptions); clicks nothing, so
//  no printer queue is changed and no label is printed.
//
//  Note: XCUIApplication.launch() first quits any running NeoLabel, also one
//  started from Xcode for debugging. Run these tests when that is fine.
//

import XCTest

final class NeoLabelUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testMainWindowShowsSidebarActions() throws {
        let app = XCUIApplication()
        app.launch()

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "Main window did not appear")

        // The three actions at the bottom of the sidebar.
        XCTAssertTrue(window.buttons["Add Printer"].waitForExistence(timeout: 10))
        XCTAssertTrue(window.buttons["Remove"].exists)
        XCTAssertTrue(window.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hidden ('")).firstMatch.exists)
    }
}
