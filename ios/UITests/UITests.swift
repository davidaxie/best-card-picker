import CoreLocation
import XCTest

@MainActor
final class CardPickerUITests: XCTestCase {
    /// An existing install with David's six cards (data/cards.json).
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-fixtureCards"] + extra
        app.launch()
        return app
    }

    /// A fresh install: no cards, catalog search open.
    private func launchFresh(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"] + extra
        app.launch()
        return app
    }

    @MainActor
    func testGasTileOneTap() {
        let app = launch()
        app.buttons["tile-gas"].tap()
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
        let app = launch(["-measureLatency"])
        for tile in ["restaurant", "gas", "costco", "drugstore", "us_supermarket"] {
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
        let tiles = ["restaurant": "Restaurant", "us_supermarket": "Grocery", "gas": "Gas", "ev_charging": "EV charging", "drugstore": "Drugstore",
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
        XCTAssertTrue(app.buttons["tile-gas"].exists)
    }

    /// The tapped tile reads as selected, and the abroad switch sits right
    /// under the answer, so flipping it shows the answer change without scrolling.
    @MainActor
    func testSelectedTileAndAbroadSwitchByTheAnswer() {
        let app = launch()
        let gas = app.buttons["tile-gas"]
        gas.tap()
        let name = app.staticTexts["answerCardName"]
        XCTAssertTrue(name.waitForExistence(timeout: 2))
        XCTAssertTrue(gas.isSelected, "VoiceOver hears the tapped tile as selected")
        XCTAssertFalse(app.buttons["tile-us_supermarket"].isSelected)
        let abroad = app.switches["foreignToggle"]
        XCTAssertTrue(abroad.isHittable, "no scrolling to reach it")
        XCTAssertLessThan(abroad.frame.minY, gas.frame.minY, "above the grid, next to the answer")
    }

    /// With location denied, "Which card here?" offers the Settings app (the only
    /// way back after "Don't Allow"), and the Map, zoomed out to the whole
    /// country, asks to zoom in instead of offering to search all of it.
    @MainActor
    func testLocationDeniedOffersSettingsAndZoomIn() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-fixtureCards"]
        app.resetAuthorizationStatus(for: .location)
        // Even if a step fails: later tests start from "not asked".
        addTeardownBlock { app.resetAuthorizationStatus(for: .location) }
        app.launch()
        app.buttons["Which card here?"].firstMatch.tap()
        let deny = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        XCTAssertTrue(deny.waitForExistence(timeout: 5))
        deny.tap()
        XCTAssertTrue(app.buttons["hereOpenSettings"].waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["zoomInToSearch"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["searchThisArea"].exists)
    }

    /// A live text size change on the Map tab (Apple's Dynamic Type audit makes
    /// several) once left the list under the map empty until the app restarted.
    @MainActor
    func testMapListSurvivesTextSizeChange() throws {
        // A busy street, so the list is long: stores around you, then the saved places.
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 45.53437, longitude: -122.62074))
        XCUIApplication().resetAuthorizationStatus(for: .location)   // so the stores load after Allow
        addTeardownBlock { XCUIApplication().resetAuthorizationStatus(for: .location) }
        let app = launch(["-savedPlaces"])
        app.tabBars.buttons["Map"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }   // iOS asks only the first time
        let saved = app.descendants(matching: .any)["saved-Trader Joe's"]
        let list = app.collectionViews.firstMatch   // swiping the screen's middle would pan the map
        func reach() -> Bool {
            for _ in 0..<8 where !(saved.exists && saved.isHittable) { list.swipeUp() }
            return saved.exists && saved.isHittable
        }
        XCTAssertTrue(list.waitForExistence(timeout: 3))
        // The stores come from Apple Maps, so this needs the network.
        let stores = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'nearby-'")).firstMatch
        try XCTSkipUnless(stores.waitForExistence(timeout: 20), "No stores from Apple Maps: is the Mac online?")
        XCTAssertTrue(reach())
        list.swipeUp()   // to the end of the list
        try app.performAccessibilityAudit(for: .dynamicType) { _ in true }   // only for the size changes
        // Rows show again without touching the list, which used to stay empty.
        let row = list.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'nearby-' OR identifier BEGINSWITH 'saved-'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertTrue(reach())
    }

    /// The card editor refuses a pasted card number and keeps the card unchanged.
    @MainActor
    func testCardEditorRefusesACardNumber() {
        let app = launch()
        app.tabBars.buttons["Cards"].tap()
        let card = app.buttons["card-amex-gold"]
        XCTAssertTrue(card.waitForExistence(timeout: 2))
        card.tap()
        let edit = app.buttons["editRules"]
        XCTAssertTrue(scrollTo(edit, in: app))
        edit.tap()
        let digits = app.textFields["Last 4 or 5 digits (optional)"]
        XCTAssertTrue(digits.waitForExistence(timeout: 2))
        digits.tap()
        digits.typeText("4" + String(repeating: "1", count: 15))   // a well-known test number, built at runtime
        // Save works with the number pad still up (testKeyboardDoneBar covers Done).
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
        XCTAssertTrue(edit.waitForExistence(timeout: 2))
        edit.tap()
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

    /// A saved place row is one element tests can find, and its swipe actions
    /// offer Test alert only while Saved place alerts are on: with them off,
    /// an arrival posts nothing, so Test alert would do nothing either.
    @MainActor
    func testTestAlertOnlyWithAlertsOn() {
        XCUIApplication().resetAuthorizationStatus(for: .location)   // a "Don't Allow" from an earlier run would block +
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 37.3349, longitude: -122.0090))
        let app = launch(["-offline"])   // no Apple Maps lookups; + still finds the spot
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func answer(_ prompt: String) {   // iOS asks only the first time
            let button = springboard.buttons[prompt]
            if button.waitForExistence(timeout: 3) { button.tap() }
        }
        app.tabBars.buttons["Map"].tap()
        app.buttons["addPlaceHere"].tap()
        answer("Allow While Using App")
        let name = app.textFields["placeName"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Trader Joe's")
        let save = app.buttons["savePlaceHere"]
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: save)
        waitForExpectations(timeout: 15)
        save.tap()

        let row = app.otherElements["saved-Trader Joe's"]
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        row.swipeLeft()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["Test alert"].exists)
        row.swipeRight()

        let toggle = app.switches["alertsToggle"]
        let knob = toggle.switches.firstMatch
        (knob.exists ? knob : toggle).tap()
        answer("Allow")
        answer("Keep Only While Using")
        expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: toggle)
        waitForExpectations(timeout: 5)
        row.swipeLeft()
        XCTAssertTrue(app.buttons["Test alert"].waitForExistence(timeout: 2))
    }

    /// App Store review: Settings > About shows the version, the disclaimer, the
    /// privacy policy and support links, and the store list's license in full.
    @MainActor
    func testAboutFromSettings() {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        let about = app.buttons["aboutLink"]
        XCTAssertTrue(scrollTo(about, in: app))
        about.tap()
        let version = element("appVersion", in: app)
        XCTAssertTrue(version.waitForExistence(timeout: 2))
        XCTAssertTrue(version.label.hasPrefix("Card Picker, Version "), version.label)
        XCTAssertTrue(text(containing: "not affiliated with or endorsed by any card issuer", in: app).exists)
        XCTAssertTrue(text(containing: "Check with your issuer before relying on them", in: app).exists)
        XCTAssertEqual(element("privacyPolicyLink", in: app).label, "Privacy policy")
        XCTAssertEqual(element("supportLink", in: app).label, "Support")
        XCTAssertEqual(element("supportEmailLink", in: app).label, "Email support")
        let license = text(containing: "Redistributions in binary form must reproduce the above copyright notice", in: app)
        XCTAssertTrue(scrollTo(license, in: app))
        XCTAssertTrue(text(containing: "name-suggestion-index contributors", in: app).exists)
        XCTAssertTrue(text(containing: "PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS", in: app).exists)
    }

    // MARK: Cards tab and catalog (PRD 6, 12, 13)

    /// Swipes up until the element is hittable (Lists load rows lazily).
    @discardableResult
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, swipes: Int = 8) -> Bool {
        for _ in 0..<swipes {
            if element.exists && element.isHittable { return true }
            app.swipeUp()
        }
        return element.exists && element.isHittable
    }

    /// An element by identifier, whatever its type (LabeledContent rows aren't plain static texts).
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func text(containing words: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func catalogSearch(_ app: XCUIApplication) -> XCUIElement {
        app.searchFields["Card, bank or nickname (CSP, Amex Plat)"]
    }

    /// Search, open the result, Add, then Done on "Just got this card?".
    private func addFromCatalog(_ app: XCUIApplication, query: String, id: String, before: (() -> Void)? = nil) {
        let search = catalogSearch(app)
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText(query)
        let row = app.buttons["catalog-\(id)"]
        XCTAssertTrue(row.waitForExistence(timeout: 3), id)
        row.tap()
        before?()
        let add = app.buttons["addToMyCards"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        let done = app.buttons["justGotDone"]
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        done.tap()
    }

    /// PRD 12: from the Pick tab, Sapphire Reserve is added in 4 taps (Cards,
    /// Add a card, the result, Add) and the next answer for flights uses it.
    @MainActor
    func testAddReserveInFourTapsThenItAnswersFlights() {
        let app = launch()
        app.tabBars.buttons["Cards"].tap()                  // 1
        app.buttons["addCard"].tap()                        // 2
        let search = catalogSearch(app)
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("reserve")
        app.buttons["catalog-chase-sapphire-reserve"].tap() // 3
        let pick = app.staticTexts["wouldBePick"]
        XCTAssertTrue(scrollTo(pick, in: app))              // swipes, not taps
        XCTAssertTrue(pick.label.hasPrefix("With your cards, this would be your pick for: "), pick.label)
        XCTAssertTrue(pick.label.contains("Airlines (direct)"), pick.label)
        app.buttons["addToMyCards"].tap()                   // 4
        XCTAssertTrue(app.buttons["justGotDone"].waitForExistence(timeout: 3))
        app.buttons["justGotDone"].tap()
        XCTAssertTrue(app.buttons["card-chase-sapphire-reserve"].waitForExistence(timeout: 3))
        app.tabBars.buttons["Pick"].tap()
        let airline = app.buttons["tile-airline_direct"]
        XCTAssertTrue(scrollTo(airline, in: app))
        airline.tap()
        XCTAssertTrue(app.staticTexts["answerCardName"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.staticTexts["answerCardName"].label, "Chase Sapphire Reserve")
    }

    /// PRD Q2 and 6.10: a fresh install starts empty with the catalog open; with
    /// no cards, the Pick tab, the Cards tab and the Here sheet say "Add your cards".
    @MainActor
    func testFreshInstallEmptyStates() {
        let app = launchFresh()
        XCTAssertTrue(catalogSearch(app).waitForExistence(timeout: 3), "the catalog opens on first launch")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["No cards yet"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["addCardEmpty"].exists)
        app.tabBars.buttons["Pick"].tap()
        XCTAssertTrue(app.staticTexts["Add your cards to get answers."].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["tile-gas"].exists)
        app.buttons["addCardsPrompt"].tap()
        XCTAssertTrue(catalogSearch(app).waitForExistence(timeout: 3), "Add a card opens the catalog")
    }

    /// The Here sheet (widget tap) with no card offers Add a card: it closes
    /// the sheet and opens the catalog, the second time too.
    @MainActor
    func testHereSheetAddACardOpensTheCatalog() {
        let app = launchFresh()
        XCTAssertTrue(catalogSearch(app).waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for attempt in 1...2 {
            // As if from outside the app; iOS asks "Open in Card Picker?" first (a widget tap doesn't).
            XCUIDevice.shared.system.open(URL(string: "bestcard://here")!)
            let open = springboard.buttons["Open"]
            if open.waitForExistence(timeout: 3) { open.tap() }
            let add = app.buttons["addCardsPrompt"].firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 3), "attempt \(attempt)")
            add.tap()
            XCTAssertTrue(catalogSearch(app).waitForExistence(timeout: 3), "Add a card opens the catalog, attempt \(attempt)")
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.buttons["addCardEmpty"].waitForExistence(timeout: 2))
        }
    }

    /// With every card turned off, the Pick tab says so and opens My cards.
    @MainActor
    func testAllCardsOffSaysTurnOneOn() {
        let app = launch()
        app.tabBars.buttons["Cards"].tap()
        // Bottom row first: the Undo banner sits over the bottom of the list.
        for id in ["amex-blue-cash-everyday", "citi-aa-platinum", "united-explorer", "chase-freedom-unlimited", "chase-sapphire-preferred", "amex-gold"] {
            let row = app.buttons["card-\(id)"]
            XCTAssertTrue(scrollTo(row, in: app), id)
            row.swipeLeft()
            app.buttons["Turn off"].firstMatch.tap()
        }
        app.tabBars.buttons["Pick"].tap()
        XCTAssertTrue(app.staticTexts["All your cards are turned off. Turn one on to get answers."].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["addCardsPrompt"].exists)
        app.buttons["openMyCards"].tap()
        XCTAssertTrue(app.buttons["card-amex-gold"].waitForExistence(timeout: 2))
        XCTAssertFalse(catalogSearch(app).exists)
    }

    /// PRD 12: BofA Customized Cash asks for the 3% category with Gas
    /// preselected; the card's rules follow the answer.
    @MainActor
    func testAddWithAnAnswer() {
        let app = launchFresh()
        addFromCatalog(app, query: "customized", id: "bofa-customized-cash") {
            let gas = app.buttons["choice-choice-gas"]
            XCTAssertTrue(self.scrollTo(gas, in: app))
            XCTAssertTrue(gas.isSelected)
            app.buttons["choice-choice-dining"].tap()
            XCTAssertTrue(app.buttons["choice-choice-dining"].isSelected)
            XCTAssertFalse(gas.isSelected)
        }
        app.tabBars.buttons["Pick"].tap()
        app.buttons["tile-restaurant"].tap()
        XCTAssertTrue(app.staticTexts["answerValue"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.staticTexts["answerValue"].label, "3% · 3.0 cents per dollar")
        app.buttons["tile-gas"].tap()
        XCTAssertTrue(app.staticTexts["answerPlace"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.staticTexts["answerValue"].label, "1% · 1.0 cents per dollar")
    }

    /// PRD 12: Remove, then Undo within 8 s, restores the card, its place and
    /// its cap switch.
    @MainActor
    func testRemoveThenUndoRestoresCardAndCaps() {
        let app = launch()
        app.tabBars.buttons["Cards"].tap()
        let cap = app.switches["cap-amex-gold-restaurant"]
        XCTAssertTrue(scrollTo(cap, in: app))
        let knob = cap.switches.firstMatch
        (knob.exists ? knob : cap).tap()
        XCTAssertEqual(cap.value as? String, "1")
        app.swipeDown(); app.swipeDown()
        let gold = app.buttons["card-amex-gold"]
        XCTAssertTrue(gold.waitForExistence(timeout: 2))
        let firstY = gold.frame.minY
        gold.swipeLeft()
        app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["undoMessage"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.staticTexts["undoMessage"].label, "Removed Amex Gold.")
        XCTAssertFalse(gold.exists)
        app.buttons["undoButton"].tap()
        XCTAssertTrue(gold.waitForExistence(timeout: 2))
        XCTAssertEqual(gold.frame.minY, firstY, accuracy: 1, "back in its old place")
        XCTAssertTrue(scrollTo(cap, in: app))
        XCTAssertEqual(cap.value as? String, "1", "its cap switch is back on")
    }

    /// PRD 6.6: the Undo banner goes away by itself after about 8 seconds.
    @MainActor
    func testUndoBannerExpires() {
        let app = launch()
        app.tabBars.buttons["Cards"].tap()
        let gold = app.buttons["card-amex-gold"]
        XCTAssertTrue(gold.waitForExistence(timeout: 2))
        gold.swipeLeft()
        app.buttons["Turn off"].firstMatch.tap()
        let banner = app.staticTexts["undoMessage"]
        XCTAssertTrue(banner.waitForExistence(timeout: 2))
        XCTAssertEqual(banner.label, "Turned off Amex Gold.")
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: banner)
        wait(for: [gone], timeout: 12)
    }

    /// PRD 12: removing the last card shows the empty state everywhere; Undo brings the cards back.
    @MainActor
    func testRemoveAllCardsShowsEmptyStateThenUndo() {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        let removeAll = app.buttons["removeAllCards"]
        XCTAssertTrue(scrollTo(removeAll, in: app))
        removeAll.tap()
        // The dialog's button, not the Settings row with the same label.
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Remove all cards' AND identifier != 'removeAllCards'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 2))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["undoMessage"].waitForExistence(timeout: 2))
        app.tabBars.buttons["Pick"].tap()
        XCTAssertTrue(app.staticTexts["Add your cards to get answers."].waitForExistence(timeout: 2))
        app.tabBars.buttons["Cards"].tap()
        XCTAssertTrue(app.staticTexts["No cards yet"].waitForExistence(timeout: 2))
        app.buttons["undoButton"].tap()
        XCTAssertTrue(app.buttons["card-amex-gold"].waitForExistence(timeout: 2))
    }

    /// PRD 12: an edited catalog card shows "Edited by you"; Reset restores the
    /// rules and keeps the nickname.
    @MainActor
    func testEditThenResetToCatalogRules() {
        let app = launch()
        app.tabBars.buttons["Cards"].tap()
        app.buttons["card-amex-gold"].tap()
        let edit = app.buttons["editRules"]
        XCTAssertTrue(scrollTo(edit, in: app))
        edit.tap()
        let name = app.textFields["cardName"]
        XCTAssertTrue(name.waitForExistence(timeout: 2))
        name.tap()
        name.typeText(" card\n")   // Return puts the keyboard away
        let addRule = app.buttons["Add rule"]
        XCTAssertTrue(scrollTo(addRule, in: app))
        addRule.tap()
        app.buttons["saveCard"].tap()
        let edited = element("editedByYou", in: app)
        XCTAssertTrue(scrollTo(edited, in: app))
        app.buttons["resetCard"].tap()
        XCTAssertFalse(element("editedByYou", in: app).waitForExistence(timeout: 1))
        XCTAssertTrue(app.staticTexts["Amex Gold card"].exists || app.navigationBars["Amex Gold card"].exists, "the nickname stays")
    }

    /// PRD 12: a test catalog with a newer revision shows the Update badge and
    /// the change; Update card applies it.
    @MainActor
    func testUpdateAvailableThenUpdate() {
        let app = launch(["-catalogBump", "amex-gold"])
        app.tabBars.buttons["Cards"].tap()
        let header = app.staticTexts["1 card has new rules"]
        XCTAssertTrue(header.waitForExistence(timeout: 2))
        app.buttons["card-amex-gold"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Restaurants and food delivery: 4x'")).firstMatch.waitForExistence(timeout: 2))
        app.buttons["updateCard"].tap()
        XCTAssertFalse(app.buttons["updateCard"].waitForExistence(timeout: 1))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertFalse(header.waitForExistence(timeout: 1))
    }

    @MainActor
    func testUpdateAvailableThenKeepMine() {
        let app = launch(["-catalogBump", "amex-gold"])
        app.tabBars.buttons["Cards"].tap()
        app.buttons["card-amex-gold"].tap()
        let keep = app.buttons["keepMine"]
        XCTAssertTrue(keep.waitForExistence(timeout: 2))
        keep.tap()
        XCTAssertFalse(keep.waitForExistence(timeout: 1))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertFalse(app.staticTexts["1 card has new rules"].waitForExistence(timeout: 1))
    }

    /// PRD 7.6: a stored card whose rules differ from the catalog (David's Blue
    /// Cash Everyday on gas_ev) asks for Review; using the catalog's rules clears it.
    @MainActor
    func testReviewAfterLinking() {
        let app = launch(["-olderRules"])
        app.tabBars.buttons["Cards"].tap()
        let review = app.buttons["review-amex-blue-cash-everyday"]
        XCTAssertTrue(review.waitForExistence(timeout: 2))
        review.tap()
        XCTAssertTrue(app.staticTexts["Your rules differ from the catalog"].waitForExistence(timeout: 2)
                      || app.staticTexts["YOUR RULES DIFFER FROM THE CATALOG"].exists)
        app.buttons["updateCard"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertFalse(review.waitForExistence(timeout: 1))
    }

    /// PRD 6.2 and 12: aliases, issuer nicknames and word prefixes.
    @MainActor
    func testCatalogSearch() {
        let app = launchFresh()
        let search = catalogSearch(app)
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        // The catalog date and "terms change" note shows before any scrolling.
        let note = app.staticTexts["catalogNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 2))
        XCTAssertTrue(note.isHittable)
        XCTAssertTrue(note.label.hasSuffix("Card terms change; your card agreement wins."), note.label)
        search.tap()
        for (query, id) in [("CSP", "chase-sapphire-preferred"), ("amex plat", "amex-platinum"), ("res", "chase-sapphire-reserve"),
                            ("aviator", "citi-aa-platinum")] {
            search.typeText(query)
            XCTAssertTrue(app.buttons["catalog-\(id)"].waitForExistence(timeout: 2), query)
            if query == "aviator" {
                XCTAssertTrue(app.buttons["catalog-\(id)"].label.contains("Matches “Aviator Red”"))
            }
            search.buttons["Clear text"].tap()
        }
        search.typeText("qzxv")
        XCTAssertTrue(app.staticTexts["catalogNoMatch"].waitForExistence(timeout: 2))
        XCTAssertTrue(note.isHittable, "while searching, the note follows the results")
    }

    /// PRD 12: VoiceOver reads a card face as "<card name>, <network>".
    @MainActor
    func testCardFaceAccessibility() {
        let app = launch()
        app.tabBars.buttons["Cards"].tap()
        app.buttons["card-amex-gold"].tap()
        let face = app.images["cardFace"]
        XCTAssertTrue(face.waitForExistence(timeout: 2))
        XCTAssertEqual(face.label, "Amex Gold, American Express")
    }

    /// A row in My cards or the catalog reads the card's name once: the
    /// thumbnail face is hidden from VoiceOver there.
    @MainActor
    func testRowsReadTheCardNameOnce() {
        let app = launch()
        app.tabBars.buttons["Cards"].tap()
        let row = app.buttons["card-amex-gold"]
        XCTAssertTrue(row.waitForExistence(timeout: 2))
        XCTAssertEqual(row.label.components(separatedBy: "Amex Gold").count - 1, 1, row.label)
        XCTAssertFalse(row.label.contains("American Express"), row.label)
        app.buttons["addCard"].tap()
        let search = catalogSearch(app)
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("double cash")
        let entry = app.buttons["catalog-citi-double-cash"]
        XCTAssertTrue(entry.waitForExistence(timeout: 2))
        XCTAssertEqual(entry.label.components(separatedBy: "Double Cash").count - 1, 1, entry.label)
    }

    /// "Just got this card?" refuses a pasted card number and keeps the sheet open.
    @MainActor
    func testJustGotItRefusesACardNumber() {
        let app = launchFresh()
        let search = catalogSearch(app)
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("double cash")
        app.buttons["catalog-citi-double-cash"].tap()
        app.buttons["addToMyCards"].tap()
        let testNumber = "4" + String(repeating: "1", count: 15)   // a well-known test number, built at runtime
        let nickname = app.textFields["justGotNickname"]
        XCTAssertTrue(nickname.waitForExistence(timeout: 3))
        nickname.tap()
        nickname.typeText(" \(testNumber)")
        let digits = app.textFields["justGotDigits"]
        digits.tap()
        digits.typeText(testNumber)
        app.buttons["justGotDone"].tap()   // with the number pad still up (testKeyboardDoneBar covers Done)
        let alert = app.alerts["Can't save the nickname or the last digits"]
        XCTAssertTrue(alert.waitForExistence(timeout: 2))
        alert.buttons["OK"].tap()
        // One Done clears the number from both fields.
        XCTAssertFalse((nickname.value as? String ?? "").contains("1111"), "the number left the nickname")
        XCTAssertEqual(digits.value as? String, "Last 4 or 5 digits (optional)", "the number left the digits")
        digits.tap()
        digits.typeText("1234")
        app.buttons["justGotDone"].tap()
        let card = app.buttons["card-citi-double-cash"]
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.tap()
        let ending = element("cardEnding", in: app)
        XCTAssertTrue(scrollTo(ending, in: app))
        XCTAssertTrue("\(ending.label) \(ending.value ?? "")".contains("••1234"), ending.debugDescription)
    }

    /// The number pad has no return key, and iOS 27 shows nothing for SwiftUI's
    /// keyboard toolbar, so the app draws its own Done bar. It must put the
    /// keyboard away in "Just got this card?" and in the card editor.
    @MainActor
    func testKeyboardDoneBar() {
        let app = launchFresh()
        let search = catalogSearch(app)
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("double cash")
        app.buttons["catalog-citi-double-cash"].tap()
        app.buttons["addToMyCards"].tap()
        let digits = app.textFields["justGotDigits"]
        XCTAssertTrue(digits.waitForExistence(timeout: 3))
        digits.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2))
        app.buttons["keyboardDone"].tap()
        XCTAssertTrue(waitUntilGone(app.keyboards.firstMatch), "Done puts the number pad away in Just got")
        app.buttons["justGotDone"].tap()

        let card = app.buttons["card-citi-double-cash"]
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.tap()
        let edit = app.buttons["editRules"]
        XCTAssertTrue(scrollTo(edit, in: app))
        edit.tap()
        let field = app.textFields["Last 4 or 5 digits (optional)"]
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 2))
        app.buttons["keyboardDone"].tap()
        XCTAssertTrue(waitUntilGone(app.keyboards.firstMatch), "Done puts the number pad away in the card editor")
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 3) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    /// PRD 12: the catalog works at the largest accessibility text size.
    @MainActor
    func testCatalogAtLargestText() {
        let app = launchFresh(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let search = catalogSearch(app)
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("gold")
        let row = app.buttons["catalog-amex-gold"]
        XCTAssertTrue(row.waitForExistence(timeout: 2))
        XCTAssertTrue(row.isHittable)
        row.tap()
        let add = app.buttons["addToMyCards"]
        XCTAssertTrue(add.waitForExistence(timeout: 2))
        XCTAssertTrue(add.isHittable)
        let facts = app.staticTexts["cardFacts"]
        XCTAssertTrue(facts.waitForExistence(timeout: 2))
        assertShowsWholeText(facts, style: .subheadline, size: .accessibilityExtraExtraExtraLarge)
    }

    /// At the largest text sizes a My cards row puts the face above the text, so names
    /// don't break mid-word beside it, and shows the whole earn summary.
    @MainActor
    func testMyCardsAtLargestText() {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.tabBars.buttons["Cards"].tap()
        let row = app.buttons["card-amex-gold"]
        XCTAssertTrue(row.waitForExistence(timeout: 2))
        let earns = row.staticTexts["cardEarns"]
        XCTAssertTrue(earns.exists, "the row shows its earn summary")
        XCTAssertLessThan(earns.frame.minX - row.frame.minX, 40, "the text starts at the row's edge, not beside the face")
        assertShowsWholeText(earns, style: .caption1, size: .accessibilityExtraExtraExtraLarge)
    }

    /// Fails when a text ends in "…". XCUITest reports the whole label even when the screen
    /// cuts it short, so the only sign is a frame too short for the label in its font.
    private func assertShowsWholeText(_ element: XCUIElement, style: UIFont.TextStyle, size: UIContentSizeCategory,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
        let needed = (element.label as NSString).boundingRect(
            with: CGSize(width: element.frame.width + 1, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil).height
        XCTAssertGreaterThanOrEqual(element.frame.height, needed - font.lineHeight / 2,
                                    "\"\(element.label)\" is cut short", file: file, line: line)
    }
}
