import XCTest

/// With a real Mac at the other end, showing made-up mail: bin/pair starts one.
@MainActor final class PairTests: XCTestCase {
    func testPairing() async throws {
        let code = ProcessInfo.processInfo.environment["SMEW_INVITE"] ?? ""
        try XCTSkipIf(code.isEmpty, "bin/pair runs this")
        continueAfterFailure = false
        let app = XCUIApplication()
        func text(_ part: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
        func keep(_ name: String) {
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            (picture.name, picture.lifetime) = (name, .keepAlways)
            add(picture)
        }
        app.open(try XCTUnwrap(URL(string: "smew://pair?host=8.8.8.8&port=1&id=a&key=" + String(repeating: "0", count: 64))))
        XCTAssert(text("isn't a code from Smew").waitForExistence(timeout: 10))
        app.buttons["close"].tap()

        app.open(try XCTUnwrap(URL(string: code)))
        XCTAssert(text("Get your mail from").waitForExistence(timeout: 10))
        XCTAssertFalse(text("a day for the cabin").exists) // nothing before the owner says yes
        keep("ask")
        app.buttons["yes"].tap()
        XCTAssert(text("a day for the cabin").waitForExistence(timeout: 15))
        try? await Task.sleep(for: .seconds(1))
        keep("paired")

        // It's still paired after a start, and what's done here is done there.
        app.terminate()
        app.launch()
        XCTAssert(text("a day for the cabin").waitForExistence(timeout: 15))
        try? await Task.sleep(for: .seconds(1))
        let from = text("a day for the cabin").coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: -130, dy: 0)), withVelocity: 400, thenHoldForDuration: 0.2)
        XCTAssert(text("seen, now in All Mail").waitForExistence(timeout: 3))
        try? await Task.sleep(for: .seconds(10)) // the time to undo it

        app.buttons["Menu"].tap()
        text("Your Mac").tap()
        XCTAssert(text("Connected").waitForExistence(timeout: 5))
        keep("mac")
        app.buttons["forget this Mac"].tap()
        XCTAssert(text("a day for the moon").waitForExistence(timeout: 10))
    }
}
