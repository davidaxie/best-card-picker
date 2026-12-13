import XCTest

/// A walk through every screen and state, for UI checks before a release.
/// ios/scripts/audit.sh runs it in light, dark and the largest accessibility
/// text size while it records the simulator. Each step saves a screenshot,
/// each transition writes its start time to marks.txt (so the script can cut
/// the video there), and each screen gets Apple's accessibility audit, whose
/// issues go to accessibility.txt instead of failing the run.
/// Skipped unless AUDIT_DIR is set.
@MainActor
final class AuditTests: XCTestCase {
    private static let directory = ProcessInfo.processInfo.environment["AUDIT_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
    private static let cards = ["-fixtureCards", "-catalogPointValues"]

    // MARK: Flows (alphabetical order is run order; location is denied last)

    func test01FirstRun() throws {
        let app = try launch([])
        settle()
        shot("01-first-run")
        audit("first-run catalog", app)
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("sapphire")
        settle()
        shot("01-catalog-search")
        mark("open preview")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'catalog-'")).firstMatch.tap()
        settle()
        shot("01-card-preview")
        audit("card preview", app)
        app.swipeUp()
        settle()
        shot("01-card-preview-scrolled")
        mark("add card")
        app.buttons["addToMyCards"].tap()
        settle()
        shot("01-just-got-it")
        audit("just got it", app)
        mark("keyboard up")
        let digits = app.textFields["justGotDigits"]
        app.scroll(to: digits)   // below the fold on the smallest iPhone
        digits.tap()
        settle()
        shot("01-just-got-it-keyboard")
        mark("keyboard done")
        app.buttons["keyboardDone"].tap()
        settle()
        mark("just got it done")
        app.buttons["justGotDone"].tap()
        settle()
        shot("01-my-cards-one")
        mark("tab pick")
        app.tabBars.buttons["Pick"].tap()
        settle()
        shot("01-pick-one-card")
    }

    func test02Pick() throws {
        let app = try launch(Self.cards)
        settle()
        shot("02-pick")
        audit("pick grid", app)
        mark("tap grocery")
        app.buttons["tile-us_supermarket"].tap()
        settle()
        shot("02-pick-grocery")
        audit("pick answer", app)
        mark("tap gas")
        let gas = app.buttons["tile-gas"]
        app.scroll(to: gas)   // below the fold at the largest text size
        gas.tap()
        settle()
        shot("02-pick-gas")
        let foreign = app.switches["foreignToggle"]
        app.scroll(to: foreign)
        mark("abroad on")
        flip(foreign)
        settle()
        shot("02-pick-abroad")
        flip(foreign)
        app.swipeDown()
        app.swipeDown()
        let search = app.searchFields.firstMatch
        search.tap()
        mark("search typing")
        search.typeText("Wal")
        settle()
        shot("02-search-typing")
        search.typeText("\n")
        settle()
        shot("02-search-results")
        audit("store search", app)
        mark("tap store")
        app.buttons["store-Walgreens"].tap()
        settle()
        shot("02-search-store")
        search.tap()
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "Zzyzx Market")
        settle()
        shot("02-search-no-match")
        endSearch(app)
        settle()
        mark("here sheet")
        app.buttons["Which card here?"].firstMatch.tap()
        sleep(4)
        shot("02-here-sheet")
        audit("here sheet", app)
    }

    func test03Map() throws {
        let app = try launch(Self.cards + ["-savedPlaces"])
        mark("tab map")
        app.tabBars.buttons["Map"].tap()
        let place = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'nearby-'")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 30), "no nearby places")
        sleep(3)
        shot("03-map")
        audit("map", app)
        mark("nearby detail")
        place.tap()
        settle()
        shot("03-nearby-detail")
        audit("nearby detail", app)
        app.buttons["Done"].firstMatch.tap()
        settle()
        let alerts = app.switches["alertsToggle"]
        app.scroll(to: alerts)
        app.swipeUp()
        settle()
        shot("03-saved-places")
        // Refreshing while scrolled down: the list once went blank here.
        // Refresh shows above the card up to half screen.
        mark("refresh scrolled")
        XCTAssertTrue(app.dragMapCard(to: 0.5, restingAt: "Half screen"))
        app.buttons["refreshNearby"].tap()
        sleep(3)
        shot("03-refresh-scrolled")
        app.scroll(to: alerts)
        app.swipeUp()
        settle()
        audit("saved places", app)
        // The audit's text size changes give a fresh list, back at the top.
        app.scroll(to: alerts)
        app.swipeUp()
        settle()
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'saved-'")).firstMatch
        app.scroll(to: saved)
        mark("saved swipe")
        saved.swipeLeft()
        settle()
        shot("03-saved-swipe")
        saved.swipeRight()
        settle()
        mark("add spot")
        app.buttons["addPlaceHere"].tap()
        sleep(2)
        shot("03-add-spot")
        audit("save this spot", app)
        app.buttons["Cancel"].firstMatch.tap()
        settle()
        // Low on the left of the map above the half-screen card: at the largest
        // text size "Search this area" covers the top of the map, and a drag
        // that starts on it taps it; Refresh and Show my location are on the right.
        XCTAssertTrue(app.dragMapCard(to: 0.5, restingAt: "Half screen"))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.4))
        mark("drag map")
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 250, dy: 0)),
                    withVelocity: .fast, thenHoldForDuration: 0.3)
        settle()
        shot("03-search-this-area")
        mark("search this area")
        app.buttons["searchThisArea"].tap()
        sleep(4)
        shot("03-searched-area")
    }

    func test04Offline() throws {
        let app = try launch(Self.cards + ["-savedPlaces", "-offline"])
        settle()
        shot("04-pick-offline")
        app.tabBars.buttons["Map"].tap()
        settle()
        shot("04-map-offline")
        audit("map offline", app)
    }

    func test05Cards() throws {
        let app = try launch(Self.cards)
        mark("tab cards")
        app.tabBars.buttons["Cards"].tap()
        settle()
        shot("05-my-cards")
        audit("my cards", app)
        mark("open card")
        app.buttons["card-amex-gold"].tap()
        settle()
        shot("05-card-detail")
        audit("card detail", app)
        app.swipeUp()
        settle()
        shot("05-card-detail-2")
        let edit = app.buttons["editRules"]
        app.scroll(to: edit)
        shot("05-card-detail-3")
        mark("edit rules")
        edit.tap()
        settle()
        shot("05-card-editor")
        audit("card editor", app)
        app.buttons["Cancel"].firstMatch.tap()
        settle()
        mark("back to my cards")
        app.navigationBars.buttons.firstMatch.tap()
        settle()
        mark("row swipe")
        app.buttons["card-amex-gold"].swipeLeft()
        settle()
        shot("05-row-swipe")
        mark("remove card")
        app.buttons["remove-amex-gold"].tap()
        settle()
        shot("05-undo-banner")
        mark("undo")
        app.buttons["undoButton"].tap()
        settle()
        shot("05-after-undo")
        // After the undo: the banner lasts about 8 seconds, less than the audit takes.
        audit("my cards after undo", app)
        mark("edit mode")
        app.buttons["Edit"].firstMatch.tap()
        settle()
        shot("05-edit-mode")
        app.buttons["Done"].firstMatch.tap()
    }

    func test06Catalog() throws {
        let app = try launch(Self.cards)
        app.tabBars.buttons["Cards"].tap()
        mark("open catalog")
        app.buttons["addCard"].tap()
        settle()
        shot("06-catalog")
        audit("catalog", app)
        let chip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'filter-'")).firstMatch
        mark("filter on")
        chip.tap()
        settle()
        shot("06-catalog-filter")
        chip.tap()
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("plat")
        settle()
        shot("06-catalog-search")
        mark("open preview")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'catalog-'")).firstMatch.tap()
        settle()
        shot("06-catalog-preview")
        mark("add card")
        app.buttons["addToMyCards"].tap()
        settle()
        shot("06-just-got-it-with-cards")
        audit("just got it with cards", app)
        app.buttons["justGotDone"].tap()
    }

    func test07Settings() throws {
        let app = try launch(Self.cards)
        mark("tab settings")
        app.tabBars.buttons["Settings"].tap()
        settle()
        shot("07-settings")
        audit("settings", app)
        app.swipeUp()
        settle()
        shot("07-settings-2")
        let about = app.buttons["aboutLink"]
        app.scroll(to: about)
        shot("07-settings-3")
        mark("open about")
        about.tap()
        settle()
        shot("07-about")
        audit("about", app)
        app.swipeUp()
        settle()
        shot("07-about-2")
        app.navigationBars.buttons.firstMatch.tap()
        settle()
        let removeAll = app.buttons["removeAllCards"]
        app.scroll(to: removeAll)
        mark("remove all dialog")
        removeAll.tap()
        settle()
        shot("07-remove-all-dialog")
    }

    func test08LongNames() throws {
        let app = try launch(Self.cards + ["-savedPlaces", "-longNames"])
        app.buttons["tile-gas"].tap()
        settle()
        shot("08-long-pick")
        app.tabBars.buttons["Cards"].tap()
        settle()
        shot("08-long-my-cards")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'card-'")).firstMatch.tap()
        settle()
        shot("08-long-card-detail")
        app.tabBars.buttons["Map"].tap()
        let alerts = app.switches["alertsToggle"]
        app.scroll(to: alerts)
        app.swipeUp()
        settle()
        shot("08-long-saved-places")
    }

    func test09ManyCards() throws {
        let app = try launch(Self.cards + ["-manyCards"])
        app.buttons["tile-restaurant"].tap()
        settle()
        shot("09-many-pick")
        app.tabBars.buttons["Cards"].tap()
        settle()
        shot("09-many-my-cards")
        app.swipeUp()
        app.swipeUp()
        settle()
        shot("09-many-my-cards-2")
    }

    func test10NoCards() throws {
        let app = try launch([])
        settle()
        app.buttons["Cancel"].firstMatch.tap()
        settle()
        shot("10-cards-empty")
        audit("cards empty", app)
        mark("tab pick empty")
        app.tabBars.buttons["Pick"].tap()
        settle()
        shot("10-pick-empty")
        app.tabBars.buttons["Map"].tap()
        sleep(3)
        shot("10-map-no-cards")
    }

    func test11LocationDenied() throws {
        try XCTSkipIf(Self.directory == nil, "Only for the UI audit: run ios/scripts/audit.sh.")
        let app = XCUIApplication.cardPicker(["-uiTesting"] + Self.cards)
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        app.tabBars.buttons["Map"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deny = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        if deny.waitForExistence(timeout: 5) {
            shot("11-location-prompt")
            // At the largest text size iOS's alert scrolls, this button below the fold.
            for _ in 0..<3 where !deny.isHittable { springboard.alerts.firstMatch.swipeUp() }
            deny.tap()
        }
        settle()
        shot("11-map-denied")
        audit("map denied", app)
        app.tabBars.buttons["Pick"].tap()
        app.buttons["Which card here?"].firstMatch.tap()
        sleep(2)
        shot("11-here-denied")
    }

    // MARK: Helpers

    private func launch(_ arguments: [String]) throws -> XCUIApplication {
        try XCTSkipIf(Self.directory == nil, "Only for the UI audit: run ios/scripts/audit.sh.")
        let app = XCUIApplication.cardPicker(["-uiTesting"] + arguments)
        app.launch()
        return app
    }

    /// Leaves search: iOS 27 shows a close (X) button where iOS 17 and 18 say Cancel.
    private func endSearch(_ app: XCUIApplication) {
        let button = app.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close'} OR identifier IN {'Cancel', 'Close'}")).firstMatch
        if button.waitForExistence(timeout: 2) { button.tap() }
    }

    /// Lets the last animation finish before a screenshot.
    private func settle() {
        Thread.sleep(forTimeInterval: 1)
    }

    private func shot(_ name: String) {
        guard let url = Self.directory?.appendingPathComponent("\(name).png") else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
    }

    /// Writes when a transition starts, so audit.sh can cut the video there.
    private func mark(_ name: String) {
        append("marks.txt", "\(Date().timeIntervalSince1970)\t\(name)\n")
    }

    /// Apple's accessibility audit for what is on screen; every issue is listed.
    private func audit(_ screen: String, _ app: XCUIApplication) {
        do {
            try app.performAccessibilityAudit(for: .all) { issue in
                let element = issue.element.map { "\($0.elementType.rawValue) '\($0.label)' \($0.identifier)" } ?? "-"
                self.append("accessibility.txt", "\(screen)\t\(Self.name(issue.auditType))\t\(issue.compactDescription)\t\(element)\n")
                return true
            }
        } catch {
            append("accessibility.txt", "\(screen)\taudit failed\t\(error.localizedDescription)\t-\n")
        }
    }

    private static func name(_ type: XCUIAccessibilityAuditType) -> String {
        let names: [(XCUIAccessibilityAuditType, String)] = [
            (.contrast, "contrast"), (.elementDetection, "elementDetection"), (.hitRegion, "hitRegion"),
            (.sufficientElementDescription, "description"), (.dynamicType, "dynamicType"),
            (.textClipped, "textClipped"), (.trait, "trait"),
        ]
        return names.filter { type.contains($0.0) }.map(\.1).joined(separator: ",")
    }

    private func append(_ file: String, _ text: String) {
        guard let url = Self.directory?.appendingPathComponent(file) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: url)
        }
    }

    /// Taps a switch's knob: tapping a Toggle's label doesn't flip it in a List.
    private func flip(_ toggle: XCUIElement) {
        let knob = toggle.switches.firstMatch
        (knob.exists ? knob : toggle).tap()
    }
}
