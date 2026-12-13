import Foundation
import BestCardEngine

/// The app's single source of truth: one JSON file in Documents, written with
/// complete file protection (unreadable while the phone is locked).
public struct DocumentStore: Sendable {
    public static let fileName = "best-card-picker.json"
    public let url: URL

    public init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        url = dir.appendingPathComponent(Self.fileName)
    }

    /// Why the file couldn't be loaded.
    public enum LoadError: Error {
        /// Its bytes couldn't be read: the phone is locked (complete file
        /// protection) or the disk failed. The file may be fine.
        case unreadable(Error)
        /// Its bytes aren't JSON at all (cut short, empty, garbage): damaged.
        case damaged(Error)
        /// JSON this build can't read, such as a newer version's data after a
        /// downgrade. It may be fine, so it must be left exactly as it is.
        case unsupported(Error?)
    }

    /// The saved data, or nil when nothing has been saved yet.
    public func read() throws -> AppData? {
        let bytes: Data
        do {
            bytes = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw LoadError.unreadable(error)
        }
        let appData: AppData
        do {
            appData = try JSONCoding.decoder.decode(AppData.self, from: bytes)
        } catch {
            guard (try? JSONSerialization.jsonObject(with: bytes)) != nil else { throw LoadError.damaged(error) }
            throw LoadError.unsupported(error)
        }
        // Saving it would drop whatever the newer schema added.
        guard appData.schema <= AppData.currentSchema else { throw LoadError.unsupported(nil) }
        return appData
    }

    public func load() -> AppData? {
        try? read()
    }

    /// Moves a damaged file aside instead of letting a save replace it:
    /// nothing the app can't read is ever deleted (until Clear all data).
    @discardableResult
    public func setAside(now: Date = Date()) throws -> URL {
        try KeptFiles.setAside(url, now: now)
    }

    /// Damaged files set aside, as Clear all data deletes them.
    public func deleteKept() {
        KeptFiles.delete(besides: url)
    }

    public func save(_ appData: AppData) throws {
        let data = try JSONCoding.encoder.encode(appData)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    public func delete() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// A copy of what the widget, the App Intent and background region alerts
/// need, in the App Group container. It must be readable while the phone is
/// locked (a geofence fires with the phone in a pocket), so it uses
/// "complete until first unlock" protection instead of "complete". It holds
/// card names and public earn rates, saved place names and coordinates, and
/// the last answer shown. Never card numbers.
public struct SharedSnapshot: Codable, Equatable, Sendable {
    public var appData: AppData
    public var lastAnswer: LastAnswer?

    public init(appData: AppData, lastAnswer: LastAnswer? = nil) {
        self.appData = appData
        self.lastAnswer = lastAnswer
    }

    /// The last answer while its card is still in My cards and turned on, with
    /// the card's current nickname and badge. The widget shows only this, so a
    /// removed or turned-off card never stays on the lock screen.
    public var liveAnswer: LastAnswer? {
        guard var answer = lastAnswer, let id = answer.cardId, let card = appData.card(id), card.isEnabled else { return nil }
        answer.cardName = card.name
        answer.shortCode = card.shortCode
        return answer
    }
}

public struct LastAnswer: Codable, Equatable, Sendable {
    public var placeName: String
    /// The card picked. Absent in snapshots written before the card catalog;
    /// those answers are not shown.
    public var cardId: String?
    public var cardName: String
    public var shortCode: String?
    public var rateText: String
    public var centsText: String
    public var reason: String
    public var date: Date

    public init(placeName: String, cardId: String?, cardName: String, shortCode: String?, rateText: String, centsText: String, reason: String, date: Date) {
        self.placeName = placeName
        self.cardId = cardId
        self.cardName = cardName
        self.shortCode = shortCode
        self.rateText = rateText
        self.centsText = centsText
        self.reason = reason
        self.date = date
    }
}

public struct SnapshotStore: Sendable {
    public static let appGroup = "group.com.davidxie.bestcardpicker"
    public static let fileName = "snapshot.json"
    public let url: URL?

    public init(directory: URL? = nil) {
        if let directory {
            url = directory.appendingPathComponent(Self.fileName)
        } else {
            url = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup)?
                .appendingPathComponent(Self.fileName)
        }
    }

    public func load() -> SharedSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONCoding.decoder.decode(SharedSnapshot.self, from: data)
    }

    /// Whether there is a file, readable or not.
    public var exists: Bool {
        url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// Moves an unreadable snapshot aside, as `DocumentStore.setAside` does.
    public func setAside(now: Date = Date()) throws {
        guard let url else { return }
        _ = try KeptFiles.setAside(url, now: now)
    }

    public func deleteKept() {
        guard let url else { return }
        KeptFiles.delete(besides: url)
    }

    public func save(_ snapshot: SharedSnapshot) throws {
        guard let url else { return }
        let data = try JSONCoding.encoder.encode(snapshot)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    public func delete() {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Damaged files kept beside the file they were: "snapshot.json" becomes
/// "snapshot.damaged-2026-12-12T101500.json" (UTC), then "...T101500-2.json"
/// for a second one that second.
enum KeptFiles {
    static func setAside(_ url: URL, now: Date) throws -> URL {
        let stamp = now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let base = "\(url.deletingPathExtension().lastPathComponent).damaged-\(stamp)"
        let dir = url.deletingLastPathComponent()
        var kept = dir.appendingPathComponent("\(base).json")
        var count = 1
        while FileManager.default.fileExists(atPath: kept.path) {
            count += 1
            kept = dir.appendingPathComponent("\(base)-\(count).json")
        }
        try FileManager.default.moveItem(at: url, to: kept)
        return kept
    }

    static func delete(besides url: URL) {
        let dir = url.deletingLastPathComponent()
        let prefix = url.deletingPathExtension().lastPathComponent + ".damaged-"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }
}

public enum JSONCoding {
    public static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// cards.json for export: same schema the extension reads.
    public static func exportCards(_ file: CardsFile) throws -> Data {
        try encoder.encode(file)
    }
}
