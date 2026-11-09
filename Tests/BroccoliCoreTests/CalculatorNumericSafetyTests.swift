import Foundation
import XCTest
@testable import BroccoliCore

/// Pure engine checks. Keep these away from AppKit, app presentation, and the pasteboard.
final class CalculatorNumericSafetyTests: XCTestCase {
    private let calculator = CalculatorEngine()
    private let locale = Locale(identifier: "en_US_POSIX")

    func testEveryGrowingNumericPrefixRemainsANumberBeingTyped() {
        var query = "1"
        // Cross the ten-digit epoch heuristic, Int.max, and Double's finite range.
        for zeros in 0...400 {
            XCTAssertEqual(calculator.classify(query, context: context), .notExpression,
                           "A bare number with \(zeros) zeros must not become a date or calculation")
            query.append("0")
        }
        for query in ["1000000000", "9999999999", "-1000000000", "1000000000.5", "1,000,000,000"] {
            XCTAssertEqual(calculator.classify(query, context: context), .notExpression, query)
        }
    }

    func testAnExplicitNumericExpressionDoesNotBecomeAUnixDate() throws {
        for query in ["= 1000000000", "1000000000=", "= -1000000000", "= +1000000000", "+1000000000"] {
            let value = try value(query)
            XCTAssertEqual(abs(try XCTUnwrap(Double(value.copyText))), 1_000_000_000, query)
            XCTAssertFalse(value.context?.contains("Unix") == true, query)
        }
    }

    func testFiniteArithmeticBeyondIntegerRangeStillCalculates() throws {
        for (query, expected) in [
            ("100000000000000000000 + 1", 1e20),
            ("-100000000000000000000 - 1", -1e20),
            ("10^20", 1e20),
            ("-(10^20)", -1e20),
            ("10^100", 1e100),
            ("-(10^100)", -1e100),
            ("10^308", 1e308),
            ("-(10^308)", -1e308),
        ] {
            let result = try value(query)
            let number = try XCTUnwrap(Double(result.copyText), result.copyText)
            XCTAssertTrue(number.isFinite, query)
            XCTAssertEqual(number / expected, 1, accuracy: 0.000_000_001, query)
        }
    }

    func testNonfiniteArithmeticAndOverflowingNumericTokensProduceNoAnswer() {
        let beyondDouble = "1" + String(repeating: "0", count: 400)
        for query in [
            "10^309", "-(10^309)", "10^308 * 10", "(-10)^309",
            "1 / 0", "sqrt(-1)", "= \(beyondDouble)",
            "\(beyondDouble) + 1", "-\(beyondDouble) - 1",
        ] {
            assertNoAnswer(query)
        }
    }

    func testUnixConversionRequiresAnExplicitKeywordAndUsesTheContextTimeZone() throws {
        for keyword in ["unix", "timestamp"] {
            XCTAssertEqual(try value("\(keyword) 1000000000").copyText, "Sep 9, 2001")
            XCTAssertEqual(try value("\(keyword) +1000000000").copyText, "Sep 9, 2001")
            XCTAssertEqual(try value("\(keyword) 1000000000.5").copyText, "Sep 9, 2001")
            XCTAssertEqual(try value("\(keyword) 0").copyText, "Jan 1, 1970")
            XCTAssertEqual(try value("\(keyword) -1").copyText, "Dec 31, 1969")
        }
        var west = context
        west.timeZone = TimeZone(secondsFromGMT: -8 * 3600)!
        guard case .value(let localDate) = calculator.classify("unix 0", context: west) else {
            return XCTFail("Expected an explicit timestamp conversion")
        }
        XCTAssertEqual(localDate.copyText, "Dec 31, 1969")
    }

    func testIncompleteAndMalformedExplicitTimestampsAreClaimedSafely() {
        for keyword in ["unix", "timestamp"] {
            XCTAssertEqual(calculator.classify(keyword, context: context), .incomplete)
            for operand in ["NaN", "inf", "-inf", "yesterday", "1 + 2", "1 2", "1000000000 seconds"] {
                let query = "\(keyword) \(operand)"
                XCTAssertEqual(calculator.classify(query, context: context), .invalid, query)
            }
        }
    }

    func testExplicitTimestampBoundsRejectUnrepresentableDates() throws {
        for query in [
            "unix -62135596801", "unix 253402300800", "timestamp 100000000000000000000",
            "timestamp -100000000000000000000", "unix " + String(repeating: "9", count: 400),
        ] {
            XCTAssertEqual(calculator.classify(query, context: context), .invalid, query)
        }
        for query in ["unix -62135596800", "timestamp 253402300799"] {
            let result = try value(query)
            XCTAssertFalse(result.copyText.isEmpty, query)
        }
        var east = context
        east.timeZone = TimeZone(secondsFromGMT: 3600)!
        XCTAssertEqual(calculator.classify("unix 253402300799", context: east), .invalid,
                       "The local calendar date must also remain within supported years")
    }

    func testExtremeClockDurationAndCalendarInputsProduceNoAnswer() {
        let huge = "100000000000000000000"
        let nonfinite = "1" + String(repeating: "0", count: 400)
        for amount in [huge, "-" + huge, nonfinite] {
            for query in [
                "\(amount) pm UTC to IST", "time in \(amount) hours", "3:45pm + \(amount) hours",
                "3:45pm - \(amount) days", "\(amount) seconds", "\(amount) years",
                "\(amount) workdays from today", "monday in \(amount) weeks",
                "\(amount) days from today", "\(amount) months from today", "\(amount) years from today",
                "January \(amount)", "\(amount) January", "January 1 + \(amount) days",
                "\(amount) in bin", "\(amount) in hex",
            ] {
                assertNoAnswer(query)
            }
        }
        for query in [
            "4000000 days from today", "600000 weeks from today", "120000 months from today",
            "10000 years from today", "4000000 workdays from today", "monday in 600000 weeks",
            "January 1 + 4000000 days", "3:45pm + 4000000 days",
        ] {
            assertNoAnswer(query)
        }
    }

    func testOrdinaryTimeDateAndLargeBoundedWorkdayQueriesRemainUseful() throws {
        XCTAssertFalse(try value("time in 1 hour").copyText.isEmpty)
        XCTAssertEqual(try value("2 days from today").copyText, "Nov 4, 2026")
        XCTAssertEqual(try value("5 workdays from today").copyText, "Nov 9, 2026")
        XCTAssertEqual(try value("0 workdays from today").copyText, "Nov 2, 2026")

        // One million workdays is supported, but must not walk 1.4 million dates
        // while the user is typing. Whole-week arithmetic gives the same Monday.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = context.timeZone
        let expected = try XCTUnwrap(calendar.date(byAdding: .day, value: 1_400_000, to: context.now))
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = context.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        XCTAssertEqual(try value("1000000 workdays from today").copyText, formatter.string(from: expected))
    }

    func testIntegerFunctionsHandleSignedLimitsWithoutTrapping() throws {
        XCTAssertEqual(try value("gcd(-9223372036854775808, -1)").copyText, "1")
        XCTAssertEqual(try value("gcd(-9223372036854775808, 2)").copyText, "2")
        let magnitude = try value("gcd(-9223372036854775808, 0)")
        XCTAssertGreaterThan(try XCTUnwrap(Double(magnitude.copyText)), 0)
        for query in [
            "gcd(9223372036854775808, 2)", "gcd(100000000000000000000, 2)",
            "lcm(100000000000000000000, 2)", "9223372036854775808 in bin",
        ] {
            assertNoAnswer(query)
        }
        XCTAssertEqual(try value("gcd(48, 18)").copyText, "6")
        XCTAssertEqual(try value("255 in hex").copyText, "FF")
    }

    func testDurationFormatsTheNegativeIntegerLimitWithoutNegatingIt() throws {
        XCTAssertEqual(try value("-9223372036854775808 seconds").copyText,
                       "-2562047788015215 h 30 min 8 s")
    }

    func testNonfiniteFinanceResultsAreRejected() {
        let huge = "1" + String(repeating: "0", count: 308)
        for query in [
            "1000 at 1000% for 100000 years", "mortgage 400000 at 1000% for 100000 years",
            "\(huge) at 100% for 10 years", "mortgage \(huge) at 100% for 30 years",
        ] {
            assertNoAnswer(query)
        }
    }

    func testExpressionDepthIsBoundedWithoutRejectingLongFlatSums() throws {
        let depth = 600
        for query in [
            String(repeating: "(", count: depth) + "1" + String(repeating: ")", count: depth),
            String(repeating: "-", count: depth) + "1",
            String(repeating: "1^", count: depth) + "1",
        ] {
            assertNoAnswer("= " + query)
        }
        XCTAssertEqual(try value(Array(repeating: "1", count: 600).joined(separator: "+")).copyText, "600")
    }

    private var context: CalculatorContext {
        CalculatorContext(
            now: Date(timeIntervalSince1970: 1_793_620_800), // Monday, 2026-11-02 12:00 UTC
            timeZone: TimeZone(secondsFromGMT: 0)!, locale: locale
        )
    }

    private func value(_ query: String, file: StaticString = #filePath, line: UInt = #line) throws -> CalculatorResult {
        let evaluation = calculator.classify(query, context: context)
        guard case .value(let value) = evaluation else {
            XCTFail("Expected a value for \(query), received \(evaluation)", file: file, line: line)
            throw ExpectedValue.missing
        }
        return value
    }

    private func assertNoAnswer(_ query: String, file: StaticString = #filePath, line: UInt = #line) {
        let evaluation = calculator.classify(query, context: context)
        switch evaluation {
        case .value, .choices:
            XCTFail("Unsafe input must not produce an answer: \(query), received \(evaluation)", file: file, line: line)
        case .notExpression, .incomplete, .invalid, .hint, .unavailable:
            break
        }
    }

    private enum ExpectedValue: Error { case missing }
}
