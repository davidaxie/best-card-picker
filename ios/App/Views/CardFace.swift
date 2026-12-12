import SwiftUI
import BestCardEngine
import CardPickerCore

/// A drawn card face (PRD 8.6): a rounded 1.586:1 card in the catalog's two
/// colours with the issuer, the card's name and its network in plain words.
/// No issuer artwork, logos or photos. VoiceOver reads "<card name>, <network>".
struct CardFace: View {
    enum Size { case thumbnail, full }

    let art: CardArt
    var size: Size = .thumbnail

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size == .full ? 16 : 5, style: .continuous)
        shape
            .fill(LinearGradient(colors: [Color(hex: art.color) ?? .gray, Color(hex: art.color2) ?? .gray],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .aspectRatio(1.586, contentMode: .fit)
            .overlay { if size == .full { text } }
            // Light faces (Platinum, Apple Card) need an edge on a light background.
            // A visible edge, so dark cards don't vanish into dark mode's grey rows.
            .overlay(shape.strokeBorder(Color(.separator), lineWidth: size == .full ? 0.5 : 1))
            .frame(width: size == .thumbnail ? 52 : nil)
            .frame(maxWidth: size == .full ? 360 : nil)
            .accessibilityElement()
            .accessibilityLabel(art.accessibilityLabel)
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier("cardFace")
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let issuer = art.issuer {
                Text(issuer).font(.footnote.weight(.semibold)).opacity(0.85)
            }
            Spacer(minLength: 0)
            Text(art.name)
                .font(.headline)
                .lineLimit(3)
            HStack {
                Spacer()
                Text(art.networkText).font(.caption.weight(.heavy)).italic().opacity(0.9)
            }
        }
        .minimumScaleFactor(0.5)
        .foregroundStyle(Color(hex: art.text) ?? .white)
        .padding(Design.Space.l)
        // The face is a picture of a card (VoiceOver reads its label); past this
        // size its name no longer fits and ends in "…". Every screen with a full
        // face also names the card in its title or its nickname field.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// A list row's layout: the face beside the text, or above it at the accessibility
    /// text sizes, where the narrow column beside the face breaks names mid-word.
    static func rowLayout(_ typeSize: DynamicTypeSize) -> AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }
}

