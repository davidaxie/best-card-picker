import CoreLocation
import UserNotifications
import SwiftUI
import XCTest
import BestCardEngine
import CardPickerCore
@testable import BestCardPicker

@MainActor
final class AppTests: XCTestCase {
    /// A fresh install: no Documents file yet.
    private func tempModel(catalog: CatalogFile? = nil) -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return AppModel(store: DocumentStore(directory: dir), snapshots: SnapshotStore(directory: dir), catalog: catalog)
    }

    /// An existing install with David's six cards, saved before the catalog existed.
    private func fixtureModel(_ data: AppData = .fixture(), catalog: CatalogFile? = nil) -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? DocumentStore(directory: dir).save(data)
        return AppModel(store: DocumentStore(directory: dir), snapshots: SnapshotStore(directory: dir), catalog: catalog)
    }

    /// The Undo banner leaves after 8 seconds, but not while VoiceOver is on.
    func testUndoBannerWaitsForVoiceOver() async {
        XCTAssertEqual(UndoBanner.lifetime(voiceOver: false), .seconds(8))
        XCTAssertNil(UndoBanner.lifetime(voiceOver: true))
        // Turning VoiceOver on cancels the running timer: that must not dismiss the banner.
        let dismissed = Flag()
        let timer = Task { await UndoBanner.expire(after: .seconds(30)) { dismissed.on = true } }
        timer.cancel()
        await timer.value
        XCTAssertFalse(dismissed.on)
        await UndoBanner.expire(after: nil) { dismissed.on = true }
        XCTAssertFalse(dismissed.on)
        await UndoBanner.expire(after: .milliseconds(10)) { dismissed.on = true }
        XCTAssertTrue(dismissed.on)
    }

    private final class Flag { var on = false }

    /// PRD Q2: a fresh install starts empty with the catalog search open.
    func testFirstLaunchStartsEmptyWithTheCatalogOpen() {
        let m = tempModel()
        XCTAssertFalse(m.readOnly)
        XCTAssertEqual(m.store.load()?.cardsFile.cards.count, 0)
        XCTAssertNotNil(m.snapshots.load())
        XCTAssertEqual(m.selectedTab, .cards)
        XCTAssertTrue(m.showCatalog)
        XCTAssertNil(m.answer(for: GridTile.all[0].context(foreign: false)))
    }

    /// PRD 7.6: an existing install links its cards on the first launch with
    /// the catalog, saves the links, and keeps its own data.
    func testExistingInstallLinksSilentlyAndKeepsItsData() {
        var data = AppData.fixture()
        data.offlineMode = true
        data.placeCategories = ["shell|1.0|2.0": "gas_ev"]
        let m = fixtureModel(data)
        XCTAssertEqual(m.selectedTab, .pick)
        XCTAssertFalse(m.showCatalog)
        let saved = m.store.load()
        XCTAssertEqual(saved?.cardsFile.cards.map(\.catalogId), data.cardsFile.cards.map(\.id))
        XCTAssertNil(saved?.pendingReview)
        XCTAssertEqual(saved?.offlineMode, true)
        XCTAssertEqual(saved?.placeCategories, ["shell|1.0|2.0": "gas"])
        XCTAssertEqual(saved?.cardsFile.pointValuesCents, data.cardsFile.pointValuesCents)
    }

    func testUpdatePersistsToDocumentsAndSnapshot() {
        let m = fixtureModel()
        m.update { $0.offlineMode = true }
        XCTAssertEqual(m.store.load()?.offlineMode, true)
        XCTAssertEqual(m.snapshots.load()?.appData.offlineMode, true)
    }

    func testEveryGridTileAnswersUnder200ms() {
        let m = fixtureModel()
        for tile in GridTile.all {
            let start = ContinuousClock.now
            let answer = m.answer(for: tile.context(foreign: false))
            let elapsed = ContinuousClock.now - start
            XCTAssertNotNil(answer, tile.id)
            XCTAssertLessThan(elapsed, .milliseconds(200), tile.id)
        }
    }

    func testGridAnswersMatchPRD() {
        let m = fixtureModel()
        func pick(_ id: String) -> String? { m.answer(for: GridTile.all.first { $0.id == id }!.context(foreign: false))?.card.id }
        XCTAssertEqual(pick("gas"), "chase-sapphire-preferred")
        XCTAssertEqual(pick("ev_charging"), "chase-sapphire-preferred")
        XCTAssertEqual(pick("restaurant"), "amex-gold")
        XCTAssertEqual(pick("us_supermarket"), "amex-gold")
        XCTAssertEqual(pick("drugstore"), "chase-freedom-unlimited")
        XCTAssertEqual(pick("costco"), "chase-freedom-unlimited")
    }

    func testHereUsesSavedPlaceFirstAndRecordsForWidget() async {
        let m = fixtureModel()
        let tj = SavedPlace(name: "Trader Joe's", latitude: 37.3349, longitude: -122.0090, category: "us_supermarket")
        m.update { $0.savedPlaces = [tj]; $0.offlineMode = true }
        let r = await HereResolver.resolve(model: m, location: CLLocation(latitude: 37.33495, longitude: -122.00905))
        XCTAssertEqual(r.source, .savedPlace)
        XCTAssertEqual(r.answer?.card.id, "amex-gold")
        XCTAssertEqual(r.spoken, "Trader Joe's: use Amex Gold (4x). 8.0 cents per dollar.")
        XCTAssertEqual(m.snapshots.load()?.lastAnswer?.cardName, "Amex Gold")
    }

    func testOfflineModeNeverSearches() async {
        let m = fixtureModel()
        m.update { $0.offlineMode = true }
        let r = await HereResolver.resolve(model: m, location: CLLocation(latitude: 0, longitude: 0))
        XCTAssertEqual(r.source, .none)
        XCTAssertTrue(r.message.contains("Offline mode"))
        do {
            _ = try await NearbySearch.search(around: CLLocation(latitude: 0, longitude: 0), offline: true)
            XCTFail("search ran in offline mode")
        } catch {
            XCTAssertTrue(error is NearbySearch.SearchError)
        }
    }

    /// App Review 5.1.1 and 5.1.5: only saved place alerts need "Always". The
    /// Map tab sends you to Settings only when location is off; Saved places
    /// shows a note only while alerts are on without "Always".
    func testOnlySavedPlaceAlertsNeedAlways() {
        let all: [CLAuthorizationStatus] = [.notDetermined, .restricted, .denied, .authorizedWhenInUse, .authorizedAlways]
        XCTAssertEqual(all.filter(LocationAccess.mapNeedsSettings), [.restricted, .denied])
        for status in all {
            XCTAssertNil(LocationAccess.alertsFix(status, alertsOn: false), "status \(status.rawValue)")
        }
        XCTAssertEqual(LocationAccess.alertsFix(.notDetermined, alertsOn: true), .ask)
        XCTAssertEqual(LocationAccess.alertsFix(.restricted, alertsOn: true), .restricted)   // Settings can't change it
        XCTAssertEqual(LocationAccess.alertsFix(.denied, alertsOn: true), .openSettings)
        XCTAssertEqual(LocationAccess.alertsFix(.authorizedWhenInUse, alertsOn: true), .openSettings)
        XCTAssertNil(LocationAccess.alertsFix(.authorizedAlways, alertsOn: true))
    }

    /// With alerts on but notifications off, an arrival shows nothing, so
    /// Saved places says so. It is a note of its own, next to the "Always"
    /// note only when location needs fixing too.
    func testSavedPlaceAlertsNeedNotifications() {
        let all: [UNAuthorizationStatus] = [.notDetermined, .denied, .authorized, .provisional, .ephemeral]
        for status in all {
            XCTAssertNil(LocationAccess.notificationsFix(status, alertsOn: false), "status \(status.rawValue)")
        }
        XCTAssertEqual(LocationAccess.notificationsFix(.notDetermined, alertsOn: true), .ask)
        XCTAssertEqual(LocationAccess.notificationsFix(.denied, alertsOn: true), .openSettings)
        XCTAssertNil(LocationAccess.notificationsFix(.authorized, alertsOn: true))
        XCTAssertNil(LocationAccess.notificationsFix(.provisional, alertsOn: true))
        XCTAssertNil(LocationAccess.notificationsFix(.ephemeral, alertsOn: true))
    }

    /// CLMonitor relaunches the app for saved places only while alerts are on,
    /// so with alerts off a launch, a save or the Map tab makes no CLMonitor.
    /// (Turning alerts on arms it; the simulator can't check that in a test.)
    func testPlaceMonitorWaitsForAlerts() async {
        let monitor = PlaceMonitor(name: Self.testMonitorName(), defaultsSuite: "test-\(UUID().uuidString)")
        let place = SavedPlace(name: "Trader Joe's", latitude: 37.3349, longitude: -122.0090, category: "us_supermarket")
        await monitor.sync(places: [place], enabled: false)
        let identifiers = await monitor.monitoredIdentifiers()
        let made = await monitor.hasMonitor
        XCTAssertEqual(identifiers, [])
        XCTAssertFalse(made)
    }

    /// CLMonitor keeps conditions across launches. If a launch was killed
    /// while turning alerts off, the next launch, alerts off, still clears them.
    func testPlaceMonitorClearsPlacesAKilledLaunchLeftArmed() async throws {
        let suite = "test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: PlaceMonitor.mayBeArmedKey)
        let monitor = PlaceMonitor(name: Self.testMonitorName(), defaultsSuite: suite)
        await monitor.sync(places: [], enabled: false)
        let made = await monitor.hasMonitor
        let identifiers = await monitor.monitoredIdentifiers()
        XCTAssertTrue(made)
        XCTAssertEqual(identifiers, [])
        XCTAssertFalse(defaults.bool(forKey: PlaceMonitor.mayBeArmedKey))
        defaults.removePersistentDomain(forName: suite)
    }

    /// A background relaunch before the first unlock can't read the data, so
    /// it sees alerts as off. When the phone is unlocked and the data loads,
    /// the saved places are armed, even if no screen ever opens.
    func testUnlockArmsSavedPlaceAlerts() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = DocumentStore(directory: dir)
        try Data("unreadable".utf8).write(to: store.url)   // as while locked: there, but no data
        let m = AppModel(store: store, snapshots: SnapshotStore(directory: dir))
        XCTAssertTrue(m.readOnly)
        XCTAssertFalse(m.data.savedPlaceAlerts)

        let synced = expectation(description: "saved places synced")
        let calls = SyncCalls()
        m.syncPlaceMonitor = { places, enabled in
            calls.log.append("\(places.count) places, alerts \(enabled ? "on" : "off")")
            synced.fulfill()
        }
        var data = AppData.defaults()
        _ = data.migrate(catalog: m.catalog)   // nothing left for the reload to migrate, so it saves nothing
        data.savedPlaceAlerts = true
        data.savedPlaces = [SavedPlace(name: "Trader Joe's", latitude: 37.3349, longitude: -122.0090, category: "us_supermarket")]
        try store.save(data)
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        await fulfillment(of: [synced], timeout: 2)
        XCTAssertFalse(m.readOnly)
        XCTAssertEqual(calls.log, ["1 places, alerts on"])
    }

    @MainActor private final class SyncCalls { var log: [String] = [] }

    /// Apart from the app's monitor. CLMonitor refuses names with a hyphen.
    private static func testMonitorName() -> String {
        "BestCardPickerTest" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
    }

    /// Reading the armed places waits for syncs asked for before it, so the
    /// Saved places bells are right just after alerts are turned on.
    func testJobQueueReadWaitsForEarlierJobs() async {
        let queue = JobQueue()
        let log = Log()
        let sync = Task {
            await queue.run {
                await log.add("arming")
                try? await Task.sleep(for: .milliseconds(50))
                await log.add("armed")
            }
        }
        while await log.entries.isEmpty { await Task.yield() }
        let read = await queue.run { await log.entries }
        await sync.value
        XCTAssertEqual(read, ["arming", "armed"])
    }

    /// Saved place syncs suspend at every CLMonitor call. The queue still runs
    /// each one whole, in order, so turning alerts on and quickly off can't
    /// leave places armed.
    func testJobQueueRunsOneJobAtATime() async {
        let queue = JobQueue()
        let log = Log()
        let first = Task {
            await queue.run {
                await log.add("first starts")
                try? await Task.sleep(for: .milliseconds(50))
                await log.add("first ends")
            }
        }
        while await log.entries.isEmpty { await Task.yield() }
        let second = Task { await queue.run { await log.add("second") } }
        await first.value
        await second.value
        let entries = await log.entries
        XCTAssertEqual(entries, ["first starts", "first ends", "second"])
    }

    private actor Log {
        var entries: [String] = []
        func add(_ entry: String) { entries.append(entry) }
    }

    func testImportKeepsCapsForRemainingCards() throws {
        let m = fixtureModel()
        m.update { $0.setCap(cardId: "amex-gold", category: "restaurant", reached: true) }
        var file = m.data.cardsFile
        file.cards.removeAll { $0.id == "amex-blue-cash-everyday" }
        m.importCards(file)
        XCTAssertEqual(m.data.cardsFile.cards.count, 5)
        XCTAssertTrue(m.data.capReached(cardId: "amex-gold", category: "restaurant"))
    }

    /// Sharing cards.json from another app straight to Card Picker can hand
    /// over a temporary copy that iOS has already removed.
    func testImportOfAMissingFileSaysWhatToDo() {
        let importer = ImportController()
        importer.load(from: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/cards.json"))
        XCTAssertNil(importer.pending)
        XCTAssertEqual(importer.error, "That file is no longer available. Save it to Files first, then use Import cards.json in Settings.")
    }

    /// Arrival alerts (and "Test alert") must show while the app is open.
    func testNotificationDelegateIsSetAtLaunch() {
        XCTAssertTrue(UNUserNotificationCenter.current().delegate === NotificationPresenter.shared)
    }

    func testExportReimportIdentical() throws {
        let m = fixtureModel()
        let data = try m.exportCardsData()
        let back = try CardsValidator.decode(data)
        XCTAssertEqual(back, m.data.cardsFile)
    }

    func testClearAllData() {
        let m = fixtureModel()
        m.update { $0.savedPlaces = [SavedPlace(name: "X", latitude: 1, longitude: 1, category: "general")] }
        m.remove(m.data.cardsFile.cards[0])
        m.clearAllData()
        XCTAssertTrue(m.data.savedPlaces.isEmpty)
        XCTAssertEqual(m.data, AppData.defaults())
        XCTAssertNil(m.undoOffer, "nothing to undo after Clear all data")
    }

    /// Undo after an import would put a card from the replaced list into the
    /// imported one, so the import ends the offer.
    func testImportEndsAPendingUndo() {
        let m = fixtureModel()
        m.remove(m.data.cardsFile.cards[0])
        XCTAssertNotNil(m.undoOffer)
        var file = AppData.fixture().cardsFile
        file.cards = Array(file.cards.suffix(2))
        m.importCards(file)
        XCTAssertNil(m.undoOffer)
        m.undo()
        XCTAssertEqual(m.data.cardsFile.cards.map(\.id), file.cards.map(\.id))
    }

    // MARK: Cards tab

    /// PRD 6.10: with no card on, Siri and the Here sheet say "Add your cards"
    /// without looking up the location.
    func testNoCardsAnswerSurfaces() async {
        let m = tempModel()
        let r = await HereResolver.resolve(model: m)   // no location given: a lookup would fail in tests
        XCTAssertEqual(r.source, .none)
        XCTAssertEqual(r.message, "Add your cards to get answers. Open Card Picker and tap Cards.")
        XCTAssertEqual(r.spoken, r.message)
    }

    /// Shortcuts keep the raw value "gas_ev"; it now asks about gas stations.
    func testShortcutCategoriesAfterTheGasSplit() {
        XCTAssertEqual(PurchaseCategory.gas_ev.context.category, "gas")
        XCTAssertEqual(PurchaseCategory.ev_charging.context.category, "ev_charging")
        XCTAssertEqual(PurchaseCategory.costco.context.merchant, "Costco")
        XCTAssertNil(PurchaseCategory.costco.context.category)
        let m = fixtureModel()
        for c in PurchaseCategory.allCases {
            XCTAssertNotNil(m.answer(for: c.context), c.rawValue)
        }
    }

    /// Done in "Just got this card?" saves the details and turns off the card
    /// it replaces; after the add was undone it changes nothing.
    func testJustGotDone() throws {
        let m = fixtureModel()
        let entry = try XCTUnwrap(m.catalog.entry("chase-freedom-flex"))
        let added = m.addFromCatalog(entry, choices: nil)
        XCTAssertTrue(m.finishAdding(added.card.id, nickname: "Flex", lastDigits: "1234", pointValues: ["chase_ur": 1.6, "bad": .nan],
                                     replaces: "chase-freedom-unlimited", removeOld: false))
        XCTAssertEqual(m.data.card(added.card.id)?.name, "Flex")
        XCTAssertEqual(m.data.card(added.card.id)?.last4, "1234")
        XCTAssertEqual(m.data.cardsFile.pointValuesCents["chase_ur"], 1.6)
        XCTAssertNil(m.data.cardsFile.pointValuesCents["bad"])
        XCTAssertEqual(m.data.card("chase-freedom-unlimited")?.isEnabled, false)
        XCTAssertEqual(m.undoOffer?.message, "Turned off Chase Freedom Unlimited.")

        let again = fixtureModel()
        let second = again.addFromCatalog(entry, choices: nil)
        again.undo()   // the add is undone while the sheet is still open
        let before = again.data
        XCTAssertFalse(again.finishAdding(second.card.id, nickname: "Flex", lastDigits: nil, pointValues: ["chase_ur": 1.6],
                                          replaces: "chase-freedom-unlimited", removeOld: false))
        XCTAssertEqual(again.data, before, "the card it would have replaced stays on")
    }

    func testAddFromCatalogSavesAndOffersUndo() throws {
        let m = tempModel()
        let entry = try XCTUnwrap(m.catalog.entry("chase-sapphire-reserve"))
        let added = m.addFromCatalog(entry, choices: nil)
        XCTAssertEqual(m.store.load()?.cardsFile.cards.map(\.id), ["chase-sapphire-reserve"])
        XCTAssertEqual(m.undoOffer?.message, "Added Chase Sapphire Reserve.")
        XCTAssertEqual(m.answer(for: PurchaseContext(category: "airline_direct"))?.card.id, added.card.id)
        m.undo()
        XCTAssertNil(m.undoOffer)
        XCTAssertEqual(m.store.load()?.cardsFile.cards.count, 0)
        XCTAssertEqual(m.data.cardsFile.pointValuesCents, ["cash": 1])
    }

    func testRemoveTurnOffAndUndo() throws {
        let m = fixtureModel()
        m.update { $0.setCap(cardId: "amex-gold", category: "restaurant", reached: true) }
        let gold = try XCTUnwrap(m.data.card("amex-gold"))
        m.remove(gold)
        XCTAssertNil(m.data.card("amex-gold"))
        XCTAssertEqual(m.undoOffer?.message, "Removed Amex Gold.")
        let removeOffer = try XCTUnwrap(m.undoOffer?.id)
        let csp = try XCTUnwrap(m.data.card("chase-sapphire-preferred"))
        m.setEnabled(csp, false)
        XCTAssertEqual(m.undoOffer?.message, "Turned off Chase Sapphire Preferred.")
        m.dismissUndo(removeOffer)   // the first banner's timer ends
        XCTAssertNotNil(m.undoOffer, "an older offer's timer doesn't end a newer one")
        m.undo()
        XCTAssertEqual(m.data.card("chase-sapphire-preferred")?.isEnabled, true)
        XCTAssertNil(m.data.card("amex-gold"), "only the latest action is undone")

        let m2 = fixtureModel()
        m2.update { $0.setCap(cardId: "amex-gold", category: "restaurant", reached: true) }
        m2.remove(try XCTUnwrap(m2.data.card("amex-gold")))
        m2.undo()
        XCTAssertEqual(m2.data.cardsFile.cards.first?.id, "amex-gold")
        XCTAssertTrue(m2.data.capReached(cardId: "amex-gold", category: "restaurant"))
        XCTAssertEqual(m2.store.load()?.cardsFile.cards.first?.id, "amex-gold")
    }

    func testRemoveAllCardsThenUndo() {
        let m = fixtureModel()
        let ids = m.data.cardsFile.cards.map(\.id)
        m.removeAllCards()
        XCTAssertTrue(m.data.cardsFile.cards.isEmpty)
        XCTAssertEqual(m.undoOffer?.message, "Removed all cards.")
        XCTAssertNil(m.answer(for: PurchaseContext(category: "restaurant")))
        m.undo()
        XCTAssertEqual(m.data.cardsFile.cards.map(\.id), ids)
    }

    /// Imported files from before the catalog link like stored ones; Review
    /// flags only stay for cards that are still there.
    func testImportLinksTheCatalog() {
        let m = fixtureModel()
        m.update { $0.pendingReview = ["amex-gold", "gone"] }
        var file = DefaultData.cardsFile()
        file.cards = file.cards.map { var c = $0; c.catalogId = nil; c.catalogRevision = nil; return c }
        m.importCards(file)
        XCTAssertTrue(m.data.cardsFile.cards.allSatisfy { $0.catalogId == $0.id })
        XCTAssertEqual(m.data.pendingReview, ["amex-gold"])
    }

    func testUITestSwitches() throws {
        let bumped = try XCTUnwrap(UITestSetup.catalog(["-catalogBump", "amex-gold"]))
        XCTAssertEqual(bumped.entry("amex-gold")?.revision, 2)
        XCTAssertNil(UITestSetup.catalog(["-catalogBump"]))
        XCTAssertNil(UITestSetup.catalog(["-catalogBump", "no-such-card"]))
        var d = AppData.defaults()
        UITestSetup.apply(["-fixtureCards", "-olderRules", "-offline"], to: &d)
        XCTAssertEqual(d.pendingReview, ["amex-blue-cash-everyday"])
        XCTAssertTrue(d.cardsFile.cards.allSatisfy { $0.catalogRevision == 1 })
        XCTAssertTrue(d.offlineMode)
        // Linked under the shipped catalog, then a newer build's catalog arrives.
        var linked = AppData.defaults()
        UITestSetup.apply(["-fixtureCards"], to: &linked)
        let m = fixtureModel(linked, catalog: bumped)
        XCTAssertEqual(m.data.cardsWithUpdates(m.catalog).map(\.id), ["amex-gold"])
        // Linking straight to the newer catalog is up to date.
        XCTAssertTrue(fixtureModel(catalog: bumped).data.cardsWithUpdates(bumped).isEmpty)
    }

    /// Settings > About: the name, version and build from Info.plist.
    func testAboutVersion() {
        let info = AppInfo(["CFBundleDisplayName": "Card Picker", "CFBundleName": "BestCardPicker",
                            "CFBundleShortVersionString": "1.0", "CFBundleVersion": "2"])
        XCTAssertEqual(info.name, "Card Picker")
        XCTAssertEqual(info.version, "Version 1.0 (2)")
        XCTAssertEqual(AppInfo(["CFBundleName": "BestCardPicker"]).name, "BestCardPicker")
        // The app's own Info.plist has its build settings filled in (the tests run inside it).
        let app = AppInfo()
        XCTAssertEqual(app.name, "Card Picker")
        XCTAssertNotNil(app.version.range(of: #"^Version \d+(\.\d+)* \(\d+\)$"#, options: .regularExpression), app.version)
    }

    /// The About links, checked as strings only: the pages may not be live yet.
    func testAboutLinks() {
        XCTAssertEqual(AppLinks.privacyPolicy.absoluteString, "https://davidaxie.github.io/apps/best-card-picker/privacy/")
        XCTAssertEqual(AppLinks.support.absoluteString, "https://davidaxie.github.io/apps/best-card-picker/support/")
        XCTAssertEqual(AppLinks.supportMail.absoluteString, "mailto:daxxct@gmail.com")
    }

    /// Map distances follow the region: feet and miles in the US, not metres.
    func testNearbyDistanceUsesLocalUnits() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(NearbyView.distance(50, locale: us), "150 ft")
        XCTAssertTrue(NearbyView.distance(1_600, locale: us).hasSuffix(" mi"), NearbyView.distance(1_600, locale: us))
        XCTAssertEqual(NearbyView.distance(50, locale: Locale(identifier: "de_DE")), "50 m")
    }

    /// Badge letters stay readable on every card colour: white on dark, black
    /// on silver, gold, light orange and light blue, where white fell under 4.5:1.
    func testBadgeTextContrast() {
        for dark in ["#1A4C8B", "#000000", "#B0151E"] {
            XCTAssertEqual(Color.badgeText(onHex: dark), .white, dark)
        }
        for light in ["#F2F2F2", "#B4B8BC", "#C5A25A", "#EF6B1F", "#8E949A", "#3A7BD5"] {
            XCTAssertEqual(Color.badgeText(onHex: light), .black, light)
        }
        XCTAssertEqual(Color.badgeText(onHex: nil), .white, "no colour: the accent badge")
        XCTAssertNil(Color(hex: "#12345"))
    }
}
