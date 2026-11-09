import Foundation
import XCTest
@testable import BroccoliApp

final class SettingsPresentationTests: XCTestCase {
    func testAutomaticHomeCurrencyShowsTheRegionalChoice() {
        XCTAssertEqual(
            CalculatorSettingsPresentation.automaticHomeTitle(locale: Locale(identifier: "en_US")),
            "Automatic (USD)"
        )
        XCTAssertEqual(
            CalculatorSettingsPresentation.automaticHomeTitle(locale: Locale(identifier: "en_IN")),
            "Automatic (INR)"
        )
    }

    func testAutomaticExtraCurrencyFollowsTheEffectiveHomeCurrency() {
        let regional = CalculatorPreferences()
        XCTAssertEqual(
            CalculatorSettingsPresentation.automaticExtraTitle(
                preferences: regional, locale: Locale(identifier: "en_US")
            ),
            "Automatic (EUR)"
        )
        XCTAssertEqual(
            CalculatorSettingsPresentation.automaticExtraTitle(
                preferences: regional, locale: Locale(identifier: "en_IN")
            ),
            "Automatic (USD)"
        )

        let explicit = CalculatorPreferences(homeCurrencyCode: "USD")
        XCTAssertEqual(
            CalculatorSettingsPresentation.automaticExtraTitle(
                preferences: explicit, locale: Locale(identifier: "en_IN")
            ),
            "Automatic (EUR)",
            "An explicit home preference must take precedence over the regional currency"
        )
    }

    func testBothCurrencyPickersRetainSavedCodesOutsideTheCommonChoices() {
        let preferences = CalculatorPreferences(homeCurrencyCode: "CHF", secondaryCurrencyCode: "SEK")
        let choices = CalculatorSettingsPresentation.currencyChoices(for: preferences)
        XCTAssertTrue(choices.contains("CHF"))
        XCTAssertTrue(choices.contains("SEK"))
        XCTAssertTrue(choices.contains("CAD"))
        XCTAssertTrue(choices.contains("AUD"))
        XCTAssertEqual(Set(choices).count, choices.count)
        XCTAssertFalse(choices.contains(""), "Automatic is a separate choice")

        let duplicate = CalculatorPreferences(homeCurrencyCode: "CHF", secondaryCurrencyCode: "CHF")
        XCTAssertEqual(
            CalculatorSettingsPresentation.currencyChoices(for: duplicate).filter { $0 == "CHF" }.count,
            1
        )
    }

    func testScopeExplanationDistinguishesBroadAndRestrictedSearch() {
        let broad = FileSearchSettingsPresentation.scopeDescription(.allLocations)
        let restricted = FileSearchSettingsPresentation.scopeDescription(.selectedFolders)
        XCTAssertTrue(broad.contains("home folder"))
        XCTAssertTrue(broad.contains("mounted volumes"))
        XCTAssertFalse(broad.contains("only"))
        XCTAssertTrue(restricted.contains("only"))
        XCTAssertTrue(restricted.contains("folders listed below"))
    }

    func testMissingFolderRecoveryIsNotAnnouncedAsAnAccessGrant() {
        let path = "/Users/example/Documents"
        let missing = FileSearchAccessIssue(path: path, reason: .unavailable)
        let denied = FileSearchAccessIssue(path: path, reason: .accessRequired)
        XCTAssertEqual(
            FileSearchSettingsPresentation.recoveryLabel(for: missing, path: path),
            "Locate \(path)"
        )
        XCTAssertEqual(
            FileSearchSettingsPresentation.recoveryLabel(for: denied, path: path),
            "Allow access to \(path)"
        )
    }
}
