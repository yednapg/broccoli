import Foundation
import XCTest
@testable import BroccoliCore

final class CalculatorRegressionTests: XCTestCase {
    private let engine = CalculatorEngine()
    private let locale = Locale(identifier: "en_US_POSIX")

    func testImplicitMultiplicationSharesExplicitPrecedence() {
        for (implicit, explicit) in [("2(3)^2", "2*(3)^2"), ("2pi^2", "2*pi^2"),
                                     ("2^3(4)", "2^3*4"), ("6/2(3)", "6/2*3")] {
            XCTAssertEqual(engine.evaluate(implicit, locale: locale), engine.evaluate(explicit, locale: locale), implicit)
        }
        for (query, answer) in [("2^3^2", "512"), ("-2^2", "-4"), ("(-2)^2", "4")] {
            XCTAssertEqual(engine.evaluate(query, locale: locale)?.copyText, answer)
        }
    }

    func testScientificNotationAndExactDecimals() {
        for (query, answer) in [("1e3", "1000"), ("1E+3", "1000"), ("1e-3", "0.001"),
                                ("1e20+1", "100000000000000000001"), ("1e3 m in km", "1")] {
            XCTAssertEqual(engine.evaluate(query, locale: locale)?.copyText, answer, query)
        }
        XCTAssertEqual(engine.evaluate("1,5e2", locale: Locale(identifier: "de_DE"))?.copyText, "150")
        XCTAssertNotNil(engine.evaluate("12px in em", locale: locale))
        XCTAssertNotNil(engine.evaluate("2e", locale: locale))
        XCTAssertEqual(engine.classify("1e+", locale: locale), .incomplete)
        for query in ["1e309", "1e-400", "1e3.4", "1e3e4"] {
            XCTAssertNil(engine.evaluate(query, locale: locale), query)
        }
    }

    func testNaturalPhrasesDoNotIgnoreTrailingTokens() {
        let valid = ["10% off 200", "add 10% to 200", "100 is what % of 200", "time in Tokyo",
                     "time in 5 minutes", "next monday", "2 workdays from today", "start of month",
                     "1000 at 7% for 3 years", "mortgage 400000 at 6.5% for 30 years"]
        for query in valid {
            guard case .value = engine.classify(query, locale: locale) else { XCTFail(query); continue }
            for tail in [" + 100", " garbage"] {
                XCTAssertEqual(engine.classify(query + tail, locale: locale), .invalid, query + tail)
            }
        }
    }

    func testZeroHasNoNegativeSign() {
        for query in ["0*(-1)", "0/(-1)", "(-1)*0", "sin(0)*(-1)"] {
            XCTAssertEqual(engine.evaluate(query, locale: locale)?.copyText, "0", query)
        }
        XCTAssertNotEqual(engine.evaluate("1e-12+0", locale: locale)?.copyText, "0")
    }
}
