import Foundation
import BestCardEngine

/// What a drawn card face shows (PRD 8.6): two gradient colours, a text
/// colour, the issuer, the card's name and its network as plain words. No
/// issuer artwork or logos.
public struct CardArt: Equatable, Sendable {
    public var color: String
    public var color2: String
    public var text: String
    public var issuer: String?
    public var name: String
    public var network: String

    /// Base colour of a custom card that has no badge colour.
    public static let customColor = "#4A5568"

    /// A catalog entry, before it is added.
    public static func of(_ entry: CatalogEntry) -> CardArt {
        CardArt(color: entry.art.color, color2: entry.art.color2, text: entry.art.text, issuer: entry.issuer,
                name: entry.card.name, network: entry.card.network)
    }

    /// A card in My cards, under its own nickname. A custom card's badge
    /// colour becomes a gradient, with dark or light text, whichever reads better.
    public static func of(_ card: Card, catalog: CatalogFile?) -> CardArt {
        if let entry = catalog?.entry(card.catalogId) {
            var art = of(entry)
            art.name = card.name
            art.network = card.network
            return art
        }
        let base = RGB(hex: card.color) ?? RGB(hex: customColor)!
        return CardArt(color: base.hex, color2: base.darkened(0.3).hex, text: base.prefersDarkText ? "#1A1A1A" : "#FFFFFF",
                       issuer: nil, name: card.name, network: card.network)
    }

    /// "VISA", "MASTERCARD", "AMERICAN EXPRESS", "DISCOVER".
    public var networkText: String { Catalog.networkName(network).uppercased() }

    /// What VoiceOver reads: "Chase Sapphire Reserve, Visa" (PRD 12).
    public var accessibilityLabel: String { "\(name), \(Catalog.networkName(network))" }
}

/// An sRGB colour from "#RRGGBB".
public struct RGB: Equatable, Sendable {
    public var r: Double, g: Double, b: Double

    public init?(hex: String?) {
        guard var s = hex?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else { return nil }
        s.removeFirst()
        guard s.count == 6, s.allSatisfy(\.isHexDigit), let v = UInt32(s, radix: 16) else { return nil }
        r = Double((v >> 16) & 0xFF) / 255
        g = Double((v >> 8) & 0xFF) / 255
        b = Double(v & 0xFF) / 255
    }

    init(r: Double, g: Double, b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    public var hex: String {
        func byte(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// Mixed toward black by `amount` (0...1).
    public func darkened(_ amount: Double) -> RGB {
        RGB(r: r * (1 - amount), g: g * (1 - amount), b: b * (1 - amount))
    }

    /// WCAG relative luminance.
    public var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// Dark text (#1A1A1A) has more contrast than white on this colour.
    public var prefersDarkText: Bool {
        let dark = RGB(hex: "#1A1A1A")!.luminance
        let onWhite = (1.05) / (luminance + 0.05)
        let onDark = (luminance + 0.05) / (dark + 0.05)
        return onDark > onWhite
    }
}
