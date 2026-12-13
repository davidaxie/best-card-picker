import CoreLocation
import XCTest

/// The Map tab: the first tab, a full-screen map under a card that rests
/// collapsed, at half screen or at full screen, with a search field on top.
@MainActor
final class MapCardUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// Before each launch: the simulated location, and the location alert
    /// (iOS asks only the first time, and may ask late).
    private func prepare() {
        continueAfterFailure = false
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 45.53437, longitude: -122.62074))
        addUIInterruptionMonitor(withDescription: "Location") { alert in
            let allow = alert.buttons["Allow While Using App"]
            guard allow.exists else { return false }
            allow.tap()
            return true
        }
    }

    /// On the Map tab, with location allowed (iOS asks only the first time).
    private func openMap(_ extra: [String] = []) -> XCUIApplication {
        prepare()
        let app = XCUIApplication.cardPicker(["-uiTesting", "-fixtureCards", "-startTab", "map"] + extra)
        app.launch()
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(grabber(app).waitForExistence(timeout: 5))
        return app
    }

    private func grabber(_ app: XCUIApplication) -> XCUIElement {
        app.mapCardGrabber
    }

    private func waitForCard(_ app: XCUIApplication, at position: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.waitForMapCard(at: position), "the card isn't at \(position)", file: file, line: line)
    }

    private func dragGrabber(_ app: XCUIApplication, to y: CGFloat, restingAt position: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.dragMapCard(to: y, restingAt: position), "the card isn't at \(position)", file: file, line: line)
    }

    /// The tab bar floats over the card, reachable at every position.
    private func assertTabBarReachable(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for tab in ["Map", "Pick", "Cards", "Settings"] {
            XCTAssertTrue(app.tabBars.buttons[tab].isHittable, "\(tab) under the card", file: file, line: line)
        }
    }

    /// Map is the first tab, and the app opens on it.
    func testAppOpensOnTheMap() {
        prepare()
        let app = XCUIApplication.cardPicker(["-uiTesting", "-fixtureCards"])
        app.launchArguments.removeAll { $0 == "-startTab" || $0 == "pick" }   // the app's own choice
        app.launch()
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCTAssertTrue(app.tabBars.buttons["Map"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.tabBars.buttons.element(boundBy: 0).label, "Map")
        XCTAssertTrue(app.tabBars.buttons["Map"].isSelected)
        XCTAssertTrue(grabber(app).waitForExistence(timeout: 5))
        XCTAssertEqual(grabber(app).value as? String, "Half screen", "the card starts at half screen")
    }

    /// The card moves through all three positions by its grabber, by a tap and
    /// from the list, keeps the tab bar reachable, and keeps its place when
    /// you come back to the tab.
    func testCardMovesBetweenAllThreePositions() {
        let app = openMap()
        let screen = app.windows.firstMatch.frame
        XCTAssertEqual(grabber(app).value as? String, "Half screen")
        assertTabBarReachable(app)

        dragGrabber(app, to: 0.97, restingAt: "Collapsed")
        XCTAssertGreaterThan(grabber(app).frame.minY, screen.height * 0.7)
        XCTAssertTrue(app.textFields["mapSearchField"].isHittable, "the search field shows collapsed")
        assertTabBarReachable(app)

        dragGrabber(app, to: 0.02, restingAt: "Full screen")
        XCTAssertLessThan(grabber(app).frame.minY, screen.height * 0.15)
        assertTabBarReachable(app)

        // With the list at its top, dragging it down moves the card.
        let list = app.collectionViews.firstMatch
        let top = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        top.press(forDuration: 0.1, thenDragTo: top.withOffset(CGVector(dx: 0, dy: screen.height * 0.4)),
                  withVelocity: .slow, thenHoldForDuration: 0.3)
        waitForCard(app, at: "Half screen")
        XCTAssertEqual(grabber(app).frame.midY / screen.height, 0.5, accuracy: 0.08)

        grabber(app).tap()
        waitForCard(app, at: "Full screen")
        grabber(app).tap()
        waitForCard(app, at: "Half screen")

        dragGrabber(app, to: 0.97, restingAt: "Collapsed")
        app.tabBars.buttons["Pick"].tap()
        XCTAssertFalse(grabber(app).exists)
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(grabber(app).waitForExistence(timeout: 3))
        XCTAssertEqual(grabber(app).value as? String, "Collapsed", "the card keeps its place on the tab")
    }

    /// Searching from the collapsed card opens it to full screen with the
    /// keyboard, searches Apple Maps and the store list, raises the card again when
    /// the field is tapped with the card down, and Cancel puts it back.
    func testSearchFromTheCollapsedCard() {
        let app = openMap()
        dragGrabber(app, to: 0.97, restingAt: "Collapsed")

        let field = app.textFields["mapSearchField"]
        field.tap()
        waitForCard(app, at: "Full screen")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        field.typeText("Trader")
        // How many places Apple Maps finds varies, so only its section is checked;
        // the store list below it is checked with a name Apple Maps won't find.
        XCTAssertTrue(app.staticTexts["Places nearby"].waitForExistence(timeout: 3))

        // Return shows the results at half screen. Back in the field with the
        // card down, the card rises over the keyboard again.
        field.typeText("\n")
        waitForCard(app, at: "Half screen")
        dragGrabber(app, to: 0.97, restingAt: "Collapsed")
        field.tap()
        waitForCard(app, at: "Full screen")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(field.isHittable, "the field shows above the keyboard")

        app.buttons["clearSearch"].tap()
        XCTAssertEqual(field.value as? String, "Search stores and places", "cleared, the prompt shows")
        field.typeText("zzzq")
        // At the largest text size Apple Maps' answer ("no places") fills the
        // list above the keyboard and the store list is below it: drag the list
        // up from that answer (scrolling puts the keyboard away), then swipe it.
        let status = app.staticTexts["searchStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        let noMatch = app.descendants(matching: .any)["storeNoMatch"]
        if !noMatch.exists {
            let origin = app.coordinate(withNormalizedOffset: .zero)
            origin.withOffset(CGVector(dx: app.frame.midX, dy: status.frame.minY + 15))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: app.frame.midX, dy: field.frame.maxY + 5)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        for _ in 0..<6 where !noMatch.exists {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(noMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Store list"].exists)

        app.buttons["cancelSearch"].tap()
        waitForCard(app, at: "Collapsed")
        let keyboardGone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
        wait(for: [keyboardGone], timeout: 3)
        XCTAssertEqual(field.value as? String, "Search stores and places")
        assertTabBarReachable(app)
    }

    /// Offline, there's no map: the card fills the screen without a grabber,
    /// and the search field searches the store list.
    func testOfflineSearchesTheStoreList() {
        prepare()
        let app = XCUIApplication.cardPicker(["-uiTesting", "-fixtureCards", "-offline", "-startTab", "map"])
        app.launch()
        let field = app.textFields["mapSearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(grabber(app).exists)
        XCTAssertTrue(app.descendants(matching: .any)["offlineNotice"].exists)
        field.tap()
        field.typeText("Costco")
        XCTAssertTrue(app.descendants(matching: .any)["store-Costco"].waitForExistence(timeout: 3))
        app.buttons["cancelSearch"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["offlineNotice"].waitForExistence(timeout: 3))
    }
}
