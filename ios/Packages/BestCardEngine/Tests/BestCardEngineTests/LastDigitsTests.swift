import Foundation
import Testing
@testable import BestCardEngine

/// The extension's verdict on each card ending, dumped by
/// ios/scripts/parity/last-digits.test.ts (run ios/scripts/ts-parity.sh).
/// Every input is made up.
struct LastDigitsFile: Decodable, Sendable {
    struct Case: Decodable, Sendable, CustomTestStringConvertible {
        /// What the extension's card editor does with this input at Save.
        struct Editor: Decodable, Sendable {
            var digits: String?
            var error: String?
        }
        var input: String
        var valid: Bool
        var editor: Editor
        var testDescription: String {
            input.unicodeScalars.map { $0.isASCII && $0.value >= 0x20 ? String($0) : "\\u{\(String($0.value, radix: 16))}" }.joined()
        }
    }
    var cases: [Case]

    /// Text that may hold a card number: the extension's looksLikeCardNumber
    /// and redactCardNumbers answers.
    struct CardNumberCase: Decodable, Sendable, CustomTestStringConvertible {
        var input: String
        var flagged: Bool
        var redacted: String
        var testDescription: String {
            input.unicodeScalars.map { $0.isASCII && $0.value >= 0x20 ? String($0) : "\\u{\(String($0.value, radix: 16))}" }.joined()
        }
    }
    var cardNumbers: [CardNumberCase]

    static let shared: LastDigitsFile = {
        let url = Bundle.module.url(forResource: "ts_last_digits", withExtension: "json")!
        return try! JSONDecoder().decode(LastDigitsFile.self, from: Data(contentsOf: url))
    }()
}

@Suite("Card endings agree with the extension")
struct LastDigitsTests {
    @Test("dump is present and covers both answers")
    func dumpLooksRight() {
        let cases = LastDigitsFile.shared.cases
        #expect(cases.count >= 10)
        #expect(cases.contains { $0.valid } && cases.contains { !$0.valid })
    }

    @Test("card-number check and redaction give the extension's answers", arguments: LastDigitsFile.shared.cardNumbers)
    func sameCardNumberVerdict(_ c: LastDigitsFile.CardNumberCase) {
        #expect(CardsValidator.containsCardNumber(c.input) == c.flagged)
        #expect(CardsValidator.redactCardNumbers(c.input) == c.redacted)
    }

    @Test("validator gives the extension's answer", arguments: LastDigitsFile.shared.cases)
    func sameVerdict(_ c: LastDigitsFile.Case) {
        #expect(CardsValidator.isValidLastDigits(c.input) == c.valid)
    }

    @Test("card editor gives the extension's answer, word for word", arguments: LastDigitsFile.shared.cases)
    func sameEditorAnswer(_ c: LastDigitsFile.Case) {
        let expected: CardsValidator.LastDigitsInput =
            if let digits = c.editor.digits { .digits(digits) }
            else if let error = c.editor.error { .invalid(error) }
            else { .empty }
        #expect(CardsValidator.checkLastDigitsInput(c.input) == expected)
    }

    @Test("whatever the card editor stores passes the validator", arguments: LastDigitsFile.shared.cases)
    func editorOutputIsValid(_ c: LastDigitsFile.Case) {
        if case .digits(let kept) = CardsValidator.checkLastDigitsInput(c.input) {
            #expect(CardsValidator.isValidLastDigits(kept))
        }
    }

    /// Digits here are made up.
    @Test func editorRefusesInsteadOfTrimming() {
        #expect(CardsValidator.checkLastDigitsInput("1234") == .digits("1234"))
        #expect(CardsValidator.checkLastDigitsInput(" 12345\n") == .digits("12345"))
        #expect(CardsValidator.checkLastDigitsInput("") == .empty)
        #expect(CardsValidator.checkLastDigitsInput("  ") == .empty)
        // A pasted card number used to be stored as its first 5 digits.
        #expect(CardsValidator.checkLastDigitsInput("0000 1111 2222 3333") == .invalid(CardsValidator.lastDigitsTooLong))
        #expect(CardsValidator.checkLastDigitsInput("Visa ending in 1234 exp 12/27") == .invalid(CardsValidator.lastDigitsTooLong))
        #expect(CardsValidator.checkLastDigitsInput("123456") == .invalid(CardsValidator.lastDigitsTooLong))
        // Other scripts' digits used to vanish, and Save stored no ending at all.
        #expect(CardsValidator.checkLastDigitsInput("\u{663}\u{664}\u{665}\u{666}") == .invalid(CardsValidator.lastDigitsBad))
        #expect(CardsValidator.checkLastDigitsInput("\u{FF11}\u{FF12}\u{FF13}\u{FF14}") == .invalid(CardsValidator.lastDigitsBad))
        #expect(CardsValidator.checkLastDigitsInput("1234\u{FE0F}") == .invalid(CardsValidator.lastDigitsBad))
        #expect(CardsValidator.checkLastDigitsInput("12 34") == .invalid(CardsValidator.lastDigitsBad))
    }
}
