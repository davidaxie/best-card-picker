import XCTest

@MainActor
final class CardPickerUITests: XCTestCase {
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"] + extra
        app.launch()
        return app
    }

    @MainActor
    func testGasTileOneTap() {
        let app = launch()
        app.buttons["tile-gas_ev"].tap()
        let name = app.staticTexts["answerCardName"]
        XCTAssertTrue(name.waitForExistence(timeout: 2))
        XCTAssertEqual(name.label, "Chase Sapphire Preferred")
        XCTAssertEqual(app.staticTexts["answerValue"].label, "3x · 6.0 cents per dollar")
    }

    @MainActor
    func testCostcoIsVisaOnly() {
        let app = launch()
        app.buttons["tile-costco"].tap()
        XCTAssertTrue(app.staticTexts["answerCardName"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.staticTexts["answerCardName"].label, "Chase Freedom Unlimited")
    }

    @MainActor
    func testOfflineModeDisablesNearby() {
        let app = launch(["-offline"])
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(app.staticTexts["offlineNotice"].waitForExistence(timeout: 2)
                      || app.otherElements["offlineNotice"].exists
                      || app.cells.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Offline mode is on'")).firstMatch.exists)
    }

    /// PRD: a category grid answer takes one tap and shows in under 200 ms.
    /// The app measures tap to rendered answer itself (XCUITest's own tap
    /// and wait overhead is over a second, so it can't measure this).
    @MainActor
    func testGridAnswerUnder200ms() {
        let app = launch()
        for tile in ["restaurant", "gas_ev", "costco", "drugstore", "us_supermarket"] {
            app.buttons["tile-\(tile)"].tap()
            let latency = app.staticTexts["answerLatencyMs"]
            XCTAssertTrue(latency.waitForExistence(timeout: 2), tile)
            let ms = Int(latency.label) ?? .max
            XCTAssertLessThan(ms, 200, "\(tile) took \(ms) ms")
            print("grid-latency \(tile): \(ms) ms")
        }
    }

    /// Every tile on the grid gives a card, not "No card accepted".
    @MainActor
    func testEveryTileGivesACard() {
        let app = launch()
        let tiles = ["restaurant": "Restaurant", "us_supermarket": "Grocery", "gas_ev": "Gas", "drugstore": "Drugstore",
                     "costco": "Costco", "wholesale_club": "Warehouse club", "hotel_direct": "Hotel",
                     "rideshare_transit": "Transit / parking", "rental_car": "Rental car", "airline_direct": "Airline",
                     "streaming": "Streaming", "general": "Anything else"]
        for (tile, title) in tiles.sorted(by: { $0.key < $1.key }) {
            let button = app.buttons["tile-\(tile)"]
            if !button.isHittable { app.swipeUp() }
            button.tap()
            // The answer names the tile just tapped, so a missed tap can't pass on the last answer.
            let place = app.staticTexts["answerPlace"]
            XCTAssertTrue(place.waitForExistence(timeout: 2), tile)
            XCTAssertEqual(place.label, title, tile)
            XCTAssertTrue(app.staticTexts["answerCardName"].exists, tile)
            XCTAssertFalse(app.staticTexts["No card accepted"].exists, tile)
        }
    }

    /// A chain from the bundled store list answers by name, with no location.
    @MainActor
    func testStoreSearchByName() {
        let app = launch()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 2))
        search.tap()
        search.typeText("Trader Joe")
        let row = app.buttons["store-Trader Joe's"]
        XCTAssertTrue(row.waitForExistence(timeout: 2))
        row.tap()
        XCTAssertTrue(app.staticTexts["answerCardName"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.staticTexts["answerCardName"].label, "Amex Gold")
    }

    /// A name that isn't in the list says so and keeps the grid.
    @MainActor
    func testUnknownStoreKeepsTheGrid() {
        let app = launch()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 2))
        search.tap()
        search.typeText("Qzxv")
        XCTAssertTrue(app.staticTexts["storeNoMatch"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["tile-gas_ev"].exists)
    }

    /// The card editor refuses a pasted card number and keeps the card unchanged.
    @MainActor
    func testCardEditorRefusesACardNumber() {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        app.buttons["myCards"].tap()
        let card = app.buttons["card-amex-gold"]
        XCTAssertTrue(card.waitForExistence(timeout: 2))
        card.tap()
        let digits = app.textFields["Last 4 or 5 digits (optional)"]
        XCTAssertTrue(digits.waitForExistence(timeout: 2))
        digits.tap()
        digits.typeText("4" + String(repeating: "1", count: 15))   // a well-known test number, built at runtime
        let done = app.buttons["keyboardDone"]   // the number pad has no return key
        XCTAssertTrue(done.waitForExistence(timeout: 2))
        done.tap()
        app.buttons["saveCard"].tap()
        // The refusal is an alert, so it shows wherever the field is scrolled.
        let alert = app.alerts["Can't save this card"]
        XCTAssertTrue(alert.waitForExistence(timeout: 2))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Amex Gold: '")).firstMatch.exists)
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["saveCard"].exists, "the editor must stay open")
        // The typed card number is gone from the screen.
        XCTAssertEqual(digits.value as? String, "Last 4 or 5 digits (optional)")
        // Nothing was saved: reopened, the field is still empty.
        app.buttons["Cancel"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 2))
        card.tap()
        XCTAssertTrue(digits.waitForExistence(timeout: 2))
        XCTAssertEqual(digits.value as? String, "Last 4 or 5 digits (optional)")
    }

    /// At the largest accessibility text size the grid is one tile a row, so
    /// labels such as "Warehouse club" never break mid-word.
    @MainActor
    func testLargestTextUsesOneTileARow() {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let tile = app.buttons["tile-restaurant"]
        XCTAssertTrue(tile.waitForExistence(timeout: 2))
        XCTAssertGreaterThan(tile.frame.width, app.windows.firstMatch.frame.width * 0.8)
    }

    /// Offline mode turned on in Settings switches the Map tab off.
    @MainActor
    func testOfflineToggleInSettings() {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        let toggle = app.switches["offlineToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 2))
        let knob = toggle.switches.firstMatch   // tapping the row's label doesn't flip a Form toggle
        (knob.exists ? knob : toggle).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["offlineNotice"].waitForExistence(timeout: 2))
    }
}
