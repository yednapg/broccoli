import Foundation
import XCTest
@testable import BroccoliCore

final class CalculatorPhraseConsumptionTests: XCTestCase {
    private let engine = CalculatorEngine()
    private let context = CalculatorContext(
        now: Date(timeIntervalSince1970: 1_767_225_600),
        timeZone: TimeZone(secondsFromGMT: 0)!,
        locale: Locale(identifier: "en_US_POSIX")
    )

    func testDateArithmeticDefaultsToDaysOnlyWhenTheUnitIsAbsent() {
        for date in ["May 1", "1 May", "1 May 2026"] {
            XCTAssertEqual(engine.classify(date + " + 2", context: context),
                           engine.classify(date + " + 2 days", context: context), date)
            guard case .value = engine.classify(date + " + 2 days", context: context) else {
                XCTFail("Expected supported date arithmetic: " + date)
                continue
            }
            for tail in [" 3", " +", " -", " %", " ("] {
                XCTAssertEqual(engine.classify(date + " + 2" + tail, context: context),
                               .invalid, date + " + 2" + tail)
            }
        }
    }

    func testDateRangePhrasesConsumeBothCompleteDates() {
        for query in ["days until May 1", "days until 1 May 2026",
                      "days between May 1 and May 3",
                      "days between 1 May 2026 and 3 May 2026"] {
            guard case .value = engine.classify(query, context: context) else {
                XCTFail("Expected supported date phrase: " + query)
                continue
            }
            for tail in [" garbage", " + 100"] {
                XCTAssertEqual(engine.classify(query + tail, context: context), .invalid, query + tail)
            }
        }
    }
}
