import Foundation
import XCTest
@testable import BroccoliCore

final class CalculatorPrecisionTests: XCTestCase {
    private let calculator = CalculatorEngine()
    private let locale = Locale(identifier: "en_US_POSIX")

    func testLargeSumsPreserveSmallAddendsInDisplayedAndCopiedAnswers() throws {
        for (query, expected) in [
            ("100000000000000000000 + 1", "100000000000000000001"),
            ("1000000000000000000000 + 103123323", "1000000000000103123323"),
            ("10000000000000000000000 + 103123323", "10000000000000103123323"),
            ("-100000000000000000000 - 1", "-100000000000000000001"),
            ("9007199254740993 - 9007199254740992", "1"),
            ("(100000000000000000000 + 103123323) - 100000000000000000000", "103123323"),
            ("calculate 100000000000000000000 + 1", "100000000000000000001"),
        ] {
            let result = try XCTUnwrap(calculator.evaluate(query, locale: locale), query)
            XCTAssertEqual(result.displayText, expected, query)
            XCTAssertEqual(result.copyText, expected, query)
        }
    }

    func testPrecedenceProductsDivisionPowersAndDecimalCancellationKeepPrecision() {
        for (query, expected) in [
            ("123456789 * 123456789", "15241578750190521"),
            ("100000000000000000000 + 2 * 3", "100000000000000000006"),
            ("200000000000000000002 / 2", "100000000000000000001"),
            ("10^20 + 1", "100000000000000000001"),
            ("2^64 + 1", "18446744073709551617"),
            ("abs(-100000000000000000001)", "100000000000000000001"),
            ("100000000000000000000.1 - 100000000000000000000", "0.1"),
            ("0.1 + 0.2 - 0.3", "0"),
            ("100000000000000000001% * 100", "100000000000000000001"),
            ("1000000000000000M + 1", "1000000000000000000001"),
            ("0x20000000000001 + 1", "9007199254740994"),
        ] {
            XCTAssertEqual(calculator.evaluate(query, locale: locale)?.copyText, expected, query)
        }
    }

    func testExactIntegersKeepLocaleGroupingWithoutRoundingThroughDouble() {
        for (identifier, expected) in [
            ("en_US", "100,000,000,000,000,000,001"),
            ("de_DE", "100.000.000.000.000.000.001"),
            ("en_IN", "10,00,00,00,00,00,00,00,00,001"),
        ] {
            XCTAssertEqual(calculator.evaluate("100000000000000000000 + 1",
                locale: Locale(identifier: identifier), usesGroupingSeparator: true)?.copyText, expected)
        }
        XCTAssertEqual(calculator.evaluate("1.000.000.000.000.000.000,1 - 1.000.000.000.000.000.000",
            locale: Locale(identifier: "de_DE"))?.copyText, "0,1")
    }

    func testBeyondDecimalPrecisionDoesNotPresentSilentlyTruncatedIntegerAnswers() {
        let large = "1234567890123456789012345678901234567890123456789"
        for query in ["= " + large, large + " + 1", "10^50 + 1"] {
            XCTAssertEqual(calculator.classify(query, locale: locale), .invalid, query)
        }
    }

    func testExactIntegersUseLocalizedDigitsSignsAndGrouping() throws {
        for identifier in ["ar_EG", "fa_IR"] {
            let locale = Locale(identifier: identifier)
            for grouping in [false, true] {
                let formatter = NumberFormatter()
                formatter.locale = locale
                formatter.numberStyle = .decimal
                formatter.usesGroupingSeparator = grouping
                for (query, value) in [("2 + 2", 4), ("2 - 6", -4), ("12000 + 345", 12345)] {
                    let expected = try XCTUnwrap(formatter.string(from: NSNumber(value: value)))
                    let result = try XCTUnwrap(calculator.evaluate(query, locale: locale,
                        usesGroupingSeparator: grouping))
                    XCTAssertEqual(result.displayText, expected, "\(identifier) \(query)")
                    XCTAssertEqual(result.copyText, expected, "\(identifier) \(query)")
                }
            }
        }
        let query = "100000000000000000000 + 1"
        XCTAssertEqual(calculator.evaluate(query, locale: Locale(identifier: "ar_EG"))?.copyText,
                       "١" + String(repeating: "٠", count: 19) + "١")
        XCTAssertEqual(calculator.evaluate(query, locale: Locale(identifier: "ar_EG"),
            usesGroupingSeparator: true)?.copyText, "١٠٠٬٠٠٠٬٠٠٠٬٠٠٠٬٠٠٠٬٠٠٠٬٠٠١")
    }

    func testFractionalAnswersStillRespectDisplayPrecision() {
        XCTAssertEqual(calculator.evaluate("1000000 / 3", locale: locale,
            maximumSignificantDigits: 6, usesGroupingSeparator: true)?.copyText, "333,333")
        XCTAssertEqual(calculator.evaluate("1 / 3", locale: locale)?.copyText, "0.333333333333")
    }
}
