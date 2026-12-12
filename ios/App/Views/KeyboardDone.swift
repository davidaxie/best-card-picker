import SwiftUI
import UIKit

extension View {
    /// A Done bar just above the keyboard while it is up, and swiping the form
    /// down puts the keyboard away too. The number and decimal pads have no
    /// return key, so without these the keyboard can't be dismissed.
    ///
    /// The app draws the bar itself: SwiftUI's
    /// `ToolbarItemGroup(placement: .keyboard)` showed nothing on iOS 27, in
    /// sheets and in the tab view alike (checked on the simulator).
    func keyboardDoneButton() -> some View {
        modifier(KeyboardDoneBar())
    }
}

private struct KeyboardDoneBar: ViewModifier {
    @State private var keyboardUp = false

    /// The keyboard's own duration, about 0.25 seconds.
    static func animation(_ note: Notification) -> Animation {
        let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        return .smooth(duration: max(duration, 0.1))
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if keyboardUp {
                    VStack(spacing: 0) {
                        Divider()
                        HStack {
                            Spacer()
                            // An icon, so it isn't a second "Done" beside the sheet's own.
                            Button {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            } label: {
                                Label("Hide Keyboard", systemImage: "keyboard.chevron.compact.down")
                                    .labelStyle(.iconOnly)
                                    .frame(minWidth: 44, minHeight: 32)
                            }
                            .accessibilityIdentifier("keyboardDone")
                        }
                        .padding(.horizontal, Design.Space.s)
                        .padding(.vertical, Design.Space.xs)
                    }
                    .background(.bar)
                    .transition(.opacity)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            // In step with the keyboard, so the bar rides in on top of it
            // instead of appearing in mid-air before the keyboard arrives.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
                withAnimation(Self.animation(note)) { keyboardUp = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { note in
                withAnimation(Self.animation(note)) { keyboardUp = false }
            }
    }
}
