import Foundation
import Testing
@testable import BestCardEngine

/// The extension's verdict on each card ending, dumped by
/// ios/scripts/parity/last-digits.test.ts (run ios/scripts/ts-parity.sh).
/// Every input is made up.
struct LastDigitsFile: Decodable, Sendable {
    struct Case: Decodable, Sendable, CustomTestStringConvertible {
        var input: String
        var valid: Bool
        var testDescription: String {
            input.unicodeScalars.map { $0.isASCII && $0.value >= 0x20 ? String($0) : "\\u{\(String($0.value, radix: 16))}" }.joined()
        }
    }
    var cases: [Case]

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

    @Test("validator gives the extension's answer", arguments: LastDigitsFile.shared.cases)
    func sameVerdict(_ c: LastDigitsFile.Case) {
        #expect(CardsValidator.isValidLastDigits(c.input) == c.valid)
    }

    @Test("whatever the card editor stores passes the validator", arguments: LastDigitsFile.shared.cases)
    func editorOutputIsValidOrEmpty(_ c: LastDigitsFile.Case) {
        if let kept = CardsValidator.cleanLastDigits(c.input), kept.utf8.count >= 4 {
            #expect(CardsValidator.isValidLastDigits(kept))
        }
    }

    @Test func editorKeepsAsciiDigitsOnly() {
        #expect(CardsValidator.cleanLastDigits("1234") == "1234")
        #expect(CardsValidator.cleanLastDigits("12345") == "12345")
        #expect(CardsValidator.cleanLastDigits("123456") == "12345")
        #expect(CardsValidator.cleanLastDigits("12 34") == "1234")
        #expect(CardsValidator.cleanLastDigits("1234\u{0301}") == "1234")
        #expect(CardsValidator.cleanLastDigits("1234\u{FE0F}") == "1234")
        #expect(CardsValidator.cleanLastDigits("1\u{20E3}234") == "1234")
        #expect(CardsValidator.cleanLastDigits("١٢٣٤") == nil)
        #expect(CardsValidator.cleanLastDigits("１２３４") == nil)
        #expect(CardsValidator.cleanLastDigits("") == nil)
    }
}
