import SwiftUI

struct CalculatorSettingsPane: View {
    @ObservedObject var preferences: AppPreferences
    var currencyRates: CurrencyRateService? = nil

    var body: some View {
        calculator
    }

    private var calculator: some View {
        Group {
            NativeSettingsCard {
                NativeSettingsRow(symbol: "function", title: "Enable Calculator", subtitle: "Detect expressions automatically while searching") {
                    Toggle("", isOn: Binding(
                        get: { preferences.calculator.enabled },
                        set: { var value = preferences.calculator; value.enabled = $0; preferences.calculator = value }
                    ))
                    .labelsHidden()
                    .settingsToggleAccessibility("Enable Calculator", isOn: preferences.calculator.enabled)
                }
                NativeSettingsRow(title: "Significant Digits", subtitle: "Maximum precision used to format answers") {
                    Picker("Significant Digits", selection: calculatorBinding(\.significantDigits)) {
                        Text("6").tag(6)
                        Text("9").tag(9)
                        Text("12").tag(12)
                    }
                    .labelsHidden()
                    .frame(width: 92)
                }
                .disabled(!preferences.calculator.enabled)
                NativeSettingsRow(title: "Grouping Separators", subtitle: "Format large results using your regional settings") {
                    Toggle("", isOn: calculatorBinding(\.usesGroupingSeparator))
                        .labelsHidden()
                        .settingsToggleAccessibility(
                            "Use Grouping Separators",
                            isOn: preferences.calculator.usesGroupingSeparator
                        )
                }
                .disabled(!preferences.calculator.enabled)
                NativeSettingsRow(title: "Tax or Tip Rate", subtitle: "Used for “400 + vat” and “400 + tip”") {
                    Picker("Tax or Tip Rate", selection: calculatorBinding(\.taxPercent)) {
                        Text("Off").tag(0.0)
                        Text("5%").tag(5.0)
                        Text("10%").tag(10.0)
                        Text("12%").tag(12.0)
                        Text("18%").tag(18.0)
                        Text("20%").tag(20.0)
                    }
                    .labelsHidden()
                    .frame(width: 92)
                }
                .disabled(!preferences.calculator.enabled)
                NativeSettingsRow(title: "Gallon", subtitle: "Automatic uses imperial gallons in the UK and Ireland") {
                    Picker("Gallon", selection: calculatorBinding(\.gallonChoice)) {
                        Text("Automatic").tag("")
                        Text("US").tag("us")
                        Text("Imperial").tag("imperial")
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
                .disabled(!preferences.calculator.enabled)
                NativeSettingsRow(title: "Pixels per Inch", subtitle: "Used when converting inches and points to pixels") {
                    Picker("Pixels per Inch", selection: calculatorBinding(\.pixelsPerInch)) {
                        Text("72").tag(72.0)
                        Text("96").tag(96.0)
                        Text("144").tag(144.0)
                    }
                    .labelsHidden()
                    .frame(width: 92)
                }
                .disabled(!preferences.calculator.enabled)
                NativeSettingsRow(title: "Base Font Size", subtitle: "Used when converting pixels to em and rem") {
                    Picker("Base Font Size", selection: calculatorBinding(\.baseFontPixels)) {
                        Text("14px").tag(14.0)
                        Text("16px").tag(16.0)
                        Text("18px").tag(18.0)
                    }
                    .labelsHidden()
                    .frame(width: 92)
                }
                .disabled(!preferences.calculator.enabled)
                NativeSettingsRow(
                    title: "Natural Phrasing",
                    subtitle: "Interpret unfamiliar wording. \(CalculatorIntentInterpreter.availabilityLabel())."
                ) {
                    Toggle("", isOn: calculatorBinding(\.naturalPhrasingEnabled))
                        .labelsHidden()
                        .settingsToggleAccessibility(
                            "Natural Phrasing",
                            isOn: preferences.calculator.naturalPhrasingEnabled
                        )
                }
                .disabled(!preferences.calculator.enabled || !CalculatorIntentInterpreter.isAvailable)
            }
            NativeSettingsCard("Currency") {
                NativeSettingsRow(title: "Currency Rates", subtitle: "Download a dated rate table for currency conversions") {
                    Toggle("", isOn: calculatorBinding(\.onlineRatesEnabled))
                        .labelsHidden()
                        .settingsToggleAccessibility(
                            "Download Currency Rates",
                            isOn: preferences.calculator.onlineRatesEnabled
                        )
                }
                .disabled(!preferences.calculator.enabled)
                NativeSettingsRow(title: "Home Currency", subtitle: "Used when an amount has no target currency") {
                    Picker("Home Currency", selection: calculatorBinding(\.homeCurrencyCode)) {
                        Text(CalculatorSettingsPresentation.automaticHomeTitle(locale: .current)).tag("")
                        ForEach(CalculatorSettingsPresentation.currencyChoices(for: preferences.calculator), id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 172)
                }
                .disabled(!currencyControlsAvailable)
                NativeSettingsRow(title: "Extra Currency", subtitle: "Shown when the amount is already in your home currency") {
                    Picker("Extra Currency", selection: calculatorBinding(\.secondaryCurrencyCode)) {
                        Text(CalculatorSettingsPresentation.automaticExtraTitle(preferences: preferences.calculator, locale: .current)).tag("")
                        ForEach(CalculatorSettingsPresentation.currencyChoices(for: preferences.calculator), id: \.self) { code in
                            Text(code).tag(code)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 172)
                }
                .disabled(!currencyControlsAvailable)
                if !preferences.calculator.onlineRatesEnabled {
                    NativeSettingsRow(title: "Currency Conversion Is Off", subtitle: "Turn on Currency Rates to use your saved currency choices.")
                } else if let currencyRates, preferences.calculator.enabled {
                    CurrencyRatesSettingsStatusRow(rates: currencyRates)
                        .id("Currency Rate Status")
                }
            }
            NativeSettingsCard("Supported") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Self.capabilityColumns.indices, id: \.self) { column in
                            capabilityGrid(Self.capabilityColumns[column])
                        }
                    }
                    ExamplePill("10 km in mi", detail: "6.21371 mi")
                }
                .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
                .padding(.vertical, SettingsShellLayout.rowVerticalPadding)
            }
            .id("Supported")
        }
    }

    struct Capability: Identifiable {
        let title: String
        let symbol: String
        var id: String { title }
    }

    static let capabilityColumns: [[Capability]] = [
        [
            Capability(title: "Arithmetic", symbol: "plus.forwardslash.minus"),
            Capability(title: "Length & Area", symbol: "ruler"),
            Capability(title: "Temperature & Time", symbol: "thermometer.medium"),
            Capability(title: "Data Size", symbol: "externaldrive"),
            Capability(title: "Dates & Time Zones", symbol: "clock"),
        ],
        [
            Capability(title: "Scientific Functions", symbol: "function"),
            Capability(title: "Volume & Mass", symbol: "cube"),
            Capability(title: "Speed & Angle", symbol: "speedometer"),
            Capability(title: "Percentages", symbol: "percent"),
            Capability(title: "Currency", symbol: "coloncurrencysign"),
        ],
    ]

    /// The widest capability symbol at the shared row size. Every symbol starts at the
    /// leading edge of this column, so the icons share one line and every title still
    /// starts on one line.
    static let capabilitySymbolColumn: CGFloat = 20
    static let capabilitySymbolGap: CGFloat = 8
    static let capabilitySymbolPointSize: CGFloat = 12

    private func capabilityGrid(_ capabilities: [Capability]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(capabilities) { capability in
                HStack(spacing: Self.capabilitySymbolGap) {
                    Image(systemName: capability.symbol)
                        .frame(width: Self.capabilitySymbolColumn, alignment: .leading)
                        .accessibilityHidden(true)
                    Text(capability.title)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            }
        }
        .font(.system(size: Self.capabilitySymbolPointSize))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var currencyControlsAvailable: Bool {
        preferences.calculator.enabled && preferences.calculator.onlineRatesEnabled
    }

    private func calculatorBinding<Value>(_ keyPath: WritableKeyPath<CalculatorPreferences, Value>) -> Binding<Value> {
        Binding(get: { preferences.calculator[keyPath: keyPath] }) { newValue in
            var value = preferences.calculator
            value[keyPath: keyPath] = newValue
            value.sanitize()
            preferences.calculator = value
        }
    }

}


/// Display the resolved automatic choice without changing the stored preference.
enum CalculatorSettingsPresentation {
    static let supportedCurrencyCodes = ["USD", "EUR", "GBP", "INR", "JPY", "CAD", "AUD"]

    static func currencyChoices(for preferences: CalculatorPreferences) -> [String] {
        var choices = supportedCurrencyCodes
        for code in [preferences.homeCurrencyCode, preferences.secondaryCurrencyCode]
            where !code.isEmpty && !choices.contains(code) {
            choices.append(code)
        }
        return choices
    }

    static func automaticHomeTitle(locale: Locale) -> String {
        locale.currency.map { "Automatic (\($0.identifier))" } ?? "Automatic (Region)"
    }

    static func automaticExtraTitle(preferences: CalculatorPreferences, locale: Locale) -> String {
        let home = preferences.homeCurrencyCode.isEmpty
            ? locale.currency?.identifier
            : preferences.homeCurrencyCode
        return "Automatic (\(home == "USD" ? "EUR" : "USD"))"
    }
}

private struct CurrencyRatesSettingsStatusRow: View {
    @ObservedObject var rates: CurrencyRateService

    var body: some View {
        NativeSettingsRow(title: rates.statusTitle, subtitle: rates.statusDetail) {
            Button(rates.isRefreshing ? "Refreshing…" : "Refresh") {
                rates.refreshIfNeeded(force: true)
            }
            .disabled(rates.isRefreshing)
            .accessibilityLabel("Refresh Currency Rates")
        }
    }
}
