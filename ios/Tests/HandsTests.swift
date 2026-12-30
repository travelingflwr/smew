import XCTest

/// With real fingers, and on an iPad with real keys: what each does to the page.
@MainActor final class HandsTests: XCTestCase {
    private let app = XCUIApplication()
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = pad ? .landscapeLeft : .portrait
        app.launch()
        if !text("wants a day for the moon").waitForExistence(timeout: 15) { print("TREE", app.debugDescription); XCTFail("the list never came") }
        try? await Task.sleep(for: .seconds(1)) // the page folds to fit
    }

    private func text(_ part: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
    private func keep(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
    private func swipe(_ part: String, by x: CGFloat, hold: TimeInterval = 0.2) {
        let from = text(part).coordinate(withNormalizedOffset: CGVector(dx: x < 0 ? 0.9 : 0.1, dy: 0.5))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: x, dy: 0)), withVelocity: 400, thenHoldForDuration: hold)
    }

    func testSwipes() {
        keep("list")
        swipe("The moon wasn't home", by: -130)
        XCTAssert(text("1 email seen").waitForExistence(timeout: 15))
        keep("seen")
        app.buttons["undo"].tap()
        XCTAssert(text("The moon wasn't home").waitForExistence(timeout: 15))
        swipe("The rocket has two seats", by: pad ? 270 : 200)
        XCTAssert(text("To Captain Marzipan").waitForExistence(timeout: 15))
        keep("draft")
        app.buttons["never mind"].tap()
        app.buttons["close"].tap()
        swipe("The moon wasn't home", by: 20) // a nudge does nothing
        XCTAssertFalse(app.buttons["close"].waitForExistence(timeout: 1))
    }

    func testTapAndHold() {
        text("Captain Marzipan wants").tap()
        XCTAssert(text("room for you and one sandwich").waitForExistence(timeout: 15))
        keep("mail")
        app.buttons["close"].tap()
        text("Captain Marzipan wants").press(forDuration: 1)
        XCTAssert(app.buttons["Why it's here"].waitForExistence(timeout: 15))
        keep("hold")
        app.buttons["Why it's here"].tap()
        XCTAssert(text("nobody answered yet").waitForExistence(timeout: 15))
        keep("why")
    }

    func testWriting() {
        text("Captain Marzipan wants").tap()
        XCTAssert(app.buttons["forward"].waitForExistence(timeout: 15))
        XCTAssert(text("crew photo.png").waitForExistence(timeout: 15))
        keep("picture")
        app.buttons["forward"].tap()
        app.textFields["To"].typeText("quack")
        let quack = app.buttons["Sir Quacksalot <quack@example.com>"]
        XCTAssert(quack.waitForExistence(timeout: 15))
        keep("forward")
        quack.tap()
        app.buttons["forward"].tap()
        XCTAssert(text("Forwarding to Sir Quacksalot").waitForExistence(timeout: 15))
        app.buttons["undo"].tap()
        XCTAssert(app.buttons["never mind"].waitForExistence(timeout: 15))
        app.buttons["never mind"].tap()
        app.buttons["close"].tap()

        app.buttons["write"].tap()
        XCTAssert(app.textFields["Subject"].waitForExistence(timeout: 15))
        app.buttons["send"].tap()
        XCTAssert(text("Who is it to?").waitForExistence(timeout: 15))
        app.textFields["To"].tap()
        app.textFields["To"].typeText("kim\n") // Enter takes the first of those shown
        XCTAssert((app.textFields["To"].value as? String)?.hasPrefix("Kim the Kraken <kim@") == true)
        app.textFields["Subject"].tap()
        app.textFields["Subject"].typeText("The pond")
        keep("new")
        app.buttons["never mind"].tap()
        XCTAssert(app.buttons["bring it back"].waitForExistence(timeout: 15))
        app.buttons["bring it back"].tap()
        XCTAssertEqual(app.textFields["Subject"].value as? String, "The pond")
        app.buttons["copy to…"].tap()
        XCTAssert(app.textFields["Cc"].waitForExistence(timeout: 15))
        app.textFields["Cc"].typeText("quack")
        XCTAssertEqual(app.textFields["Cc"].value as? String, "quack")
        keep("cc")
    }

    func testKeys() throws {
        try XCTSkipUnless(pad, "an iPhone has no keyboard")
        func key(_ key: String, _ held: XCUIElement.KeyModifierFlags = []) { app.typeKey(key, modifierFlags: held) }
        // The same as Escape, which the Simulator doesn't pass on from a test.
        func back() { key(".", .command) }
        key("j")
        keep("picked")
        key("1")
        XCTAssert(text("To Captain Marzipan").waitForExistence(timeout: 15))
        back() // the draft
        XCTAssert(app.buttons["close"].waitForExistence(timeout: 15))
        XCTAssertFalse(text("To Captain Marzipan").exists)
        back() // the mail
        XCTAssert(app.buttons["close"].waitForNonExistence(timeout: 15))
        key("l")
        keep("let go")
        XCTAssert(text("seen, now in All Mail").waitForExistence(timeout: 15))
        key("u")
        key("?")
        XCTAssert(text("Pick something").waitForExistence(timeout: 15))
        keep("keys")
        back()
        key("w")
        XCTAssert(text("nobody answered yet").waitForExistence(timeout: 15))
        back() // from the line to type in
        XCTAssert(text("nobody answered yet").waitForNonExistence(timeout: 15))
        key("n")
        XCTAssert(text("New email").waitForExistence(timeout: 15))
        back()
        XCTAssert(text("New email").waitForNonExistence(timeout: 15))
        key("s")
        XCTAssert(text("1 email seen").waitForExistence(timeout: 15))
    }
}
