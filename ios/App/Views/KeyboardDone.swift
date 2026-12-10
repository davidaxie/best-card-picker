import SwiftUI
import UIKit

extension View {
    /// A Done button above the keyboard, and swiping the form down puts the
    /// keyboard away too. The number and decimal pads have no return key, so
    /// without these the keyboard can't be dismissed.
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
                .accessibilityIdentifier("keyboardDone")
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
