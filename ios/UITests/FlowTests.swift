import XCTest

/// The main flows, for ios/scripts/profile.sh: it records them with Time
/// Profiler (with Hangs), or checks the app for leaks before and after them.
/// Every flow runs twice, so memory a closed screen keeps shows as a leak.
/// Skipped unless PROFILE_FLOWS is set (to the seconds to wait for Instruments).
@MainActor
final class FlowTests: XCTestCase {
    func testMainFlows() throws {
        let wait = ProcessInfo.processInfo.environment["PROFILE_FLOWS"].flatMap { UInt32($0) }
        try XCTSkipIf(wait == nil, "Only for Instruments: run ios/scripts/profile.sh.")
        let app = XCUIApplication.cardPicker(["-uiTesting", "-fixtureCards", "-manyCards", "-savedPlaces"])
        if ProcessInfo.processInfo.environment["PROFILE_LEAKS"] == "1" {
            app.launchEnvironment["MallocStackLogging"] = "lite"   // where each leaked object was made
        }
        app.launch()
        // The first keyboard in a process loads iOS's keyboard: close to a
        // second on the simulator, none of it the app's code. It opens once
        // before the recording, so the recording measures the app.
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 5) {
            search.tap()
            endSearch(app)
        }
        // profile.sh attaches Instruments, or checks for leaks, at this line.
        XCTContext.runActivity(named: "Ready") { _ in }
        sleep(wait ?? 0)
        for _ in 0..<2 {
            pick(app)
            map(app)
            cards(app)
            settings(app)
        }
        app.tabBars.buttons["Pick"].tap()
        sleep(3)   // the last work settles into the trace
        // profile.sh stops the recording, or checks for leaks, at this line,
        // with the app still open.
        XCTContext.runActivity(named: "Flows done") { _ in }
        sleep(120)
    }

    /// Every tile, the abroad switch, then a store search.
    private func pick(_ app: XCUIApplication) {
        app.tabBars.buttons["Pick"].tap()
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tile-'"))
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 3))
        for round in 0..<2 {
            for i in 0..<tiles.count {
                let tile = tiles.element(boundBy: i)
                if tile.isHittable { tile.tap() }
            }
            if round == 0 { app.swipeUp() }
        }
        let foreign = app.switches["foreignToggle"]
        if foreign.isHittable { flip(foreign); flip(foreign) }
        app.swipeDown()
        app.swipeDown()
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Wal")
        let store = app.buttons["store-Walgreens"]
        if store.waitForExistence(timeout: 2) { store.tap() }
        search.tap()
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "Target")
        endSearch(app)
    }

    /// The map and its card (stores need the network): a place, the list,
    /// the card dragged to each position, and a search.
    private func map(_ app: XCUIApplication) {
        app.tabBars.buttons["Map"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let place = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'nearby-'")).firstMatch
        if place.waitForExistence(timeout: 15) {
            place.tap()
            let done = app.buttons["Done"].firstMatch
            if done.waitForExistence(timeout: 2) { done.tap() }
        }
        let list = app.collectionViews.firstMatch
        for _ in 0..<3 { list.swipeUp() }
        for _ in 0..<3 { list.swipeDown() }
        // Collapsed, full screen, then back to half screen, where Refresh shows.
        app.dragMapCard(to: 0.97, restingAt: "Collapsed")
        app.dragMapCard(to: 0.02, restingAt: "Full screen")
        app.dragMapCard(to: 0.5, restingAt: "Half screen")
        app.buttons["refreshNearby"].tap()
        sleep(2)
        app.textFields["mapSearchField"].tap()
        app.typeText("Coffee")
        sleep(2)
        app.buttons["cancelSearch"].tap()
    }

    /// A long My cards list, a card, the catalog and its search.
    private func cards(_ app: XCUIApplication) {
        app.tabBars.buttons["Cards"].tap()
        for _ in 0..<4 { app.swipeUp() }
        for _ in 0..<4 { app.swipeDown() }
        let gold = app.buttons["card-amex-gold"]
        if gold.waitForExistence(timeout: 2) {
            gold.tap()
            app.swipeUp()
            app.swipeDown()
            app.navigationBars.buttons.firstMatch.tap()   // back
        }
        app.buttons["addCard"].tap()
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 3) {
            for _ in 0..<3 { app.swipeUp() }
            search.tap()
            search.typeText("chase")
            sleep(1)
            endSearch(app)
        }
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Done', 'Cancel'}")).firstMatch
        if close.exists { close.tap() }
    }

    private func settings(_ app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        for _ in 0..<2 { app.swipeUp() }
        for _ in 0..<2 { app.swipeDown() }
    }

    private func endSearch(_ app: XCUIApplication) {
        let button = app.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close'} OR identifier IN {'Cancel', 'Close'}")).firstMatch
        if button.waitForExistence(timeout: 2) { button.tap() }
    }

    private func flip(_ toggle: XCUIElement) {
        let knob = toggle.switches.firstMatch
        (knob.exists ? knob : toggle).tap()
    }
}
