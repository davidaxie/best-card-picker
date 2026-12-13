import CoreLocation
import MapKit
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
        XCTAssertEqual(m.selectedTab, .map, "the app opens on the Map, its first tab")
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
    /// Map tab sends you to Settings only when location is off (or not
    /// precise); Saved places shows a note only while alerts are on without "Always".
    func testOnlySavedPlaceAlertsNeedAlways() {
        let all: [CLAuthorizationStatus] = [.notDetermined, .restricted, .denied, .authorizedWhenInUse, .authorizedAlways]
        XCTAssertEqual(all.map { LocationAccess.note($0, precise: true) }, [nil, .restricted, .off, nil, nil])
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
        try lock(store)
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
        try unlock(store)   // an atomic save keeps the old file's permissions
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

    // MARK: Failures

    private func tempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// As while the phone is locked: the file is there but can't be read
    /// (complete file protection refuses it like a permission).
    private func lock(_ store: DocumentStore) throws {
        if !FileManager.default.fileExists(atPath: store.url.path) { try store.save(.defaults()) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: store.url.path)
    }

    private func unlock(_ store: DocumentStore) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.url.path)
    }

    private func keptFiles(in dir: URL, of name: String = "best-card-picker") throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("\(name).damaged-") }
    }

    /// A damaged data file is never saved over: it's kept beside the new one,
    /// and the copy in the snapshot (written with every save) takes its place.
    func testDamagedFileIsKeptAndTheSnapshotsCopyRestored() throws {
        let dir = try tempDirectory()
        let store = DocumentStore(directory: dir), snapshots = SnapshotStore(directory: dir)
        var saved = AppData.fixture()
        saved.offlineMode = true
        try snapshots.save(SharedSnapshot(appData: saved))
        let damaged = Data(#"{"schema": 1, "cardsFile": {"cards": ["#.utf8)   // cut short
        try damaged.write(to: store.url)

        let m = AppModel(store: store, snapshots: snapshots)
        XCTAssertFalse(m.readOnly)
        XCTAssertEqual(m.dataNotice, AppModel.restoredNotice)
        XCTAssertEqual(m.data.cardsFile.cards.map(\.id), saved.cardsFile.cards.map(\.id))
        XCTAssertTrue(m.data.offlineMode)
        XCTAssertEqual(store.load()?.cardsFile.cards.count, 6, "the restored copy is saved")
        let kept = try keptFiles(in: dir)
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try Data(contentsOf: kept[0]), damaged, "the damaged file is kept as it was")
        m.update { $0.preferCashOnTie = false }
        XCTAssertEqual(store.load()?.preferCashOnTie, false, "changes save again")
    }

    func testDamagedFileWithNoCopyStartsEmptyAndKeepsIt() throws {
        let dir = try tempDirectory()
        let store = DocumentStore(directory: dir)
        try Data([0x00, 0xFF, 0x13]).write(to: store.url)
        let m = AppModel(store: store, snapshots: SnapshotStore(directory: dir))
        XCTAssertFalse(m.readOnly)
        XCTAssertEqual(m.dataNotice, AppModel.restartedNotice)
        XCTAssertTrue(m.data.cardsFile.cards.isEmpty)
        XCTAssertNotNil(store.load())
        XCTAssertEqual(try keptFiles(in: dir).count, 1)
    }

    /// While the phone is locked nothing is saved over the file, and it loads
    /// when the app next comes to the front.
    func testLockedFileIsLeftAloneUntilItCanBeRead() throws {
        let dir = try tempDirectory()
        let store = DocumentStore(directory: dir), snapshots = SnapshotStore(directory: dir)
        var onDisk = AppData.fixture()
        _ = onDisk.migrate(catalog: CatalogFile.bundled ?? CatalogFile())
        try store.save(onDisk)
        let bytes = try Data(contentsOf: store.url)
        try snapshots.save(SharedSnapshot(appData: .defaults()))
        try lock(store)

        let m = AppModel(store: store, snapshots: snapshots)
        XCTAssertTrue(m.readOnly)
        XCTAssertNil(m.dataNotice)
        m.update { $0.offlineMode = true }
        try unlock(store)
        XCTAssertEqual(try Data(contentsOf: store.url), bytes, "nothing saved over it")
        XCTAssertTrue(try keptFiles(in: dir).isEmpty)

        m.reloadIfReadable()
        XCTAssertFalse(m.readOnly)
        XCTAssertEqual(m.data.cardsFile.cards.count, 6)
        XCTAssertFalse(m.data.offlineMode)
    }

    /// Data this build can't read but that isn't damaged (a newer version's,
    /// after a downgrade) is never written over, nor its snapshot.
    func testDataFromANewerVersionIsNeverWrittenOver() throws {
        var newer = AppData.fixture()
        newer.schema = AppData.currentSchema + 1
        let unknownShape = Data(#"{"schema": 1, "cardsFile": {"version": 2, "wallets": []}}"#.utf8)
        for document in [try JSONCoding.encoder.encode(newer), unknownShape] {
            let dir = try tempDirectory()
            let store = DocumentStore(directory: dir), snapshots = SnapshotStore(directory: dir)
            try document.write(to: store.url)
            try snapshots.save(SharedSnapshot(appData: newer))
            let snapshot = try Data(contentsOf: try XCTUnwrap(snapshots.url))

            let m = AppModel(store: store, snapshots: snapshots)
            XCTAssertTrue(m.readOnly)
            XCTAssertEqual(m.saveError, AppModel.cantReadNewer)
            XCTAssertNil(m.dataNotice)
            m.update { $0.offlineMode.toggle() }
            m.reloadIfReadable()
            XCTAssertEqual(m.saveError, AppModel.cantReadNewer)
            XCTAssertEqual(try Data(contentsOf: store.url), document, "the file is left as it was")
            XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(snapshots.url)), snapshot, "and so is the snapshot")
            XCTAssertTrue(try keptFiles(in: dir).isEmpty)
        }
    }

    /// A damaged snapshot can't restore anything: it's kept too, the app
    /// starts empty, and Clear all data deletes what was kept.
    func testDamagedFileAndSnapshotAreBothKeptUntilClearAllData() throws {
        let dir = try tempDirectory()
        let store = DocumentStore(directory: dir), snapshots = SnapshotStore(directory: dir)
        try Data("not json".utf8).write(to: store.url)
        try Data("not json either".utf8).write(to: try XCTUnwrap(snapshots.url))

        let m = AppModel(store: store, snapshots: snapshots)
        XCTAssertFalse(m.readOnly)
        XCTAssertNil(m.saveError)
        XCTAssertEqual(m.dataNotice, AppModel.restartedNotice)
        XCTAssertEqual(try keptFiles(in: dir).count, 1)
        XCTAssertEqual(try keptFiles(in: dir, of: "snapshot").count, 1)
        XCTAssertNotNil(snapshots.load(), "a new snapshot is written")

        m.clearAllData()
        XCTAssertTrue(try keptFiles(in: dir).isEmpty)
        XCTAssertTrue(try keptFiles(in: dir, of: "snapshot").isEmpty)
    }

    /// With the app in front the phone is unlocked, so a file that still
    /// can't be read has another problem: say so instead of silently not saving.
    func testUnreadableFileWithTheAppInFrontSaysSo() throws {
        let dir = try tempDirectory()
        let store = DocumentStore(directory: dir)
        try store.save(.fixture())
        try lock(store)
        let m = AppModel(store: store, snapshots: SnapshotStore(directory: dir))
        XCTAssertTrue(m.readOnly)
        XCTAssertNil(m.saveError, "a locked phone is normal at a background launch")

        m.reloadIfReadable()
        XCTAssertEqual(m.saveError, AppModel.cantRead)
        try unlock(store)
        m.reloadIfReadable()
        XCTAssertFalse(m.readOnly)
        XCTAssertNil(m.saveError)
    }

    /// A restore that works on a later try saves normally again, the snapshot
    /// for the widget included.
    func testRestoreThatWorksLaterSavesTheSnapshotAgain() throws {
        let dir = try tempDirectory()
        let store = DocumentStore(directory: dir), snapshots = SnapshotStore(directory: dir)
        try Data("not json".utf8).write(to: store.url)
        try Data("not json either".utf8).write(to: try XCTUnwrap(snapshots.url))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)   // nothing can be moved
        let m = AppModel(store: store, snapshots: snapshots)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        XCTAssertTrue(m.readOnly)
        XCTAssertEqual(m.saveError, AppModel.cantRead)

        m.reloadIfReadable()
        XCTAssertFalse(m.readOnly)
        XCTAssertNil(m.saveError)
        XCTAssertEqual(m.dataNotice, AppModel.restartedNotice)
        XCTAssertNotNil(snapshots.load(), "the snapshot is written again")
        XCTAssertEqual(try keptFiles(in: dir).count, 1)
        XCTAssertEqual(try keptFiles(in: dir, of: "snapshot").count, 1)
    }

    /// After a downgrade, a newer version's snapshot is never restored over a
    /// damaged file as if it were this version's: it's kept, and the app starts empty.
    func testANewerVersionsSnapshotIsNeverRestored() throws {
        let dir = try tempDirectory()
        let store = DocumentStore(directory: dir), snapshots = SnapshotStore(directory: dir)
        var newer = AppData.fixture()
        newer.schema = AppData.currentSchema + 1
        try snapshots.save(SharedSnapshot(appData: newer))
        try Data("not json".utf8).write(to: store.url)

        let m = AppModel(store: store, snapshots: snapshots)
        XCTAssertFalse(m.readOnly)
        XCTAssertEqual(m.dataNotice, AppModel.restartedNotice)
        XCTAssertTrue(m.data.cardsFile.cards.isEmpty)
        XCTAssertEqual(store.load()?.schema, AppData.currentSchema)
        XCTAssertEqual(try keptFiles(in: dir, of: "snapshot").count, 1, "the newer snapshot is kept")
    }

    /// Unreadable at launch (locked), damaged once it can be read: the same restore.
    func testDamagedFileFoundAfterUnlockIsRestored() throws {
        let dir = try tempDirectory()
        let store = DocumentStore(directory: dir), snapshots = SnapshotStore(directory: dir)
        try snapshots.save(SharedSnapshot(appData: .fixture()))
        try Data("not json".utf8).write(to: store.url)
        try lock(store)
        let m = AppModel(store: store, snapshots: snapshots)
        XCTAssertTrue(m.readOnly)

        try unlock(store)
        m.reloadIfReadable()
        XCTAssertFalse(m.readOnly)
        XCTAssertEqual(m.dataNotice, AppModel.restoredNotice)
        XCTAssertEqual(store.load()?.cardsFile.cards.count, 6)
        XCTAssertEqual(try keptFiles(in: dir).count, 1)
    }

    /// The Map tab's card on an iPhone 17 Pro Max: status bar 62, tab bar 83.
    private let proMax = CardLayout(height: 956, safeTop: 62, safeBottom: 83, header: 70)

    /// The card's three positions, on a large and a small iPhone and at the
    /// largest text sizes. Flightpost's map card uses the same numbers.
    func testMapCardPositions() {
        XCTAssertEqual(proMax.expanded, 70, "just under the status bar")
        XCTAssertEqual(proMax.medium, 478, "half the screen")
        XCTAssertEqual(proMax.collapsed, 803, "the grabber and search field, above the tab bar")
        let se = CardLayout(height: 667, safeTop: 20, safeBottom: 49, header: 70)
        XCTAssertEqual([se.expanded, se.medium, se.collapsed], [28, 334, 548])
        // A tall header (the largest text) keeps half height 120 points from collapsed.
        let large = CardLayout(height: 667, safeTop: 20, safeBottom: 49, header: 300)
        XCTAssertEqual(large.collapsed, 318)
        XCTAssertEqual(large.medium, large.collapsed - CardLayout.minimumGap)
        // Taller than the screen: collapsed is never above expanded.
        let huge = CardLayout(height: 667, safeTop: 20, safeBottom: 49, header: 800)
        XCTAssertEqual(huge.collapsed, huge.expanded)
        XCTAssertEqual(huge.medium, huge.expanded)
    }

    /// Where a release comes to rest, the rubber band past the ends, and the
    /// settle's starting speed.
    func testMapCardReleases() {
        XCTAssertEqual(proMax.detent(releasedAt: 500, velocity: 0), .medium, "the nearest position")
        XCTAssertEqual(proMax.detent(releasedAt: 700, velocity: 0), .collapsed)
        XCTAssertEqual(proMax.detent(releasedAt: 300, velocity: 400), .medium, "slower than a flick: where it coasts")
        XCTAssertEqual(proMax.detent(releasedAt: 480, velocity: CardLayout.flick), .collapsed, "a flick moves on a position")
        XCTAssertEqual(proMax.detent(releasedAt: 470, velocity: -CardLayout.flick), .expanded)
        XCTAssertEqual(proMax.detent(releasedAt: 60, velocity: -2000), .expanded, "nothing above expanded")

        XCTAssertEqual(proMax.resisted(400), 400)
        XCTAssertEqual(CardLayout.rubberBand(0), 0)
        XCTAssertLessThan(proMax.resisted(proMax.collapsed + 200), proMax.collapsed + 80)
        XCTAssertGreaterThan(proMax.resisted(proMax.expanded - 200), proMax.expanded - 80)

        XCTAssertEqual(CardLayout.settleVelocity(from: 600, to: 803, velocity: 406), 2, accuracy: 0.001)
        XCTAssertEqual(CardLayout.settleVelocity(from: 780, to: 803, velocity: 3000), CardLayout.maxSettleVelocity,
                       "a hard flick just short of a position doesn't swing far past it")
        XCTAssertEqual(CardLayout.settleVelocity(from: 500, to: 478, velocity: 300), 0, "moving away, it starts at rest")
        XCTAssertEqual(CardLayout.settleVelocity(from: 478, to: 478, velocity: 300), 0)

        XCTAssertEqual(proMax.mapInset(restingAt: .collapsed), 956 - 803, "Apple Maps' logo just above the card")
        XCTAssertEqual(proMax.mapInset(restingAt: .medium), 956 - 478)
        XCTAssertEqual(proMax.mapInset(restingAt: .expanded), 956 - 478, "no higher than half height")
    }

    /// Catching the card as it settles picks it up where it's drawn.
    func testMapCardIsPickedUpWhereItIsDrawn() {
        let spring = CardSettle(start: 10, distance: 300, velocity: 0, reduceMotion: false)
        XCTAssertEqual(spring.remaining(at: 10), 300, accuracy: 0.5)
        XCTAssertLessThan(spring.remaining(at: 10.15), 300)
        XCTAssertGreaterThan(spring.remaining(at: 10.15), 0)
        XCTAssertEqual(spring.remaining(at: 12), 0, accuracy: 0.5)
        XCTAssertTrue(spring.isDone(at: 12))
        let eased = CardSettle(start: 0, distance: -100, velocity: 0, reduceMotion: true)
        XCTAssertEqual(eased.remaining(at: 0.1), -50, accuracy: 0.5, "halfway through Reduce Motion's ease")
        XCTAssertTrue(eased.isDone(at: CardSettle.easeDuration))

        let card = MapCardModel()
        card.layout = proMax
        card.move(to: .collapsed)
        let now = CACurrentMediaTime()
        let drawn = card.drawnTop(at: now + 0.1)
        XCTAssertGreaterThan(drawn, proMax.medium)
        XCTAssertLessThan(drawn, proMax.collapsed)
        XCTAssertEqual(card.drawnTop(at: now + 5), proMax.collapsed)
        XCTAssertEqual(card.detent, .collapsed)
        XCTAssertEqual(card.cycle(), .medium, "a tap goes one position up")
        XCTAssertEqual(card.cycle(), .expanded)
        XCTAssertEqual(card.cycle(), .medium, "and from full screen back to half")
    }

    /// The card follows the finger: each step of a drag is measured from where
    /// it started, not added to where the last step left it.
    func testMapCardFollowsTheFinger() {
        let card = MapCardModel()
        card.layout = proMax
        for step in [10, 20, 30] as [CGFloat] { card.drag(translation: -step) }
        XCTAssertEqual(card.top, proMax.medium - 30)
        card.endDrag(velocity: 0)
        XCTAssertFalse(card.isDragging)
        XCTAssertEqual(card.detent, .medium)

        // From the list: the handoff gives the card's top itself.
        card.drag(toUnresisted: proMax.medium + 40)
        card.drag(toUnresisted: proMax.medium + 50)
        XCTAssertEqual(card.top, proMax.medium + 50)
        card.endDrag(velocity: 0)
        XCTAssertEqual(card.detent, .medium, "let go near half screen, slowly")
    }

    /// Search results come from around the map in view and are framed with
    /// room around them, and the map's first move to you isn't taken for a
    /// framing it was asked for.
    func testSearchResultsFitTheMap() {
        let here = CLLocationCoordinate2D(latitude: 45.5, longitude: -122.6)
        XCTAssertGreaterThan(MKCoordinateRegion(fitting: [here]).span.latitudeDelta, 0.0035, "one place isn't shown at street level")
        let two = MKCoordinateRegion(fitting: [here, CLLocationCoordinate2D(latitude: 45.6, longitude: -122.7)])
        XCTAssertEqual(two.center.latitude, 45.55, accuracy: 1e-9)
        XCTAssertEqual(two.center.longitude, -122.65, accuracy: 1e-9)
        XCTAssertEqual(two.span.latitudeDelta, 0.16, accuracy: 1e-9)
        XCTAssertEqual(two.span.longitudeDelta, 0.13, accuracy: 1e-9)
        XCTAssertEqual(MKCoordinateRegion(fitting: []).span.latitudeDelta, 0)

        let asked = MKCoordinateRegion(center: here, latitudinalMeters: 600, longitudinalMeters: 600)
        func visible(_ center: CLLocationCoordinate2D, latitudes: Double, longitudes: Double) -> MKCoordinateRegion {
            MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: asked.span.latitudeDelta * latitudes,
                                                                      longitudeDelta: asked.span.longitudeDelta * longitudes))
        }
        XCTAssertTrue(NearbyView.isShowing(visible(here, latitudes: 2.5, longitudes: 1), asked), "fitted across a tall map")
        XCTAssertFalse(NearbyView.isShowing(visible(here, latitudes: 3, longitudes: 3), asked), "zoomed out")
        let away = CLLocationCoordinate2D(latitude: 45.51, longitude: -122.6)
        XCTAssertFalse(NearbyView.isShowing(visible(away, latitudes: 1, longitudes: 1), asked), "somewhere else")

        // A search covers the map in view, or about 11 km from a street-level
        // map, and keeps to that area and as much again around it.
        let area = NearbySearch.searchArea(asked)
        XCTAssertEqual(area.span.latitudeDelta, NearbySearch.searchSpan)
        XCTAssertEqual(area.span.longitudeDelta, NearbySearch.searchSpan)
        XCTAssertEqual(NearbySearch.searchArea(visible(here, latitudes: 30, longitudes: 30)).span.latitudeDelta,
                       asked.span.latitudeDelta * 30, accuracy: 1e-9, "a city-wide map is searched as shown")
        XCTAssertTrue(NearbySearch.isAround(CLLocationCoordinate2D(latitude: 45.53, longitude: -122.6), area), "3 km off")
        XCTAssertTrue(NearbySearch.isAround(CLLocationCoordinate2D(latitude: 45.5 + area.span.latitudeDelta * 0.9, longitude: -122.6), area))
        XCTAssertFalse(NearbySearch.isAround(CLLocationCoordinate2D(latitude: 45.5 + area.span.latitudeDelta * 1.1, longitude: -122.6), area))
        XCTAssertFalse(NearbySearch.isAround(CLLocationCoordinate2D(latitude: 37.33, longitude: -121.89), area), "another state")
        let fiji = NearbySearch.searchArea(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: -17.8, longitude: 179.95),
                                                              latitudinalMeters: 600, longitudinalMeters: 600))
        XCTAssertTrue(NearbySearch.isAround(CLLocationCoordinate2D(latitude: -17.8, longitude: -179.97), fiji), "across 180°")
    }

    /// Each Apple Maps failure gets a plain message; "no places found" isn't one.
    func testAppleMapsErrorsSayWhatHappened() {
        typealias Problem = NearbySearch.SearchError
        XCTAssertNil(Problem(lookupError: MKError(.placemarkNotFound)), "no places is an empty list")
        XCTAssertEqual(Problem(lookupError: MKError(.loadingThrottled)), .busy)
        XCTAssertEqual(Problem(lookupError: MKError(.serverFailure)), .failed)
        XCTAssertEqual(Problem(lookupError: MKError(.unknown)), .failed)
        XCTAssertEqual(Problem(lookupError: URLError(.notConnectedToInternet)), .noConnection)
        let wrapped = NSError(domain: MKError.errorDomain, code: Int(MKError.Code.serverFailure.rawValue),
                              userInfo: [NSUnderlyingErrorKey: URLError(.timedOut) as NSError])
        XCTAssertEqual(Problem(lookupError: wrapped), .noConnection)
        let deeper = NSError(domain: MKError.errorDomain, code: Int(MKError.Code.serverFailure.rawValue), userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "GEOErrorDomain", code: -8, userInfo: [NSUnderlyingErrorKey: URLError(.networkConnectionLost) as NSError]),
        ])
        XCTAssertEqual(Problem(lookupError: deeper), .noConnection)
        XCTAssertEqual(Problem(lookupError: NSError(domain: MKError.errorDomain, code: -1)), .failed, "no crash on a negative code")
        XCTAssertEqual(Problem(lookupError: CocoaError(.fileReadUnknown)), .failed)
        for problem in [Problem.offline, .noConnection, .busy, .failed] {
            XCTAssertFalse(problem.localizedDescription.contains("operation couldn"), "\(problem)")
        }
    }

    /// With Precise Location off a fix is kilometres wide: the app says so
    /// instead of guessing the store, and saved place alerts can't run.
    func testApproximateLocationIsNamed() {
        let all: [CLAuthorizationStatus] = [.notDetermined, .restricted, .denied, .authorizedWhenInUse, .authorizedAlways]
        XCTAssertEqual(all.map { LocationAccess.note($0, precise: false) }, [nil, .restricted, .off, .approximate, .approximate])
        XCTAssertEqual([LocationAccess.Note.off, .restricted, .approximate].map(\.opensSettings), [true, false, true])
        XCTAssertTrue(LocationAccess.alertsNeedPrecise(.authorizedAlways, precise: false, alertsOn: true))
        XCTAssertFalse(LocationAccess.alertsNeedPrecise(.authorizedAlways, precise: false, alertsOn: false))
        XCTAssertFalse(LocationAccess.alertsNeedPrecise(.authorizedAlways, precise: true, alertsOn: true))
        XCTAssertFalse(LocationAccess.alertsNeedPrecise(.denied, precise: false, alertsOn: true), "the location note covers it")
    }

    /// Every wrong file is refused with a reason before anything is replaced.
    func testBadImportsAreRefused() throws {
        let dir = try tempDirectory()
        func importing(_ data: Data) throws -> ImportController {
            let url = dir.appendingPathComponent("\(UUID().uuidString).json")
            try data.write(to: url)
            let importer = ImportController()
            importer.load(from: url)
            return importer
        }
        let good = try JSONCoding.exportCards(AppData.fixture().cardsFile)
        var numbered = AppData.fixture().cardsFile
        numbered.cards[0].name = String(repeating: "1", count: 16)   // card-shaped, built at runtime
        let cases: [(String, Data)] = [
            ("empty", Data()),
            ("not text", Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])),
            ("a JSON list", Data("[1, 2, 3]".utf8)),
            ("wrong types", Data(#"{"version": "one", "cards": 5}"#.utf8)),
            ("cut short", good.prefix(good.count / 2)),
            ("a card number", try JSONEncoder().encode(numbered)),
        ]
        for (label, data) in cases {
            let importer = try importing(data)
            XCTAssertNil(importer.pending, label)
            XCTAssertFalse((importer.error ?? "").isEmpty, label)
        }

        let big = dir.appendingPathComponent("big.json")
        XCTAssertTrue(FileManager.default.createFile(atPath: big.path, contents: nil))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(ImportController.maxBytes + 1))
        try handle.close()
        let importer = ImportController()
        importer.load(from: big)
        XCTAssertNil(importer.pending)
        XCTAssertEqual(importer.error, ImportController.tooBig)

        let ok = try importing(good)
        XCTAssertEqual(ok.pending?.cards.count, 6)
        XCTAssertNil(ok.error)
    }
}
