import XCTest

/// The App Store screenshots (ios/APPSTORE.md section 3), one PNG per test.
/// Skipped unless SCREENSHOTS_DIR is set: run ios/scripts/screenshots.sh, which
/// passes it as TEST_RUNNER_SCREENSHOTS_DIR after setting up the simulator's
/// status bar, location and permissions.
@MainActor
final class ScreenshotTests: XCTestCase {
    private static let directory = ProcessInfo.processInfo.environment["SCREENSHOTS_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }

    /// Six sample cards (no last digits) with the catalog's point values, as
    /// a new user gets them, and three saved stores near the simulated location.
    private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        try XCTSkipIf(Self.directory == nil, "Only for App Store screenshots: run ios/scripts/screenshots.sh.")
        continueAfterFailure = false
        let app = XCUIApplication()
        // US units for the US store, whatever the simulator's region settings say.
        app.launchArguments = ["-uiTesting", "-fixtureCards", "-catalogPointValues", "-savedPlaces",
                               "-AppleMetricUnits", "NO", "-AppleMeasurementUnits", "Inches"] + extra
        app.launch()
        return app
    }

    private func save(_ name: String) throws {
        let url = try XCTUnwrap(Self.directory).appendingPathComponent("\(name).png")
        Thread.sleep(forTimeInterval: 1)   // let the answer's arrival animation finish
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    /// 1. Grocery tapped: the answer above the grid.
    func test01Pick() throws {
        let app = try launch()
        app.buttons["tile-us_supermarket"].tap()
        XCTAssertTrue(app.staticTexts["answerCardName"].waitForExistence(timeout: 3))
        try save("01-pick")
    }

    /// 2. A store name typed: one store's answer above the matching stores,
    /// each with its card and rate.
    func test02StoreSearch() throws {
        let app = try launch()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("Wal\n")   // Search puts the keyboard away and keeps the results
        let store = app.buttons["store-Walgreens"]
        XCTAssertTrue(store.waitForExistence(timeout: 3))
        store.tap()
        XCTAssertTrue(app.staticTexts["answerCardName"].waitForExistence(timeout: 3))
        try save("02-store-search")
    }

    /// 3. The Map tab: pins around the simulated location and the list under the map.
    func test03Map() throws {
        let app = try launch()
        openMap(app)
        try save("03-map")
    }

    /// 4. Saved places with the banner from Test alert.
    func test04ArrivalAlert() throws {
        let app = try launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        openMap(app)
        let alerts = app.switches["alertsToggle"]
        XCTAssertTrue(scrollTo(alerts, in: app))
        sleep(1)   // a tap while the list still scrolls only stops it
        let knob = alerts.switches.firstMatch   // tapping the row's label doesn't flip a List toggle
        (knob.exists ? knob : alerts).tap()
        let allow = springboard.alerts.buttons["Allow"]   // notifications; simctl can't grant them
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        // Saved places is the last section: scroll to the end, then put its header
        // just under the map, so the map's edge cuts neither it nor the text above.
        app.swipeUp()
        app.swipeUp()
        sleep(1)   // let the list stop scrolling
        let header = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved places'")).firstMatch
        let offset = app.maps.firstMatch.frame.maxY + 12 - header.frame.minY
        let list = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        list.press(forDuration: 0.1, thenDragTo: list.withOffset(CGVector(dx: 0, dy: offset)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertEqual(alerts.value as? String, "1", "Test alert does nothing while alerts are off")
        let place = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Trader Joe's: use")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 3))
        place.swipeLeft()
        app.buttons["Test alert"].tap()
        let banner = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Trader Joe's: use")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        sleep(1)   // let the banner finish sliding in
        try save("04-arrival-alert")
    }

    /// 5. My cards with their drawn card faces.
    func test05MyCards() throws {
        let app = try launch()
        app.tabBars.buttons["Cards"].tap()
        XCTAssertTrue(app.buttons["card-amex-gold"].waitForExistence(timeout: 3))
        try save("05-my-cards")
    }

    /// 6. Settings with Offline mode on, in place of the Lock Screen widget,
    /// which can't be placed reliably in the simulator.
    func test06Settings() throws {
        let app = try launch(["-offline"])
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["offlineToggle"].waitForExistence(timeout: 3))
        try save("06-settings")
    }

    /// Opens the Map tab, pans the map about 100 m west and waits for MapKit's
    /// places and map tiles. East of the simulated location Apple Maps labels a
    /// clinic with a doctor's name; west there are only stores and streets.
    private func openMap(_ app: XCUIApplication) {
        app.tabBars.buttons["Map"].tap()
        let place = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'nearby-'")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 30), "no nearby places: is the Mac online and the simulator's location set?")
        // 73 points is about 100 m on the 450 m map, short of the 120 m that offers "Search this area".
        let start = app.maps.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.8))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 73, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertFalse(app.buttons["searchThisArea"].waitForExistence(timeout: 1))
        sleep(3)   // nothing signals that the map tiles are drawn
    }

    /// Swipes up until the element is hittable (Lists load rows lazily).
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, swipes: Int = 8) -> Bool {
        for _ in 0..<swipes {
            if element.exists && element.isHittable { return true }
            app.swipeUp()
        }
        return element.exists && element.isHittable
    }
}
