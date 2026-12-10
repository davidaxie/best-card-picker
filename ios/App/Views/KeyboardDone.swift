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

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if keyboardUp {
                    VStack(spacing: 0) {
                        Divider()
                        HStack {
                            Spacer()
                            Button("Done") {
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                            }
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("keyboardDone")
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 10)
                    }
                    .background(.bar)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardUp = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardUp = false
            }
    }
}
