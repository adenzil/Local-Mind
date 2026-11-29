import XCTest

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testNavigationAndSourceInspector() {
        let app = XCUIApplication()
        app.launch()
        let continueButton = app.buttons["Continue to Library"]
        if continueButton.waitForExistence(timeout: 2) { continueButton.click() }

        XCTAssertTrue(press("1", in: app, until: app.windows["All Documents"]))

        XCTAssertTrue(press("2", in: app, until: app.textFields["search-input"]))

        XCTAssertTrue(press("3", in: app, until: app.textFields["ask-input"]))

        XCTAssertTrue(press("f", in: app, until: app.textFields["search-input"]))

        XCTAssertTrue(press("4", in: app, until: app.windows["Indexing"]))

        let inspectorButton = app.buttons["source-inspector"]
        XCTAssertTrue(inspectorButton.exists)
        let inspector = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label BEGINSWITH %@", "empty-source-inspector", "No source selected"
        )).firstMatch
        let inspectorShortcut: XCUIElement.KeyModifierFlags = [.control, .command]
        if inspector.exists {
            XCTAssertTrue(press("i", modifiers: inspectorShortcut, in: app, until: inspector, appears: false))
        }
        XCTAssertTrue(press("i", modifiers: inspectorShortcut, in: app, until: inspector))
        let doneButton = app.buttons["Done"]
        if doneButton.exists {
            XCTAssertTrue(press(XCUIKeyboardKey.escape.rawValue, modifiers: [], in: app, until: inspector, appears: false))
        } else {
            XCTAssertTrue(press("i", modifiers: inspectorShortcut, in: app, until: inspector, appears: false))
        }
    }

    @MainActor private func press(_ key: String, modifiers: XCUIElement.KeyModifierFlags = .command,
                                  in app: XCUIApplication, until element: XCUIElement, appears: Bool = true) -> Bool {
        for _ in 0..<2 {
            app.activate()
            app.typeKey(key, modifierFlags: modifiers)
            let reached = appears ? element.waitForExistence(timeout: 3) : element.waitForNonExistence(timeout: 3)
            if reached { return true }
        }
        return false
    }
}
