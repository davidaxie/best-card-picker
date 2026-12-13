import MapKit
import SwiftUI
import UIKit

/// Where the Map tab's card rests, as in Apple Maps and Find My.
enum CardDetent: Int, CaseIterable, Comparable, Sendable {
    /// Only the grabber and the search field: the map fills the screen.
    case collapsed
    /// About half the screen.
    case medium
    /// The whole screen, just under the status bar.
    case expanded

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var larger: CardDetent { CardDetent(rawValue: rawValue + 1) ?? self }
    var smaller: CardDetent { CardDetent(rawValue: rawValue - 1) ?? self }

    /// What VoiceOver says the card is set to.
    var spoken: String {
        switch self {
        case .collapsed: return "Collapsed"
        case .medium: return "Half screen"
        case .expanded: return "Full screen"
        }
    }
}

/// The card's top edge at each position, in points from the top of the
/// screen, and how a drag comes to rest. Flightpost's map card uses the same
/// numbers, so the two apps feel alike.
struct CardLayout: Equatable {
    let height: CGFloat
    let safeTop: CGFloat
    let expanded: CGFloat
    let medium: CGFloat
    let collapsed: CGFloat

    /// The gap kept between the medium position and the other two.
    static let minimumGap: CGFloat = 120
    /// From this speed (points a second) a release always moves on a position.
    static let flick: CGFloat = 500

    /// - Parameters:
    ///   - height: the whole screen, top to bottom.
    ///   - safeTop: the status bar.
    ///   - safeBottom: the tab bar and the home indicator.
    ///   - header: the grabber and the search field, which stay above the tab bar when collapsed.
    init(height: CGFloat, safeTop: CGFloat, safeBottom: CGFloat, header: CGFloat) {
        self.height = height
        self.safeTop = safeTop
        expanded = safeTop + 8
        collapsed = max(expanded, height - safeBottom - header)
        let lowest = expanded + Self.minimumGap, highest = collapsed - Self.minimumGap
        medium = highest > lowest ? min(max((height / 2).rounded(), lowest), highest) : (expanded + collapsed) / 2
    }

    func top(_ detent: CardDetent) -> CGFloat {
        switch detent {
        case .collapsed: return collapsed
        case .medium: return medium
        case .expanded: return expanded
        }
    }

    /// Where a drag let go at `top`, moving at `velocity` points a second
    /// (down is positive), comes to rest: the position nearest to where the
    /// card would coast, and after a flick at least the next position its way.
    func detent(releasedAt top: CGFloat, velocity: CGFloat) -> CardDetent {
        let coast = top + velocity * 0.1
        let nearest = CardDetent.allCases.min { abs(self.top($0) - coast) < abs(self.top($1) - coast) } ?? .medium
        if velocity <= -Self.flick {
            let above = CardDetent.allCases.filter { self.top($0) < top - 1 }.min() ?? .expanded
            return max(nearest, above)
        }
        if velocity >= Self.flick {
            let below = CardDetent.allCases.filter { self.top($0) > top + 1 }.max() ?? .collapsed
            return min(nearest, below)
        }
        return nearest
    }

    /// Past the top or bottom position the card follows the finger less and
    /// less, as a scroll view does at its ends.
    func resisted(_ top: CGFloat) -> CGFloat {
        if top < expanded { return expanded - Self.rubberBand(expanded - top) }
        if top > collapsed { return collapsed + Self.rubberBand(top - collapsed) }
        return top
    }

    static func rubberBand(_ distance: CGFloat, limit: CGFloat = 80) -> CGFloat {
        (1 - 1 / (distance * 0.55 / limit + 1)) * limit
    }

    /// The card's top corners.
    static let cornerRadius: CGFloat = 24

    /// The map's bottom inset with the card at rest at `detent`: Apple Maps'
    /// logo and Legal link sit just above the card, up to half height (a
    /// full-height card covers them with the rest of the map, as in Maps).
    func mapInset(restingAt detent: CardDetent) -> CGFloat {
        height - min(max(top(detent), medium), collapsed)
    }

    /// The fastest a settle starts, in distances a second: a hard flick let
    /// go just short of a position would otherwise swing well past it.
    static let maxSettleVelocity: CGFloat = 14

    /// The settle's starting speed, in distances a second, for a release at
    /// `top` moving at `velocity` points a second. A release moving away from
    /// where it settles starts at rest, so the card doesn't swing out past the
    /// rubber band.
    static func settleVelocity(from top: CGFloat, to target: CGFloat, velocity: CGFloat) -> CGFloat {
        let distance = target - top
        return abs(distance) < 1 ? 0 : min(max(velocity / distance, 0), maxSettleVelocity)
    }
}

/// The card's position, shared by the card, the map around it and the drag
/// that moves it from the list.
@MainActor
@Observable
final class MapCardModel {
    /// Where the card rests, or settles. Medium at first; kept while the app runs.
    private(set) var detent: CardDetent = .medium
    /// Where the card last came to rest: it changes as a settle ends, not at
    /// every step, so the map's insets (which move the map) change only then.
    private(set) var restingDetent: CardDetent = .medium
    /// Settles still under way. SwiftUI adds each new spring to those still
    /// running, so the card is drawn short of `top` by what they all have
    /// left to go.
    @ObservationIgnored private var settles: [CardSettle] = []
    /// The card's top while a finger moves it; nil at rest.
    private(set) var dragTop: CGFloat?
    var layout = CardLayout(height: 800, safeTop: 0, safeBottom: 0, header: 70)
    /// The grabber and the search field, measured, so the collapsed card
    /// fits them at every text size.
    var headerHeight: CGFloat = 70
    /// Off in Offline mode: there's no map to uncover, so the card fills the screen.
    var draggable = true
    @ObservationIgnored var reduceMotion = false
    /// Told when a finger starts moving the card (the search puts the keyboard away).
    @ObservationIgnored var onDragStart: (() -> Void)?
    @ObservationIgnored private(set) lazy var handoff = CardScrollHandoff(card: self)
    @ObservationIgnored private var dragStartTop: CGFloat?

    var top: CGFloat { dragTop ?? layout.top(detent) }
    var isDragging: Bool { dragTop != nil }

    func move(to detent: CardDetent, velocity: CGFloat = 0) {
        let from = top, to = layout.top(detent)
        let settle = CardSettle(start: CACurrentMediaTime(), distance: to - from,
                                velocity: CardLayout.settleVelocity(from: from, to: to, velocity: velocity), reduceMotion: reduceMotion)
        settles.removeAll { $0.isDone(at: settle.start) }
        if abs(settle.distance) >= 0.5 { settles.append(settle) }
        withAnimation(settle.animation) {
            self.detent = detent
            dragTop = nil
        } completion: { [weak self] in
            guard let self, self.detent == detent, !self.isDragging else { return }
            restingDetent = detent
        }
    }

    /// Where the card is drawn now, part way through a settle or at rest.
    func drawnTop(at now: TimeInterval = CACurrentMediaTime()) -> CGFloat {
        settles.removeAll { $0.isDone(at: now) }
        return settles.reduce(top) { $0 - $1.remaining(at: now) }
    }

    /// Starts a drag where the card is drawn, so catching it as it settles
    /// doesn't make it jump. Returns where this drag started.
    @discardableResult
    func pickUp() -> CGFloat {
        if let dragStartTop { return dragStartTop }
        let drawn = drawnTop()
        settles = []
        dragStartTop = drawn
        dragTop = drawn
        onDragStart?()
        return drawn
    }

    /// A drag on the header: `translation` from where it started.
    func drag(translation: CGFloat) {
        guard draggable else { return }
        let start = pickUp()
        dragTop = layout.resisted(start + translation)
    }

    /// A drag on the list: the card's unresisted top. The list's own handoff
    /// keeps it from going above expanded.
    func drag(toUnresisted top: CGFloat) {
        guard draggable else { return }
        pickUp()
        dragTop = layout.resisted(top)
    }

    func endDrag(velocity: CGFloat) {
        dragStartTop = nil
        guard let dragTop else { return }
        move(to: layout.detent(releasedAt: dragTop, velocity: velocity), velocity: velocity)
    }

    /// The grabber's tap and VoiceOver's activate: one position up, or from
    /// expanded back to medium. Returns where the card goes.
    @discardableResult
    func cycle() -> CardDetent {
        let next = detent == .expanded ? CardDetent.medium : detent.larger
        move(to: next)
        return next
    }
}

/// One settle of the card, to work out where it's drawn part way through.
struct CardSettle {
    static let spring = Spring(duration: 0.4, bounce: 0.08)
    /// Reduce Motion's ease.
    static let easeDuration: TimeInterval = 0.2

    let start: TimeInterval
    /// Points to go, down positive.
    let distance: CGFloat
    /// The spring's starting speed, in distances a second.
    let velocity: CGFloat
    let reduceMotion: Bool

    var animation: Animation {
        reduceMotion ? .easeInOut(duration: Self.easeDuration) : .interpolatingSpring(Self.spring, initialVelocity: velocity)
    }

    /// The points still to go at `now`.
    func remaining(at now: TimeInterval) -> CGFloat {
        let time = max(now - start, 0)
        let progress = reduceMotion
            ? UnitCurve.easeInOut.value(at: min(time / Self.easeDuration, 1))
            : Self.spring.value(target: 1.0, initialVelocity: velocity, time: time)
        return distance * (1 - progress)
    }

    func isDone(at now: TimeInterval) -> Bool {
        now - start >= (reduceMotion ? Self.easeDuration : Self.spring.settlingDuration)
    }
}

/// The card: a grabber and a header that always show, over content that
/// fades away as the card collapses. It sits inside the tab, not in a
/// system sheet, so the tab bar stays visible and tappable under it.
struct MapCard<Header: View, Content: View>: View {
    let card: MapCardModel
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content
    /// Resets whenever the header's drag stops, cancelled ones included.
    @GestureState private var headerDragging = false

    var body: some View {
        // Fixed (Offline mode, no map behind it), it starts under the status bar.
        let top = card.draggable ? card.top : card.layout.safeTop
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if card.draggable { CardGrabber(card: card) }
                header
            }
            .contentShape(Rectangle())
            .gesture(drag, including: card.draggable ? .all : .subviews)
            .onChange(of: headerDragging) { _, dragging in
                guard !dragging else { return }
                // After onEnded has had its turn (it can come after this): a drag
                // still going was cancelled by the system (an alert, Control
                // Center), which skips onEnded. Settle where it was let go.
                DispatchQueue.main.async { [card] in
                    if card.isDragging { card.endDrag(velocity: 0) }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { card.headerHeight = $0 }
            content
                .opacity(contentOpacity)
                .accessibilityHidden(card.draggable && card.detent == .collapsed && !card.isDragging)
        }
        // Down to the bottom of the screen, under the tab bar: as tall as what's
        // left, never taller than the screen it's in.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if card.draggable {
                UnevenRoundedRectangle(topLeadingRadius: CardLayout.cornerRadius, topTrailingRadius: CardLayout.cornerRadius, style: .continuous)
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.12), radius: 10, y: -1)
            } else {
                Color(.systemGroupedBackground)
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: card.draggable ? CardLayout.cornerRadius : 0,
                                          topTrailingRadius: card.draggable ? CardLayout.cornerRadius : 0, style: .continuous))
        .padding(.top, top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mapCard")
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($headerDragging) { _, dragging, _ in dragging = true }
            .onChanged { card.drag(translation: $0.translation.height) }
            .onEnded { card.endDrag(velocity: $0.velocity.height) }
    }

    /// The list fades out over the last stretch before collapsed, so the
    /// collapsed card is only its grabber and search field.
    private var contentOpacity: Double {
        guard card.draggable else { return 1 }
        return min(max((card.layout.collapsed - card.top) / 48, 0), 1)
    }
}

/// The grabber at the top of the card. For VoiceOver it is a button that
/// resizes the card, with Expand and Collapse actions.
private struct CardGrabber: View {
    let card: MapCardModel

    var body: some View {
        Capsule()
            .fill(Color(.tertiaryLabel))
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .frame(height: 20)
            .contentShape(Rectangle())
            .onTapGesture { card.cycle() }
            .accessibilityElement()
            .accessibilityLabel("Resize card")
            .accessibilityValue(card.detent.spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { announce(card.cycle()) }
            .accessibilityActions {
                if card.detent < .expanded {
                    Button("Expand") { resize(to: card.detent.larger) }
                }
                if card.detent > .collapsed {
                    Button("Collapse") { resize(to: card.detent.smaller) }
                }
            }
            .accessibilityIdentifier("cardGrabber")
    }

    private func resize(to detent: CardDetent) {
        card.move(to: detent)
        announce(detent)
    }

    /// VoiceOver doesn't read the value again after an action, so it's said.
    private func announce(_ detent: CardDetent) {
        AccessibilityNotification.Announcement(detent.spoken).post()
    }
}

/// Hands vertical drags on the card's list to the card, as in Apple Maps:
/// below expanded every drag moves the card and the list stays put; at
/// expanded the list scrolls, and a drag down with the list at its top moves
/// the card instead of bouncing the list. A drag that brings the card up to
/// expanded goes on scrolling the list.
///
/// It works on the List's own UIScrollView: a pan recognizer of its own that
/// runs alongside the scroll view's, and a hold on the content offset while
/// the card moves.
@MainActor
final class CardScrollHandoff: NSObject, UIGestureRecognizerDelegate {
    private weak var card: MapCardModel?
    private weak var scrollView: UIScrollView?
    private var pan: UIPanGestureRecognizer?
    private var offsetObservation: NSKeyValueObservation?
    /// True while this drag moves the card rather than the list.
    private var moving = false
    /// The card's top as the finger has moved it, before the rubber band.
    private var unresistedTop: CGFloat = 0
    /// Where the list stays while the card moves.
    private var heldOffset: CGFloat = 0
    private var lastTranslation: CGFloat = 0

    init(card: MapCardModel) {
        self.card = card
    }

    func attach(to scrollView: UIScrollView) {
        guard scrollView !== self.scrollView else { return }
        detach()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
        pan.delegate = self
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        scrollView.addGestureRecognizer(pan)
        offsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
            MainActor.assumeIsolated { self?.holdOffset(scrollView) }
        }
        self.scrollView = scrollView
        self.pan = pan
    }

    func detach() {
        offsetObservation?.invalidate()
        offsetObservation = nil
        if let pan { pan.view?.removeGestureRecognizer(pan) }
        pan = nil
        scrollView = nil
        moving = false
    }

    private func topOffset(_ scrollView: UIScrollView) -> CGFloat {
        -scrollView.adjustedContentInset.top
    }

    /// While the card moves, the list stays where it was.
    private func holdOffset(_ scrollView: UIScrollView) {
        guard moving, scrollView.contentOffset.y != heldOffset else { return }
        scrollView.contentOffset.y = heldOffset
    }

    @objc private func handle(_ pan: UIPanGestureRecognizer) {
        guard let scrollView, let card else { return }
        let translation = pan.translation(in: pan.view?.window).y
        switch pan.state {
        case .began:
            lastTranslation = translation
            moving = false
        case .changed:
            let delta = translation - lastTranslation
            lastTranslation = translation
            guard delta != 0 else { return }
            if !moving {
                let top = topOffset(scrollView)
                let atTop = scrollView.contentOffset.y <= top + 0.5
                let cardAtTop = card.drawnTop() <= card.layout.expanded + 0.5
                guard !cardAtTop || (atTop && delta > 0) else { return }
                moving = true
                // Where the card is now: picked up, or held at the top while the list scrolled.
                unresistedTop = card.dragTop ?? card.pickUp()
                heldOffset = cardAtTop ? top : max(top, scrollView.contentOffset.y)
                holdOffset(scrollView)
            }
            // Up to expanded, then the rest of the drag scrolls the list.
            unresistedTop = max(card.layout.expanded, unresistedTop + delta)
            card.drag(toUnresisted: unresistedTop)
            if unresistedTop <= card.layout.expanded && delta < 0 {
                moving = false
            }
        case .ended, .cancelled, .failed:
            guard card.isDragging else { moving = false; return }
            let velocity = pan.velocity(in: pan.view?.window).y
            let wasMoving = moving
            moving = false
            card.endDrag(velocity: pan.state == .ended ? velocity : 0)
            // The scroll view starts coasting after this; stop it where the card took over.
            if wasMoving {
                let held = heldOffset
                DispatchQueue.main.async { [weak scrollView] in
                    guard let scrollView, scrollView.contentOffset.y != held else { return }
                    scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: held), animated: false)
                }
            }
        default:
            break
        }
    }

    // MARK: UIGestureRecognizerDelegate

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard card?.draggable == true, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        // Sideways swipes are the rows' swipe actions.
        let velocity = pan.velocity(in: pan.view)
        return abs(velocity.y) > abs(velocity.x)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

/// Finds the UIScrollView behind a SwiftUI List: put it in the List's
/// background, where it gets the List's frame, and it looks among nearby
/// views for the scroll view with the same frame.
struct ScrollViewFinder: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.found = found
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: FinderView, context: Context) {
        view.found = found
        view.search()
    }

    final class FinderView: UIView {
        var found: ((UIScrollView) -> Void)?
        private weak var match: UIScrollView?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            search()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            search()
        }

        func search() {
            guard let window, bounds.height > 0 else { return }
            if let match, match.window === window { return }
            let frame = convert(bounds, to: window)
            var ancestor = superview
            for _ in 0..<8 {
                guard let view = ancestor else { break }
                if let scrollView = Self.scrollView(in: view, matching: frame, window: window, depth: 6) {
                    match = scrollView
                    found?(scrollView)
                    return
                }
                ancestor = view.superview
            }
        }

        private static func scrollView(in view: UIView, matching frame: CGRect, window: UIWindow, depth: Int) -> UIScrollView? {
            for subview in view.subviews where !(subview is FinderView) {
                if let scrollView = subview as? UIScrollView {
                    let other = scrollView.convert(scrollView.bounds, to: window)
                    if abs(other.minY - frame.minY) < 1, abs(other.height - frame.height) < 1, abs(other.width - frame.width) < 1 {
                        return scrollView
                    }
                    continue   // never inside another scroll view
                }
                if depth > 0, let found = scrollView(in: subview, matching: frame, window: window, depth: depth - 1) {
                    return found
                }
            }
            return nil
        }
    }
}

extension View {
    /// The floating look of map controls: Liquid Glass on iOS 26, a material before.
    @ViewBuilder
    func floatingControlBackground(cornerRadius: CGFloat) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius))
        } else {
            background(.regularMaterial, in: RoundedRectangle(cornerRadius))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        }
    }
}
