import SwiftUI

/// One spacing, shape, colour and motion system for every screen, kept in one
/// place so screens can't drift apart.
///
/// Text uses the system text styles, so Dynamic Type works everywhere:
/// - The answer: card name `.title2.bold()`, value `.title3.weight(.semibold)`,
///   reason `.callout`, then `.footnote` and `.caption` in `.secondary`.
/// - Rows: name `.headline`, detail `.caption` or `.subheadline` in `.secondary`.
/// - Notes under a section: the List footer's own style.
/// - Warnings in `Palette.warning`, never the system orange (too light for text).
///
/// Titles: the Pick and Map tabs, where the content is the tool, use inline
/// titles; My cards and Settings, which are lists, use large titles.
enum Design {
    /// Spacing on a 4-point grid.
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    /// Corner radii. Every rounded shape is continuous, like the system's own.
    enum Radius {
        /// A card badge ("GOLD").
        static let badge: CGFloat = 5
        /// A highlighted row outside a List.
        static let row: CGFloat = 10
        /// A grid tile, the undo banner.
        static let control: CGFloat = 14
        /// The answer card.
        static let card: CGFloat = 18
    }

    /// Colours with the contrast small text needs (4.5:1) in light and dark.
    /// The system orange and green are too light for footnote text on white.
    enum Palette {
        /// Something to check: a stale rule, an unknown category, a missing permission.
        static let warning = Color("Warning")
        /// Something done: in My cards, monitored.
        static let positive = Color("Positive")
    }

    /// Two curves for everything that moves. Under Reduce Motion they are short
    /// fades with no spring, and transitions fade instead of moving (see
    /// `AnyTransition.arrive`).
    @MainActor enum Motion {
        /// A selection or small state change: a tile, a chip, a switch's effect.
        static var select: Animation {
            UIAccessibility.isReduceMotionEnabled ? .easeInOut(duration: 0.15) : .snappy(duration: 0.22)
        }
        /// Content arriving or swapping: the answer, results, a sheet's next step.
        static var content: Animation {
            UIAccessibility.isReduceMotionEnabled ? .easeInOut(duration: 0.2) : .smooth(duration: 0.32)
        }
    }
}

extension RoundedRectangle {
    init(_ radius: CGFloat) {
        self.init(cornerRadius: radius, style: .continuous)
    }
}

extension AnyTransition {
    /// Content arriving from just above, or only fading under Reduce Motion.
    static func arrive(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)).combined(with: .scale(scale: 0.98, anchor: .top))
    }
}

/// A tile or card that presses in under the finger, as system buttons do.
struct PressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(Design.Motion.select, value: configuration.isPressed)
    }
}

/// A full-width row outside a List that highlights under the finger, as a
/// List row does.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(Design.Radius.row)
                    .fill(Color(.systemFill))
                    .padding(.horizontal, -Design.Space.s)
                    .opacity(configuration.isPressed ? 1 : 0)
            }
    }
}
