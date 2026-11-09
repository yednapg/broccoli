import Foundation

public enum CalculatorGallonChoice: String, Sendable, Equatable {
    case automatic
    case us
    case imperial
}

public struct CalculatorContext: Sendable, Equatable {
    public var now: Date
    public var timeZone: TimeZone
    public var locale: Locale
    public var regionCode: String?
    public var maximumSignificantDigits: Int
    public var usesGroupingSeparator: Bool
    public var homeCurrencyCode: String?
    public var secondaryCurrencyCode: String?
    public var taxPercent: Double
    public var rates: CurrencyRateSnapshot?
    public var choiceMemory: [String: String]
    public var lastAnswer: Double?
    public var gallonChoice: CalculatorGallonChoice
    public var pixelsPerInch: Double
    public var baseFontPixels: Double

    public init(
        now: Date = Date(),
        timeZone: TimeZone = .current,
        locale: Locale = .current,
        regionCode: String? = nil,
        maximumSignificantDigits: Int = 12,
        usesGroupingSeparator: Bool = false,
        homeCurrencyCode: String? = nil,
        secondaryCurrencyCode: String? = nil,
        taxPercent: Double = 0,
        rates: CurrencyRateSnapshot? = nil,
        choiceMemory: [String: String] = [:],
        lastAnswer: Double? = nil,
        gallonChoice: CalculatorGallonChoice = .automatic,
        pixelsPerInch: Double = 72,
        baseFontPixels: Double = 16
    ) {
        self.now = now
        self.timeZone = timeZone
        self.locale = locale
        self.regionCode = regionCode ?? locale.region?.identifier
        self.maximumSignificantDigits = maximumSignificantDigits
        self.usesGroupingSeparator = usesGroupingSeparator
        self.homeCurrencyCode = homeCurrencyCode
        self.secondaryCurrencyCode = secondaryCurrencyCode
        self.taxPercent = taxPercent
        self.rates = rates
        self.choiceMemory = choiceMemory
        self.lastAnswer = lastAnswer
        self.gallonChoice = gallonChoice
        self.pixelsPerInch = pixelsPerInch
        self.baseFontPixels = baseFontPixels
    }
}

public struct CalculatorResult: Equatable, Sendable {
    public let displayText: String
    public let copyText: String
    public let context: String?
    public let patternKey: String?
    public let presentsInline: Bool

    public init(
        displayText: String,
        copyText: String,
        context: String? = nil,
        patternKey: String? = nil,
        presentsInline: Bool = true
    ) {
        self.displayText = displayText
        self.copyText = copyText
        self.context = context
        self.patternKey = patternKey
        self.presentsInline = presentsInline
    }
}

public enum CalculatorEvaluation: Equatable, Sendable {
    case value(CalculatorResult)
    case choices([CalculatorResult])
    case hint(String)
    case unavailable(String)
    case incomplete
    case invalid
    case notExpression
}

public struct CalculatorEngine: Sendable {
    public init() {}

    public func evaluate(
        _ rawQuery: String,
        locale: Locale = .current,
        maximumSignificantDigits: Int = 12,
        usesGroupingSeparator: Bool = false
    ) -> CalculatorResult? {
        guard case .value(let result) = classify(
            rawQuery,
            locale: locale,
            maximumSignificantDigits: maximumSignificantDigits,
            usesGroupingSeparator: usesGroupingSeparator
        ) else { return nil }
        return result
    }

    public func classify(
        _ rawQuery: String,
        locale: Locale = .current,
        maximumSignificantDigits: Int = 12,
        usesGroupingSeparator: Bool = false
    ) -> CalculatorEvaluation {
        classify(
            rawQuery,
            context: CalculatorContext(
                locale: locale,
                maximumSignificantDigits: maximumSignificantDigits,
                usesGroupingSeparator: usesGroupingSeparator
            )
        )
    }

    public func classify(_ rawQuery: String, context: CalculatorContext) -> CalculatorEvaluation {
        let raw = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return .notExpression }
        guard mightCalculate(raw) else { return .notExpression }
        guard let normalized = normalizeEquals(in: raw) else { return .invalid }
        let query = normalized.expression
        guard !query.isEmpty else {
            return normalized.explicitlyRequested ? .incomplete : .notExpression
        }
        if query.range(of: #"[0-9][eE][+-]$"#, options: .regularExpression) != nil { return .incomplete }
        var decimalLiterals: [Decimal?] = []
        var tokens = lex(query, locale: context.locale, decimalLiterals: &decimalLiterals)
        guard tokens.allSatisfy({ if case .num(let value) = $0 { return value.isFinite }; return true }) else {
            return !normalized.explicitlyRequested && query.allSatisfy(\.isNumber) ? .notExpression : .invalid
        }
        tokens = stripFiller(tokens)
        guard !tokens.isEmpty else {
            return normalized.explicitlyRequested ? .incomplete : .notExpression
        }

        if let result = timeQuery(tokens, context: context) { return result }
        if let result = dateQuery(tokens, context: context) { return result }
        if let result = financeQuery(tokens, context: context) { return result }
        if let result = currencyQuery(tokens, context: context) { return result }
        if let result = percentQuery(tokens, context: context) { return result }
        if let result = designQuery(tokens, context: context) { return result }
        if let result = baseQuery(tokens, context: context) { return result }
        if let result = unitQuery(tokens, context: context) { return result }
        if isBaseLiteral(query), tokens.count == 1, case .num(let value) = tokens[0] {
            let formatted = format(value, context: context)
            return .value(CalculatorResult(displayText: formatted, copyText: formatted, context: "decimal"))
        }

        let claimed = normalized.explicitlyRequested || isConfident(query, tokens: tokens)
        guard claimed else { return .notExpression }
        var parser = Parser(tokens: tokens, context: context, decimalLiterals: decimalLiterals)
        guard let value = try? parser.parse() else {
            return isIncomplete(query, tokens: tokens) ? .incomplete : .invalid
        }
        let formatted: String
        if let integer = value.exactInteger {
            formatted = FormatterBox.shared.integerString(integer, locale: context.locale,
                usesGroupingSeparator: context.usesGroupingSeparator)
        } else {
            formatted = format(value.approximate, context: context)
        }
        return .value(CalculatorResult(displayText: formatted, copyText: formatted, context: trigContext(for: query)))
    }

    // MARK: - Recognition

    private func timeQuery(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        if word(tokens, 0) == "time" {
            if word(tokens, 1) == "diff" || word(tokens, 1) == "difference" {
                guard let place = takePlace(tokens, from: 2, context: context) else { return .incomplete }
                guard place.next == tokens.count else { return .invalid }
                return timeDifference(place, context: context)
            }
            if word(tokens, 1) == "in", case .num(let amount) = token(tokens, 2), let unitWord = word(tokens, 3) {
                let seconds = durationSeconds(amount, unitWord: unitWord)
                guard let seconds else { return nil }
                guard let when = addingCalendarTimeInterval(seconds, to: context.now, calendar: context.calendar) else { return .invalid }
                let target = takePlace(tokens, from: 5, context: context)
                guard tokens.count == 4 || (word(tokens, 4) == "in" && target?.next == tokens.count) else { return .invalid }
                let zone = target.flatMap { TimeZone(identifier: $0.place.timeZoneIdentifier) } ?? context.timeZone
                let label = target?.place.label ?? "local time"
                return .value(clockResult(when, zone: zone, context: context, contextLine: "Time in \(plain(amount)) \(unitWord) · \(label)"))
            }
            if word(tokens, 1) == "in", let place = takePlace(tokens, from: 2, context: context) {
                guard place.next == tokens.count else { return .invalid }
                return renderPlaceTime(place, at: context.now, context: context, prefix: "Time in")
            }
            return .hint("Try “time in Tokyo” or “5 pm Germany to IST”.")
        }

        guard let clock = takeClock(tokens, from: 0) else { return nil }
        if let shifted = shiftClock(clock, tokens: tokens, context: context) { return shifted }
        guard let source = takePlace(tokens, from: clock.next, context: context) else { return nil }
        let connector = word(tokens, source.next)
        guard connector == "to" || connector == "in" || connector == "into" else { return nil }
        guard let target = takePlace(tokens, from: source.next + 1, context: context) else {
            return .incomplete
        }
        guard target.next == tokens.count else { return .invalid }
        return convertClock(clock, from: source, to: target, context: context)
    }

    private func dateQuery(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        if let keyword = word(tokens, 0), keyword == "unix" || keyword == "timestamp" {
            guard tokens.count > 1 else { return .incomplete }
            let value: Double
            if tokens.count == 2, case .num(let amount) = tokens[1] {
                value = amount
            } else if tokens.count == 3, case .num(let amount) = tokens[2],
                      tokens[1] == .minus || tokens[1] == .plus {
                value = tokens[1] == .minus ? -amount : amount
            } else {
                return .invalid
            }
            // Timestamp conversion needs an explicit keyword. A number still being
            // typed must never turn into a date merely because it reaches ten digits.
            guard value.isFinite, value >= -62_135_596_800, value < 253_402_300_800 else { return .invalid }
            let date = Date(timeIntervalSince1970: value)
            guard isSupportedCalendarDate(date, calendar: context.calendar) else { return .invalid }
            let text = formatDate(date, context: context)
            return .value(CalculatorResult(
                displayText: text,
                copyText: text,
                context: "Unix time \(plain(value))",
                presentsInline: true
            ))
        }
        if let word = word(tokens, 0), word.hasPrefix("iso:"), let instant = parseISO(String(word.dropFirst(4)), context: context) {
            guard tokens.count == 1 else { return .invalid }
            let text = word.contains("T") ? formatTime(instant, zone: context.timeZone, context: context) : formatDate(instant, context: context)
            let shown = word.contains("T") ? "\(formatDate(instant, context: context)), \(text)" : text
            return .value(CalculatorResult(displayText: shown, copyText: shown, context: String(word.dropFirst(4))))
        }
        if let weekdayName = (tokens.count == 1 ? word(tokens, 0) : (word(tokens, 0) == "this" ? word(tokens, 1) : nil)),
           let weekdayIndex = weekdays[weekdayName] {
            guard tokens.count == (word(tokens, 0) == "this" ? 2 : 1) else { return .invalid }
            guard let date = upcomingWeekday(weekdayIndex, from: context.now, calendar: context.calendar, includingToday: true) else { return .invalid }
            let text = formatDate(date, context: context)
            return .value(CalculatorResult(displayText: text, copyText: text, context: weekdayName.capitalized))
        }
        if let boundary = calendarBoundary(tokens, context: context) { return boundary }
        if case .num(let count) = token(tokens, 0),
           let unit = word(tokens, 1), unit == "workday" || unit == "workdays",
           word(tokens, 2) == "from", word(tokens, 3) == "today" {
            guard tokens.count == 4 else { return .invalid }
            guard let days = Int(exactly: count),
                  let date = addingWorkdays(days, to: context.now, calendar: context.calendar) else { return .invalid }
            let text = formatDate(date, context: context)
            return .value(CalculatorResult(displayText: text, copyText: text, context: "\(days) workdays from today · weekends skipped"))
        }
        if tokens.count == 1, let word = word(tokens, 0), let offset = dayWord(word) {
            let date = context.calendar.date(byAdding: .day, value: offset, to: context.now) ?? context.now
            let text = formatDate(date, context: context)
            return .value(CalculatorResult(displayText: text, copyText: text, context: word.capitalized))
        }
        if word(tokens, 0) == "next", let weekday = word(tokens, 1), let weekdayIndex = weekdays[weekday] {
            guard tokens.count == 2 else { return .invalid }
            guard let date = nextWeekday(weekdayIndex, after: context.now, calendar: context.calendar, weeks: 1) else { return .invalid }
            let text = formatDate(date, context: context)
            return .value(CalculatorResult(displayText: text, copyText: text, context: "Next \(weekday.capitalized)"))
        }
        if let weekday = word(tokens, 0), let weekdayIndex = weekdays[weekday],
           word(tokens, 1) == "in", case .num(let count) = token(tokens, 2),
           let unit = word(tokens, 3), unit == "week" || unit == "weeks" {
            guard tokens.count == 4 else { return .invalid }
            guard let weeks = Int(exactly: count),
                  let date = nextWeekday(weekdayIndex, after: context.now, calendar: context.calendar, weeks: weeks) else { return .invalid }
            let text = formatDate(date, context: context)
            return .value(CalculatorResult(
                displayText: text,
                copyText: text,
                context: "\(weekday.capitalized) in \(weeks) weeks"
            ))
        }
        if word(tokens, 0) == "days", word(tokens, 1) == "until", let date = takeDate(tokens, from: 2, context: context) {
            guard dateTokenCount(tokens, from: 2) == tokens.count else { return .invalid }
            let days = context.calendar.dateComponents([.day], from: context.calendar.startOfDay(for: context.now), to: context.calendar.startOfDay(for: date)).day ?? 0
            let text = "\(days)"
            return .value(CalculatorResult(displayText: text, copyText: text, context: "Days until \(formatDate(date, context: context))"))
        }
        if word(tokens, 0) == "days", word(tokens, 1) == "between",
           let start = takeDate(tokens, from: 2, context: context) {
            let andIndex = tokens.firstIndex { if case .word(let word) = $0 { return word == "and" }; return false }
            guard let andIndex, let end = takeDate(tokens, from: andIndex + 1, context: context) else { return .incomplete }
            guard andIndex == dateTokenCount(tokens, from: 2), dateTokenCount(tokens, from: andIndex + 1) == tokens.count else { return .invalid }
            let days = context.calendar.dateComponents([.day], from: context.calendar.startOfDay(for: start), to: context.calendar.startOfDay(for: end)).day ?? 0
            let text = "\(abs(days))"
            return .value(CalculatorResult(displayText: text, copyText: text, context: "Days between \(formatDate(start, context: context)) and \(formatDate(end, context: context))"))
        }
        if case .num(let count) = token(tokens, 0),
           let unit = word(tokens, 1), word(tokens, 2) == "from", word(tokens, 3) == "today",
           let component = dateComponent(unit) {
            guard tokens.count == 4 else { return .invalid }
            guard let amount = Int(exactly: count),
                  let date = addingCalendarComponent(component, value: amount, to: context.now, calendar: context.calendar) else { return .invalid }
            let text = formatDate(date, context: context)
            return .value(CalculatorResult(displayText: text, copyText: text, context: "\(amount) \(unit) from today"))
        }
        if let start = takeDate(tokens, from: 0, context: context),
           token(tokens, dateTokenCount(tokens, from: 0)) == .plus,
           case .num(let count) = token(tokens, dateTokenCount(tokens, from: 0) + 1) {
            let unitIndex = dateTokenCount(tokens, from: 0) + 2
            guard tokens.count == unitIndex || tokens.count == unitIndex + 1 else { return .invalid }
            let unit: String
            if tokens.count == unitIndex { unit = "days" }
            else if let explicitUnit = word(tokens, unitIndex) { unit = explicitUnit }
            else { return .invalid }
            guard let component = dateComponent(unit) ?? (unit == "day" || unit == "days" ? .day : nil) else { return .invalid }
            guard let amount = Int(exactly: count),
                  let date = addingCalendarComponent(component, value: amount, to: start, calendar: context.calendar) else { return .invalid }
            let text = formatDate(date, context: context)
            return .value(CalculatorResult(displayText: text, copyText: text, context: "\(formatDate(start, context: context)) + \(amount) \(unit)"))
        }
        return nil
    }

    private func currencyQuery(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        let parsed = parseCurrency(tokens, context: context)
        guard let parsed else { return nil }
        guard let rates = context.rates else {
            return .unavailable("Currency rates aren't available offline yet.")
        }
        let home = context.homeCurrencyCode?.uppercased()
        let secondary = context.secondaryCurrencyCode?.uppercased()
        let target = parsed.target ?? (home != parsed.source ? home : secondary)
        guard let target, target != parsed.source else {
            return .hint("Convert \(parsed.source) to which currency?")
        }
        guard let amount = Decimal(string: String(parsed.amount), locale: Locale(identifier: "en_US_POSIX")),
              !amount.isNaN else { return .invalid }
        guard let converted = rates.convert(amount, from: parsed.source, to: target) else {
            return .unavailable("No rate for \(parsed.source) to \(target).")
        }
        let number = NSDecimalNumber(decimal: converted).doubleValue
        guard number.isFinite else { return .invalid }
        let shown = format(number, context: context, maximumFractionDigits: abs(number) >= 1 ? 2 : nil)
        let plain = format(number, context: context.withoutGrouping, maximumFractionDigits: abs(number) >= 1 ? 2 : nil)
        let freshness = rates.freshness(now: context.now)
        let dateLabel = shortRateDate(rates.providerDate, context: context)
        let line = freshness == .current
            ? "\(rates.sourceName) rate · \(dateLabel)"
            : "Rate from \(dateLabel) · couldn't update."
        return .value(CalculatorResult(
            displayText: "\(shown) \(target)",
            copyText: plain,
            context: "\(format(parsed.amount, context: context.withoutGrouping)) \(parsed.source) → \(target). \(line)",
            presentsInline: freshness == .current
        ))
    }

    private func percentQuery(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        if case .num(let percent) = token(tokens, 0), token(tokens, 1) == .percent, word(tokens, 2) == "of",
           case .num(let base) = token(tokens, 3), tokens.count == 4 {
            return percentValue(percent / 100 * base, context: context, line: "\(plain(percent))% of \(format(base, context: context))")
        }
        if case .num(let base) = token(tokens, 0), token(tokens, 1) == .plus,
           case .num(let percent) = token(tokens, 2), token(tokens, 3) == .percent, tokens.count == 4 {
            return percentValue(base * (1 + percent / 100), context: context, line: "\(format(base, context: context)) + \(plain(percent))%")
        }
        if case .num(let base) = token(tokens, 0), token(tokens, 1) == .minus,
           case .num(let percent) = token(tokens, 2), token(tokens, 3) == .percent, tokens.count == 4 {
            return percentValue(base * (1 - percent / 100), context: context, line: "\(format(base, context: context)) − \(plain(percent))%")
        }
        if word(tokens, 0) == "add", case .num(let percent) = token(tokens, 1), token(tokens, 2) == .percent,
           word(tokens, 3) == "to", case .num(let base) = token(tokens, 4) {
            guard tokens.count == 5 else { return .invalid }
            return percentValue(base * (1 + percent / 100), context: context, line: "Add \(plain(percent))% to \(format(base, context: context))")
        }
        if case .num(let percent) = token(tokens, 0), token(tokens, 1) == .percent, word(tokens, 2) == "off",
           case .num(let base) = token(tokens, 3) {
            guard tokens.count == 4 else { return .invalid }
            return percentValue(base * (1 - percent / 100), context: context, line: "\(plain(percent))% off \(format(base, context: context))")
        }
        if case .num(let percent) = token(tokens, 0), token(tokens, 1) == .percent,
           (word(tokens, 2) == "tip" || word(tokens, 2) == "vat" || word(tokens, 2) == "gst"),
           word(tokens, 3) == "on", case .num(let base) = token(tokens, 4) {
            guard tokens.count == 5 else { return .invalid }
            return percentValue(base * percent / 100, context: context, line: "\(plain(percent))% of \(format(base, context: context))")
        }
        if case .num(let part) = token(tokens, 0), word(tokens, 1) == "is", word(tokens, 2) == "what",
           token(tokens, 3) == .percent, word(tokens, 4) == "of", case .num(let whole) = token(tokens, 5), whole != 0 {
            guard tokens.count == 6 else { return .invalid }
            return percentValue(part / whole * 100, context: context, line: "\(format(part, context: context)) is what % of \(format(whole, context: context))", suffix: "%")
        }
        if case .num(let base) = token(tokens, 0), token(tokens, 1) == .plus,
           let tax = taxWord(word(tokens, 2)), context.taxPercent > 0 {
            guard tokens.count == 3 else { return .invalid }
            return percentValue(base * (1 + context.taxPercent / 100), context: context, line: "\(format(base, context: context)) + \(plain(context.taxPercent))% \(tax)")
        }
        if word(tokens, 0) == "add", token(tokens, 1) == .percent || (token(tokens, 2) == .percent) {
            return .hint("Add \(percentHint(tokens))% to what?")
        }
        if case .num(let percent) = token(tokens, 0), token(tokens, 1) == .percent,
           case .num(let base) = token(tokens, 2), tokens.count == 3 {
            let memory = context.choiceMemory["percent-pair"]
            if memory == "of" {
                return percentValue(percent / 100 * base, context: context, line: "\(plain(percent))% of \(format(base, context: context))")
            }
            if memory == "add" {
                return percentValue(base * (1 + percent / 100), context: context, line: "\(format(base, context: context)) + \(plain(percent))%")
            }
            let ofAmount = percent / 100 * base
            let addAmount = base * (1 + percent / 100)
            guard ofAmount.isFinite, addAmount.isFinite else { return .invalid }
            let ofValue = format(ofAmount, context: context)
            let addValue = format(addAmount, context: context)
            return .choices([
                CalculatorResult(displayText: "\(plain(percent))% of \(plain(base)) = \(ofValue)", copyText: ofValue, patternKey: "percent-pair=of", presentsInline: false),
                CalculatorResult(displayText: "\(plain(base)) + \(plain(percent))% = \(addValue)", copyText: addValue, patternKey: "percent-pair=add", presentsInline: false)
            ])
        }
        return nil
    }

    private func unitQuery(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        if let reversed = reversedUnit(tokens) {
            return convert(amount: reversed.amount, from: reversed.source, to: reversed.target, context: context, claimed: true)
        }
        if let split = splitConversion(tokens) {
            if split.right.isEmpty { return .incomplete }
            guard let target = resolveUnit(split.right, dimension: nil, allowPrefix: true) else {
                return split.right.count == 1 ? .incomplete : .invalid
            }
            if let quantity = quantity(split.left) {
                let source = quantity.unit.symbol == "in" && split.connectorWasInches ? quantity.unit : quantity.unit
                return convert(amount: quantity.value, from: source, to: target.unit, context: context, claimed: true, prefix: !target.exact)
            }
            if split.left.count == 1, case .num(let amount) = split.left[0], split.connectorWasInches {
                guard let inches = CalculatorLexicon.unit(named: "in") else { return .invalid }
                return convert(amount: amount, from: inches, to: target.unit, context: context, claimed: true)
            }
            return .invalid
        }
        if let quantity = quantity(tokens) {
            if quantity.unit.dimension == "time" {
                guard let text = timespan(quantity.value * quantity.unit.scale) else { return .invalid }
                return .value(CalculatorResult(displayText: text, copyText: text, context: "\(format(quantity.value, context: context)) \(quantity.unit.symbol)"))
            }
            guard let alternate = CalculatorLexicon.alternateSymbol[quantity.unit.symbol],
                  let target = CalculatorLexicon.unit(named: alternate) else { return nil }
            return convert(amount: quantity.value, from: quantity.unit, to: target, context: context, claimed: true)
        }
        return nil
    }

    private func shiftClock(_ clock: Clock, tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        let operation = token(tokens, clock.next)
        guard operation == .plus || operation == .minus,
              case .num(let amount) = token(tokens, clock.next + 1),
              let unit = word(tokens, clock.next + 2),
              let seconds = durationSeconds(amount, unitWord: unit),
              let instant = clockInstant(clock, context: context) else { return nil }
        guard tokens.count == clock.next + 3 else { return .invalid }
        let delta = operation == .minus ? -seconds : seconds
        guard let shifted = addingCalendarTimeInterval(delta, to: instant, calendar: context.calendar) else { return .invalid }
        return .value(clockResult(
            shifted,
            zone: context.timeZone,
            context: context,
            contextLine: "\(formatTime(instant, zone: context.timeZone, context: context)) \(operation == .plus ? "+" : "−") \(plain(amount)) \(unit)"
        ))
    }

    private func clock(from word: String, next: Int) -> Clock? {
        var body = word
        var marker: String?
        if body.hasSuffix("am") || body.hasSuffix("pm") {
            marker = String(body.suffix(2))
            body.removeLast(2)
        }
        let parts = body.split(separator: ":")
        guard parts.count >= 2, let hourRaw = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hourRaw), (0...59).contains(minute) else { return nil }
        var hour = hourRaw
        if let marker {
            if hour == 12 { hour = marker == "am" ? 0 : 12 }
            else if marker == "pm", hour < 12 { hour += 12 }
        }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return Clock(hour: hour, minute: minute, next: next)
    }

    private func clockInstant(_ clock: Clock, context: CalculatorContext) -> Date? {
        var parts = context.calendar.dateComponents([.year, .month, .day], from: context.now)
        parts.hour = clock.hour
        parts.minute = clock.minute
        return context.calendar.date(from: parts)
    }

    private func calendarBoundary(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        let edge = word(tokens, 0)
        guard edge == "start" || edge == "end", word(tokens, 1) == "of" else { return nil }
        guard tokens.count == 3 else { return .invalid }
        let calendar = context.calendar
        let now = context.now
        let year = calendar.component(.year, from: now)
        let date: Date?
        if word(tokens, 2) == "month" {
            let month = calendar.component(.month, from: now)
            if edge == "start" {
                date = calendar.date(from: DateComponents(year: year, month: month, day: 1))
            } else if let startOfNext = calendar.date(from: DateComponents(year: month == 12 ? year + 1 : year, month: month == 12 ? 1 : month + 1, day: 1)) {
                date = calendar.date(byAdding: .day, value: -1, to: startOfNext)
            } else {
                date = nil
            }
        } else if word(tokens, 2) == "year" {
            date = calendar.date(from: DateComponents(year: year, month: edge == "start" ? 1 : 12, day: edge == "start" ? 1 : 31))
        } else if case .num(let explicit) = token(tokens, 2), explicit >= 1900, explicit < 10_000 {
            guard let year = Int(exactly: explicit) else { return .invalid }
            date = calendar.date(from: DateComponents(year: year, month: edge == "start" ? 1 : 12, day: edge == "start" ? 1 : 31))
        } else {
            return nil
        }
        guard let date else { return .invalid }
        let text = formatDate(date, context: context)
        return .value(CalculatorResult(displayText: text, copyText: text, context: "\(edge == "start" ? "Start" : "End") of \(word(tokens, 2) ?? "")".trimmingCharacters(in: .whitespaces)))
    }

    private func upcomingWeekday(_ weekday: Int, from date: Date, calendar: Calendar, includingToday: Bool) -> Date? {
        let distance = (weekday - calendar.component(.weekday, from: date) + 7) % 7
        let offset = !includingToday && distance == 0 ? 7 : distance
        return addingCalendarComponent(.day, value: offset, to: calendar.startOfDay(for: date), calendar: calendar)
    }

    private func addingWorkdays(_ count: Int, to date: Date, calendar: Calendar) -> Date? {
        // A workday count cannot span more days than the supported Gregorian era.
        guard count.magnitude <= 3_652_059 else { return nil }
        var cursor = calendar.startOfDay(for: date)
        let step = count >= 0 ? 1 : -1
        var remaining = count.magnitude
        // Reach a weekday before skipping weeks, preserving weekend-start behavior.
        while remaining > 0, [1, 7].contains(calendar.component(.weekday, from: cursor)) {
            guard let next = addingCalendarComponent(.day, value: step, to: cursor, calendar: calendar) else { return nil }
            cursor = next
            if ![1, 7].contains(calendar.component(.weekday, from: cursor)) { remaining -= 1 }
        }
        let weeks = Int(remaining / 5)
        if weeks > 0 {
            guard let next = addingCalendarComponent(.weekOfYear, value: weeks * step, to: cursor, calendar: calendar) else { return nil }
            cursor = next
            remaining %= 5
        }
        // Fewer than five weekdays remain, so this loop takes at most six days.
        while remaining > 0 {
            guard let next = addingCalendarComponent(.day, value: step, to: cursor, calendar: calendar) else { return nil }
            cursor = next
            let weekday = calendar.component(.weekday, from: cursor)
            if weekday != 1, weekday != 7 { remaining -= 1 }
        }
        return cursor
    }

    private func parseISO(_ text: String, context: CalculatorContext) -> Date? {
        if text.contains("T") {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: text), isSupportedCalendarDate(date, calendar: context.calendar) else { return nil }
            return date
        }
        let parts = text.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...9_999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        return context.calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    private func financeQuery(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        let periods = compounding(in: tokens)
        if word(tokens, 0) == "mortgage" {
            guard case .num(let principal) = token(tokens, 1), word(tokens, 2) == "at",
                  case .num(let rate) = token(tokens, 3), token(tokens, 4) == .percent else { return nil }
            guard word(tokens, 5) == "for", case .num(let years) = token(tokens, 6) else {
                return .hint("For how many years?")
            }
            guard consumesFinanceTail(tokens, after: 6) else { return .invalid }
            let payment = mortgagePayment(principal: principal, annualPercent: rate, years: years)
            guard payment.isFinite else { return .invalid }
            let shown = format(payment, context: context, maximumFractionDigits: 2)
            return .value(CalculatorResult(
                displayText: shown,
                copyText: shown,
                context: "Monthly payment, \(plain(years)) years, \(plain(rate))% fixed"
            ))
        }
        if let invested = financeInvestment(tokens) {
            guard let years = invested.years else { return .hint("For how many years?") }
            guard consumesFinanceTail(tokens, after: invested.yearIndex) else { return .invalid }
            let value = compound(
                principal: invested.principal,
                annualPercent: invested.rate,
                years: years,
                periods: periods
            )
            guard value.isFinite else { return .invalid }
            let shown = format(value, context: context, maximumFractionDigits: 2)
            let cadence = periods == 12 ? "monthly" : periods == 4 ? "quarterly" : "annual"
            return .value(CalculatorResult(
                displayText: shown,
                copyText: shown,
                context: "\(format(invested.principal, context: context)) at \(plain(invested.rate))% for \(plain(years)) years, \(cadence) compounding"
            ))
        }
        return nil
    }

    private func financeInvestment(_ tokens: [Tok]) -> (principal: Double, rate: Double, years: Double?, yearIndex: Int)? {
        if case .num(let percent) = token(tokens, 0), token(tokens, 1) == .percent, word(tokens, 2) == "of",
           case .num(let base) = token(tokens, 3), word(tokens, 4) == "invested", word(tokens, 5) == "at",
           case .num(let rate) = token(tokens, 6), token(tokens, 7) == .percent {
            let years = word(tokens, 8) == "for" ? number(tokens, 9) : nil
            return (base * percent / 100, rate, years, 9)
        }
        if case .num(let principal) = token(tokens, 0), word(tokens, 1) == "at",
           case .num(let rate) = token(tokens, 2), token(tokens, 3) == .percent {
            let years = word(tokens, 4) == "for" ? number(tokens, 5) : nil
            guard word(tokens, 4) == "for" || word(tokens, 4) == "invested" || tokens.count == 4 else { return nil }
            return (principal, rate, years, 5)
        }
        return nil
    }

    private func consumesFinanceTail(_ tokens: [Tok], after yearIndex: Int) -> Bool {
        var end = yearIndex + 1
        if ["year", "years"].contains(word(tokens, end) ?? "") { end += 1 }
        if word(tokens, end) == "compounded" {
            guard ["annually", "annual", "yearly", "monthly", "month", "quarterly", "quarter", "daily", "day"].contains(word(tokens, end + 1) ?? "") else { return false }
            end += 2
        }
        return end == tokens.count
    }

    private func compounding(in tokens: [Tok]) -> Double {
        guard let index = tokens.firstIndex(where: { if case .word(let word) = $0 { return word == "compounded" }; return false }) else {
            return 1
        }
        switch word(tokens, index + 1) {
        case "monthly", "month": return 12
        case "quarterly", "quarter": return 4
        case "daily", "day": return 365
        default: return 1
        }
    }

    private func compound(principal: Double, annualPercent: Double, years: Double, periods: Double) -> Double {
        let rate = annualPercent / 100 / periods
        return principal * Foundation.pow(1 + rate, periods * years)
    }

    private func mortgagePayment(principal: Double, annualPercent: Double, years: Double) -> Double {
        let payments = years * 12
        guard payments > 0 else { return principal }
        let monthly = annualPercent / 100 / 12
        if monthly == 0 { return principal / payments }
        let factor = Foundation.pow(1 + monthly, payments)
        return principal * monthly * factor / (factor - 1)
    }

    private func designQuery(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        guard tokens.contains(where: isDesignToken) else { return nil }
        var tokens = tokens
        var ppi = context.pixelsPerInch
        var base = context.baseFontPixels
        if tokens.count >= 3, word(tokens, tokens.count - 3) == "at",
           case .num(let value) = token(tokens, tokens.count - 2) {
            if word(tokens, tokens.count - 1) == "ppi" { ppi = value; tokens.removeLast(3) }
            else if word(tokens, tokens.count - 1) == "px" { base = value; tokens.removeLast(3) }
        }
        guard let split = splitConversion(tokens), let target = designName(split.right),
              let inches = designInches(split.left, ppi: ppi, base: base, context: context),
              let result = designValue(inches, unit: target, ppi: ppi, base: base) else { return nil }
        guard result.isFinite else { return .invalid }
        let shown = format(result, context: context)
        let note = target == "em" || target == "rem" ? "\(plain(base))px base" : "\(plain(ppi)) ppi"
        return .value(CalculatorResult(displayText: "\(shown) \(target)", copyText: shown, context: note))
    }

    private func isDesignToken(_ token: Tok) -> Bool {
        guard case .word(let word) = token else { return false }
        return ["px", "pt", "em", "rem"].contains(word)
    }

    private func designName(_ tokens: [Tok]) -> String? {
        guard tokens.count == 1, case .word(let word) = tokens[0], ["px", "pt", "em", "rem"].contains(word) else { return nil }
        return word
    }

    private func designInches(_ tokens: [Tok], ppi: Double, base: Double, context: CalculatorContext) -> Double? {
        if let name = designName(Array(tokens.suffix(1))), case .num(let value) = tokens.first, tokens.count == 2 {
            return inches(from: value, unit: name, ppi: ppi, base: base)
        }
        guard let quantity = quantity(tokens), quantity.unit.dimension == "length" else { return nil }
        return quantity.value * quantity.unit.scale / 0.0254
    }

    private func inches(from value: Double, unit: String, ppi: Double, base: Double) -> Double? {
        switch unit {
        case "px": return ppi == 0 ? nil : value / ppi
        case "pt": return value / 72
        case "em", "rem": return ppi == 0 ? nil : value * base / ppi
        default: return nil
        }
    }

    private func designValue(_ inches: Double, unit: String, ppi: Double, base: Double) -> Double? {
        switch unit {
        case "px": return inches * ppi
        case "pt": return inches * 72
        case "em", "rem": return base == 0 ? nil : inches * ppi / base
        default: return nil
        }
    }

    private func baseQuery(_ tokens: [Tok], context: CalculatorContext) -> CalculatorEvaluation? {
        guard case .num(let value) = token(tokens, 0),
              word(tokens, 1) == "in" || word(tokens, 1) == "to",
              let name = word(tokens, 2), tokens.count == 3,
              let base = integerBase(name) else { return nil }
        guard let text = integerText(value, base: base) else { return .invalid }
        let label = base == 2 ? "binary" : base == 16 ? "hexadecimal" : "decimal"
        return .value(CalculatorResult(displayText: text, copyText: text, context: label))
    }

    private func integerBase(_ name: String) -> Int? {
        switch name {
        case "bin", "binary": 2
        case "hex", "hexadecimal": 16
        case "dec", "decimal": 10
        default: nil
        }
    }

    private func integerText(_ value: Double, base: Int) -> String? {
        guard abs(value.rounded() - value) < 0.000_001,
              let integer = Int(exactly: value.rounded()) else { return nil }
        return String(integer, radix: base).uppercased()
    }

    private func localizeVolume(_ unit: CalculatorUnit, context: CalculatorContext) -> CalculatorUnit {
        let imperial = switch context.gallonChoice {
        case .imperial: true
        case .us: false
        case .automatic: ["GB", "IE"].contains(context.regionCode ?? "")
        }
        guard imperial else { return unit }
        switch unit.symbol {
        case "gal":
            return CalculatorUnit(dimension: "volume", symbol: "gal", scale: 4.54609, offset: 0)
        case "pt":
            return CalculatorUnit(dimension: "volume", symbol: "pt", scale: 0.56826125, offset: 0)
        case "cup":
            return CalculatorUnit(dimension: "volume", symbol: "cup", scale: 0.284130625, offset: 0)
        default:
            return unit
        }
    }

    private func conversionContext(source: CalculatorUnit, target: CalculatorUnit, prefix: Bool) -> String? {
        var notes: [String] = []
        if prefix { notes.append("Completed \(target.symbol)") }
        if [source.symbol, target.symbol].contains(where: { $0 == "year" || $0 == "month" }) {
            notes.append("Average year, 365.25 days")
        }
        for unit in [source, target] {
            let label: String?
            switch unit.symbol {
            case "gal": label = unit.scale > 4 ? "Imperial gallon" : "US gallon"
            case "pt": label = unit.scale > 0.5 ? "Imperial pint" : "US pint"
            case "cup": label = unit.scale > 0.25 ? "Imperial cup" : "US cup"
            default: label = nil
            }
            if let label, !notes.contains(label) { notes.append(label) }
        }
        return notes.isEmpty ? nil : notes.joined(separator: " · ")
    }

    private func trigContext(for query: String) -> String? {
        let lower = query.lowercased()
        guard lower.range(of: #"(?<![a-z])(a?sin|a?cos|a?tan|sind|cosd|tand)\s*\("#, options: .regularExpression) != nil else {
            return nil
        }
        if lower.contains("sind(") || lower.contains("cosd(") || lower.contains("tand(") { return "degrees" }
        return lower.contains("pi") ? "radians" : "degrees"
    }

    private func isBaseLiteral(_ query: String) -> Bool {
        let lower = query.lowercased()
        return lower.hasPrefix("0x") || lower.hasPrefix("0b")
    }

    private func number(_ tokens: [Tok], _ index: Int) -> Double? {
        if case .num(let value) = token(tokens, index) { return value }
        return nil
    }

    private func readSpecialLiteral(_ characters: [Character], index: inout Int) -> String? {
        let saved = index
        if let iso = readISOLiteral(characters, index: &index) { return iso }
        index = saved
        if let clock = readClockLiteral(characters, index: &index) { return clock }
        index = saved
        return nil
    }

    private func readISOLiteral(_ characters: [Character], index: inout Int) -> String? {
        func digits(_ count: Int) -> String? {
            guard index + count <= characters.count else { return nil }
            let slice = characters[index..<(index + count)]
            guard slice.allSatisfy(\.isNumber) else { return nil }
            index += count
            return String(slice)
        }
        func character(_ expected: Character) -> Bool {
            guard index < characters.count, characters[index] == expected else { return false }
            index += 1
            return true
        }
        guard let year = digits(4), character("-"), let month = digits(2), character("-"), let day = digits(2) else { return nil }
        var text = "iso:\(year)-\(month)-\(day)"
        if character("T") || character("t") {
            guard let hour = digits(2), character(":"), let minute = digits(2) else { return nil }
            text += "T\(hour):\(minute)"
            if character(":"), let second = digits(2) { text += ":\(second)" }
            if character("Z") || character("z") { text += "Z" }
        }
        return text
    }

    private func readClockLiteral(_ characters: [Character], index: inout Int) -> String? {
        let start = index
        while index < characters.count, characters[index].isNumber { index += 1 }
        let hourCount = index - start
        guard (1...2).contains(hourCount), index < characters.count, characters[index] == ":" else { return nil }
        index += 1
        let minuteStart = index
        while index < characters.count, characters[index].isNumber { index += 1 }
        guard index - minuteStart == 2 else { return nil }
        if index < characters.count, characters[index] == ":" {
            let saved = index
            index += 1
            let secondStart = index
            while index < characters.count, characters[index].isNumber { index += 1 }
            if index - secondStart != 2 { index = saved }
        }
        if index + 1 < characters.count {
            let marker = String(characters[index...index + 1]).lowercased()
            if marker == "am" || marker == "pm" { index += 2 }
        }
        return String(characters[start..<index]).lowercased()
    }

    // MARK: - Units

    private struct ResolvedUnit {
        var unit: CalculatorUnit
        var exact: Bool
    }

    private struct Quantity {
        var value: Double
        var unit: CalculatorUnit
    }

    private struct ConversionSplit {
        var left: [Tok]
        var right: [Tok]
        var connectorWasInches: Bool
    }

    private func splitConversion(_ tokens: [Tok]) -> ConversionSplit? {
        var connector: Int?
        for index in tokens.indices.reversed() {
            guard index > 0, index < tokens.count - 1, let word = word(tokens, index) else { continue }
            guard word == "to" || word == "in" || word == "into" else { continue }
            connector = index
            break
        }
        guard let connector else { return nil }
        return ConversionSplit(
            left: Array(tokens[..<connector]),
            right: Array(tokens[(connector + 1)...]),
            connectorWasInches: word(tokens, connector) == "in"
        )
    }

    private func reversedUnit(_ tokens: [Tok]) -> (amount: Double, source: CalculatorUnit, target: CalculatorUnit)? {
        guard let target = resolveUnit(Array(tokens.prefix(2)), dimension: nil, allowPrefix: false)?.unit else { return nil }
        let rest = Array(tokens.dropFirst(targetWordCount(tokens)))
        guard word(rest, 0) == "in" || word(rest, 0) == "to", let quantity = quantity(Array(rest.dropFirst())) else { return nil }
        return (quantity.value, quantity.unit, target)
    }

    private func quantity(_ tokens: [Tok]) -> Quantity? {
        guard !tokens.isEmpty else { return nil }
        if let unit = resolveUnit(Array(tokens.suffix(2)), dimension: nil, allowPrefix: false)
            ?? resolveUnit(Array(tokens.suffix(1)), dimension: nil, allowPrefix: false) {
            let used = unitWordCount(Array(tokens.suffix(2)), unit: unit.unit)
            let head = Array(tokens.dropLast(used))
            if head.isEmpty { return nil }
            if head.count == 1, case .num(let value) = head[0] {
                return Quantity(value: value, unit: unit.unit)
            }
            if let value = evaluate(head, context: CalculatorContext()) {
                return Quantity(value: value, unit: unit.unit)
            }
            if let mixed = mixedQuantity(tokens) { return mixed }
        }
        return mixedQuantity(tokens)
    }

    private func mixedQuantity(_ tokens: [Tok]) -> Quantity? {
        var index = 0
        var base = 0.0
        var last: CalculatorUnit?
        while index < tokens.count {
            guard case .num(let value) = tokens[index] else { return nil }
            let resolved = resolveUnit(Array(tokens.dropFirst(index + 1).prefix(2)), dimension: last?.dimension, allowPrefix: false)
            guard let resolved else { return nil }
            if let last, last.dimension != resolved.unit.dimension || last.offset != 0 { return nil }
            base += value * resolved.unit.scale + resolved.unit.offset
            last = resolved.unit
            index += 1 + unitWordCount(Array(tokens.dropFirst(index + 1)), unit: resolved.unit)
        }
        guard let last, last.scale != 0 else { return nil }
        return Quantity(value: (base - last.offset) / last.scale, unit: last)
    }

    private func resolveUnit(_ tokens: [Tok], dimension: String?, allowPrefix: Bool) -> ResolvedUnit? {
        let words = tokens.compactMap { token -> String? in
            if case .word(let word) = token { return word }
            return nil
        }
        guard words.count == tokens.count, !words.isEmpty else { return nil }
        if words.count >= 2, let unit = CalculatorLexicon.unit(named: "\(words[0]) \(words[1])") {
            if let dimension, unit.dimension != dimension { return nil }
            return ResolvedUnit(unit: unit, exact: true)
        }
        if let unit = CalculatorLexicon.unit(named: words[0]), words.count == 1 {
            if let dimension, unit.dimension != dimension { return nil }
            return ResolvedUnit(unit: unit, exact: true)
        }
        guard allowPrefix, words.count == 1 else { return nil }
        guard let unit = CalculatorLexicon.uniqueUnit(prefixedBy: words[0], dimension: dimension) else { return nil }
        return ResolvedUnit(unit: unit, exact: false)
    }

    private func unitWordCount(_ tokens: [Tok], unit: CalculatorUnit) -> Int {
        if tokens.count >= 2, let two = resolveUnit(Array(tokens.prefix(2)), dimension: nil, allowPrefix: false),
           two.unit.symbol == unit.symbol { return 2 }
        return 1
    }

    private func targetWordCount(_ tokens: [Tok]) -> Int {
        if resolveUnit(Array(tokens.prefix(2)), dimension: nil, allowPrefix: false) != nil,
           tokens.count >= 2, word(tokens, 1) != "in", word(tokens, 1) != "to" { return 2 }
        return 1
    }

    private func convert(
        amount: Double,
        from source: CalculatorUnit,
        to target: CalculatorUnit,
        context: CalculatorContext,
        claimed: Bool,
        prefix: Bool = false
    ) -> CalculatorEvaluation {
        let source = localizeVolume(source, context: context)
        let target = localizeVolume(target, context: context)
        guard let converted = source.converted(amount, to: target) else {
            return claimed ? .invalid : .notExpression
        }
        let amountText = format(amount, context: context)
        let convertedText = format(converted, context: context)
        let display = "\(amountText) \(source.symbol) = \(convertedText) \(target.symbol)"
        return .value(CalculatorResult(
            displayText: display,
            copyText: convertedText,
            context: conversionContext(source: source, target: target, prefix: prefix)
        ))
    }

    private func timespan(_ seconds: Double) -> String? {
        guard let total = Int(exactly: seconds.rounded()) else { return nil }
        let sign = total < 0 ? "-" : ""
        let absolute = total.magnitude
        let hours = absolute / 3600
        let minutes = (absolute % 3600) / 60
        let secs = absolute % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) h") }
        if minutes > 0 { parts.append("\(minutes) min") }
        if secs > 0 || parts.isEmpty { parts.append("\(secs) s") }
        return sign + parts.joined(separator: " ")
    }

    // MARK: - Time and dates

    private struct Clock {
        var hour: Int
        var minute: Int
        var next: Int
    }

    private struct PlaceSpan {
        var place: CalculatorPlace
        var next: Int
        var ambiguous: [CalculatorPlace]
    }

    private func takeClock(_ tokens: [Tok], from index: Int) -> Clock? {
        if let word = word(tokens, index), word.contains(":"), !word.hasPrefix("iso:") {
            return clock(from: word, next: index + 1)
        }
        guard case .num(let value) = token(tokens, index), (0...23).contains(value),
              let parsedHour = Int(exactly: value) else { return nil }
        var hour = parsedHour
        var minute = 0
        var next = index + 1
        if let word = word(tokens, next), word.contains(":"), let parsed = minutePair(word) {
            hour = parsed.hour
            minute = parsed.minute
            next += 1
        }
        if let marker = word(tokens, next), marker == "am" || marker == "pm" {
            if hour == 12 { hour = marker == "am" ? 0 : 12 }
            else if marker == "pm", hour < 12 { hour += 12 }
            next += 1
        } else if hour > 24 {
            return nil
        }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return Clock(hour: hour, minute: minute, next: next)
    }

    private func minutePair(_ word: String) -> (hour: Int, minute: Int)? {
        let parts = word.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return (hour, minute)
    }

    private func takePlace(_ tokens: [Tok], from index: Int, context: CalculatorContext) -> PlaceSpan? {
        guard tokens.indices.contains(index) else { return nil }
        let words = (index..<min(index + 3, tokens.count)).compactMap { word(tokens, $0) }
        guard !words.isEmpty else { return nil }
        for length in stride(from: words.count, through: 1, by: -1) {
            let name = words.prefix(length).joined(separator: " ")
            switch CalculatorPlaces.resolve(name, regionCode: context.regionCode) {
            case .match(let place):
                return PlaceSpan(place: place, next: index + length, ambiguous: [])
            case .ambiguous(let places):
                guard let first = places.first else { return nil }
                return PlaceSpan(place: first, next: index + length, ambiguous: places)
            case .none:
                continue
            }
        }
        return nil
    }

    private func convertClock(
        _ clock: Clock,
        from source: PlaceSpan,
        to target: PlaceSpan,
        context: CalculatorContext
    ) -> CalculatorEvaluation {
        if !source.ambiguous.isEmpty || !target.ambiguous.isEmpty {
            let choices = (target.ambiguous.isEmpty ? [target.place] : target.ambiguous).prefix(3).compactMap { place -> CalculatorResult? in
                guard let text = convertedClock(clock, from: source.place, to: place, context: context) else { return nil }
                return CalculatorResult(displayText: text.time, copyText: text.time, context: text.line, presentsInline: false)
            }
            return choices.isEmpty ? .invalid : .choices(Array(choices))
        }
        guard let text = convertedClock(clock, from: source.place, to: target.place, context: context) else { return .invalid }
        return .value(CalculatorResult(displayText: text.time, copyText: text.time, context: text.line))
    }

    private func convertedClock(
        _ clock: Clock,
        from source: CalculatorPlace,
        to target: CalculatorPlace,
        context: CalculatorContext
    ) -> (time: String, line: String)? {
        guard let sourceZone = TimeZone(identifier: source.timeZoneIdentifier),
              let targetZone = TimeZone(identifier: target.timeZoneIdentifier) else { return nil }
        var calendar = context.calendar
        calendar.timeZone = sourceZone
        var parts = calendar.dateComponents([.year, .month, .day], from: context.now)
        parts.hour = clock.hour
        parts.minute = clock.minute
        guard let instant = calendar.date(from: parts) else { return nil }
        let time = formatTime(instant, zone: targetZone, context: context)
        let sourceTime = formatTime(instant, zone: sourceZone, context: context)
        let abbreviation = sourceZone.abbreviation(for: instant).map { " (\($0))" } ?? ""
        return (time, "\(sourceTime) in \(source.label)\(abbreviation) → \(target.label)")
    }

    private func renderPlaceTime(
        _ place: PlaceSpan,
        at date: Date,
        context: CalculatorContext,
        prefix: String
    ) -> CalculatorEvaluation {
        guard let zone = TimeZone(identifier: place.place.timeZoneIdentifier) else { return .invalid }
        let time = formatTime(date, zone: zone, context: context)
        let abbreviation = zone.abbreviation(for: date).map { " (\($0))" } ?? ""
        return .value(CalculatorResult(displayText: time, copyText: time, context: "\(prefix) \(place.place.label)\(abbreviation)"))
    }

    private func timeDifference(_ place: PlaceSpan, context: CalculatorContext) -> CalculatorEvaluation {
        guard let zone = TimeZone(identifier: place.place.timeZoneIdentifier) else { return .invalid }
        let delta = zone.secondsFromGMT(for: context.now) - context.timeZone.secondsFromGMT(for: context.now)
        let ahead = delta >= 0
        guard let text = timespan(Double(abs(delta))) else { return .invalid }
        let relation = ahead ? "ahead of you" : "behind you"
        return .value(CalculatorResult(
            displayText: text,
            copyText: text,
            context: "\(place.place.label) is \(text) \(relation)"
        ))
    }

    private func clockResult(_ date: Date, zone: TimeZone, context: CalculatorContext, contextLine: String) -> CalculatorResult {
        let time = formatTime(date, zone: zone, context: context)
        return CalculatorResult(displayText: time, copyText: time, context: contextLine)
    }

    /// Dates are displayed as Gregorian civil years, with no era or expanded-year syntax.
    private func isSupportedCalendarDate(_ date: Date, calendar: Calendar) -> Bool {
        guard date.timeIntervalSinceReferenceDate.isFinite,
              let start = calendar.date(from: DateComponents(year: 1, month: 1, day: 1)),
              let end = calendar.date(from: DateComponents(year: 10_000, month: 1, day: 1)) else { return false }
        return date >= start && date < end
    }

    private func addingCalendarTimeInterval(_ seconds: Double, to date: Date, calendar: Calendar) -> Date? {
        guard seconds.isFinite else { return nil }
        let result = date.addingTimeInterval(seconds)
        return isSupportedCalendarDate(result, calendar: calendar) ? result : nil
    }

    private func addingCalendarComponent(
        _ component: Calendar.Component, value: Int, to date: Date, calendar: Calendar
    ) -> Date? {
        // Maximum possible separation inside civil years 1...9999. Check before
        // invoking Foundation so untrusted counts never enter huge calendar operations.
        let limit: UInt
        switch component {
        case .year: limit = 9_998
        case .month: limit = 119_987
        case .weekOfYear: limit = 521_722
        case .day: limit = 3_652_059
        default: return nil
        }
        guard value.magnitude <= limit,
              let result = calendar.date(byAdding: component, value: value, to: date),
              isSupportedCalendarDate(result, calendar: calendar) else { return nil }
        return result
    }

    private func takeDate(_ tokens: [Tok], from index: Int, context: CalculatorContext) -> Date? {
        let calendar = context.calendar
        let year = calendar.component(.year, from: context.now)
        if let monthWord = word(tokens, index), let month = months[monthWord], case .num(let day) = token(tokens, index + 1) {
            guard (1...31).contains(day), let day = Int(exactly: day) else { return nil }
            return calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        if case .num(let day) = token(tokens, index), let monthWord = word(tokens, index + 1), let month = months[monthWord] {
            guard (1...31).contains(day), let day = Int(exactly: day) else { return nil }
            var year = year
            if case .num(let explicit) = token(tokens, index + 2) {
                guard (1900..<10_000).contains(explicit), let explicitYear = Int(exactly: explicit) else { return nil }
                year = explicitYear
            }
            return calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        return nil
    }

    private func dateTokenCount(_ tokens: [Tok], from index: Int) -> Int {
        if word(tokens, index).flatMap({ months[$0] }) != nil { return index + 2 }
        if case .num = token(tokens, index), word(tokens, index + 1).flatMap({ months[$0] }) != nil {
            if case .num(let year) = token(tokens, index + 2), year >= 1900 { return index + 3 }
            return index + 2
        }
        return index
    }

    private func nextWeekday(_ weekday: Int, after date: Date, calendar: Calendar, weeks: Int) -> Date? {
        guard (0...521_722).contains(weeks) else { return nil }
        let offset = (weekday - calendar.component(.weekday, from: date) + 6) % 7 + 1
        guard var next = addingCalendarComponent(.day, value: offset, to: calendar.startOfDay(for: date), calendar: calendar) else { return nil }
        if weeks > 1 {
            guard let shifted = addingCalendarComponent(.weekOfYear, value: weeks - 1, to: next, calendar: calendar) else { return nil }
            next = shifted
        }
        return next
    }

    // MARK: - Currency and percents

    private struct CurrencyParse {
        var amount: Double
        var source: String
        var target: String?
    }

    private func parseCurrency(_ tokens: [Tok], context: CalculatorContext) -> CurrencyParse? {
        var amount: Double?
        var codes: [String] = []
        var sawConnector = false
        for token in tokens {
            switch token {
            case .num(let value):
                if amount == nil { amount = value } else { return nil }
            case .word(let word):
                if word == "to" || word == "in" || word == "into" {
                    sawConnector = true
                    continue
                }
                if let code = currencyCode(word, confirmed: sawConnector || !codes.isEmpty, rates: context.rates) {
                    codes.append(code)
                } else if word != "currency" {
                    return nil
                }
            default:
                return nil
            }
        }
        guard let amount, let source = codes.first, codes.count <= 2 else { return nil }
        return CurrencyParse(amount: amount, source: source, target: codes.dropFirst().first)
    }

    private func currencyCode(_ word: String, confirmed: Bool, rates: CurrencyRateSnapshot?) -> String? {
        if let known = CalculatorCurrencies.knownAlias(word) { return known }
        guard confirmed, word.count == 3, word.allSatisfy(\.isLetter) else { return nil }
        let code = word.uppercased()
        guard let rates, rates.base == code || rates.rates[code] != nil else { return nil }
        return code
    }

    private func percentValue(
        _ value: Double,
        context: CalculatorContext,
        line: String,
        suffix: String = ""
    ) -> CalculatorEvaluation {
        guard value.isFinite else { return .invalid }
        let shown = format(value, context: context) + suffix
        return .value(CalculatorResult(displayText: shown, copyText: shown, context: line))
    }

    private func percentHint(_ tokens: [Tok]) -> String {
        if case .num(let value) = token(tokens, 1) { return plain(value) }
        if case .num(let value) = token(tokens, 0) { return plain(value) }
        return ""
    }

    private func taxWord(_ word: String?) -> String? {
        guard let word, ["vat", "gst", "tax", "tip"].contains(word) else { return nil }
        return word.uppercased()
    }

    // MARK: - Expression

    private enum Tok: Equatable {
        case num(Double)
        case word(String)
        case plus, minus, mul, div, pow, percent, lparen, rparen, comma
    }

    /// Keep decimal arithmetic beside the scientific approximation in the same parser.
    /// A Double alone cannot retain small addends beside a large integer.
    private struct ArithmeticValue {
        var approximate: Double
        var decimal: Decimal?

        init(_ approximate: Double, decimal: Decimal? = nil) {
            self.approximate = approximate
            self.decimal = decimal
        }

        var negated: Self { Self(-approximate, decimal: decimal.map { -$0 }) }

        var exactInteger: String? {
            guard var decimal else { return nil }
            var rounded = Decimal()
            NSDecimalRound(&rounded, &decimal, 0, .plain)
            guard decimal == rounded else { return nil }
            if decimal.isZero { return "0" }
            return NSDecimalString(&decimal, CalculatorEngine.decimalLocale)
        }

        func applying(_ operation: Tok, to other: Self) throws -> Self {
            let approximation: Double
            switch operation {
            case .plus: approximation = approximate + other.approximate
            case .minus: approximation = approximate - other.approximate
            case .mul: approximation = approximate * other.approximate
            case .div:
                guard other.approximate != 0 else { throw ParseError.invalid }
                approximation = approximate / other.approximate
            default: throw ParseError.invalid
            }
            guard var left = decimal, var right = other.decimal else { return Self(approximation) }
            var result = Decimal()
            let error: Decimal.CalculationError
            switch operation {
            case .plus: error = NSDecimalAdd(&result, &left, &right, .plain)
            case .minus: error = NSDecimalSubtract(&result, &left, &right, .plain)
            case .mul: error = NSDecimalMultiply(&result, &left, &right, .plain)
            case .div: error = NSDecimalDivide(&result, &left, &right, .plain)
            default: throw ParseError.invalid
            }
            // Recurring division follows the configured display precision. Other
            // arithmetic must not silently drop significant digits.
            if error == .overflow || error == .underflow { return Self(approximation) }
            guard error == .noError || (operation == .div && error == .lossOfPrecision) else {
                throw ParseError.invalid
            }
            return Self(NSDecimalNumber(decimal: result).doubleValue, decimal: result)
        }

        func raised(to exponent: Self) throws -> Self {
            let approximation = Foundation.pow(approximate, exponent.approximate)
            if var base = decimal, let power = Int(exactly: exponent.approximate), (0...128).contains(power) {
                var result = Decimal()
                let error = NSDecimalPower(&result, &base, power, .plain)
                if error == .noError { return Self(approximation, decimal: result) }
                if error == .lossOfPrecision { throw ParseError.invalid }
            }
            return Self(approximation)
        }
    }

    private static let decimalLocale = Locale(identifier: "en_US_POSIX")

    private static func exactDecimal(_ text: String) -> Decimal? {
        if let integer = Int64(text) { return Decimal(integer) }
        if let exponent = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            // Count the mantissa's significant digits, not the exponent spelling.
            guard let mantissa = exactDecimal(String(text[..<exponent])), !mantissa.isNaN else { return .nan }
            let value = Decimal(string: text, locale: decimalLocale)
            return value?.isNaN == false ? value : nil
        }
        // Decimal stores up to 38 significant digits. Reject truncated literals
        // rather than manufacturing an exact-looking answer from rounded input.
        var significantDigits = 0
        var trailingZeros = 0
        for byte in text.utf8 where byte != 46 {
            if byte == 48 {
                if significantDigits > 0 { trailingZeros += 1 }
            } else {
                significantDigits += trailingZeros + 1
                trailingZeros = 0
            }
        }
        guard significantDigits <= 38 else { return .nan }
        let value = Decimal(string: text, locale: decimalLocale)
        return value?.isNaN == false ? value : nil
    }

    private struct Parser {
        var tokens: [Tok]
        var index = 0
        var context: CalculatorContext
        var decimalLiterals: [Decimal?] = []
        var literalIndex = 0
        var nestingDepth = 0

        mutating func parse() throws -> ArithmeticValue {
            let value = try additive()
            guard current == nil, value.approximate.isFinite else { throw ParseError.invalid }
            return value
        }

        private var current: Tok? { index < tokens.count ? tokens[index] : nil }
        private mutating func advance() { index += 1 }

        private mutating func additive() throws -> ArithmeticValue {
            var value = try multiplicative()
            while true {
                switch current {
                case .plus:
                    advance()
                    value = try value.applying(.plus, to: multiplicative())
                case .minus:
                    advance()
                    value = try value.applying(.minus, to: multiplicative())
                default:
                    return value
                }
            }
        }

        private mutating func multiplicative() throws -> ArithmeticValue {
            var value = try unary()
            while true {
                switch current {
                case .mul:
                    advance()
                    value = try value.applying(.mul, to: unary())
                case .div:
                    advance()
                    let divisor = try unary()
                    value = try value.applying(.div, to: divisor)
                default:
                    guard isImplicitOperand(current) else { return value }
                    value = try value.applying(.mul, to: unary())
                }
            }
        }

        private mutating func unary() throws -> ArithmeticValue {
            // Every recursive grammar path enters unary. Flat operations do not retain
            // these frames, so long ordinary expressions keep their existing behavior.
            guard nestingDepth < 128 else { throw ParseError.invalid }
            nestingDepth += 1
            defer { nestingDepth -= 1 }
            switch current {
            case .plus:
                advance()
                return try unary()
            case .minus:
                advance()
                return try unary().negated
            default:
                return try exponent()
            }
        }

        private mutating func exponent() throws -> ArithmeticValue {
            var value = try postfix()
            if current == .pow {
                advance()
                value = try value.raised(to: unary())
            }
            return value
        }

        private mutating func postfix() throws -> ArithmeticValue {
            var value = try primary()
            while current == .percent {
                advance()
                value = try value.applying(.div, to: ArithmeticValue(100, decimal: 100))
            }
            return value
        }

        private func isImplicitOperand(_ token: Tok?) -> Bool {
            switch token {
            case .num, .lparen: return true
            case .word(let word): return ["pi", "e", "ans"].contains(word)
            default: return false
            }
        }

        private mutating func primary() throws -> ArithmeticValue {
            switch current {
            case .num(let value):
                advance()
                let decimal = literalIndex < decimalLiterals.count ? decimalLiterals[literalIndex] : nil
                literalIndex += 1
                guard decimal?.isNaN != true else { throw ParseError.invalid }
                return ArithmeticValue(value, decimal: decimal)
            case .word(let identifier):
                advance()
                if identifier == "pi" { return ArithmeticValue(.pi) }
                if identifier == "e" { return ArithmeticValue(M_E) }
                if identifier == "ans" {
                    guard let lastAnswer = context.lastAnswer else { throw ParseError.invalid }
                    return ArithmeticValue(lastAnswer)
                }
                guard current == .lparen else { throw ParseError.invalid }
                advance()
                let radians = nextArgumentContainsPi()
                let first = try additive()
                if current == .comma {
                    advance()
                    let second = try additive()
                    guard current == .rparen else { throw ParseError.invalid }
                    advance()
                    return ArithmeticValue(try apply(function: identifier, to: first.approximate, and: second.approximate))
                }
                guard current == .rparen else { throw ParseError.invalid }
                advance()
                if identifier == "abs" { return first.approximate < 0 ? first.negated : first }
                return ArithmeticValue(try apply(function: identifier, to: first.approximate, radians: radians))
            case .lparen:
                advance()
                let value = try additive()
                guard current == .rparen else { throw ParseError.invalid }
                advance()
                return value
            default:
                throw ParseError.invalid
            }
        }

        private func nextArgumentContainsPi() -> Bool {
            var depth = 0
            var cursor = index
            while cursor < tokens.count {
                switch tokens[cursor] {
                case .lparen:
                    depth += 1
                case .rparen:
                    if depth == 0 { return false }
                    depth -= 1
                case .word(let word) where word == "pi":
                    return true
                default:
                    break
                }
                cursor += 1
            }
            return false
        }

        private func apply(function: String, to value: Double, radians: Bool = false) throws -> Double {
            let result: Double
            switch function {
            case "sqrt": result = Foundation.sqrt(value)
            case "sin": result = trig(value, radians: radians) { Foundation.sin($0) }
            case "cos": result = trig(value, radians: radians) { Foundation.cos($0) }
            case "tan": result = trig(value, radians: radians) { Foundation.tan($0) }
            case "asin": result = inverseTrig(Foundation.asin(value), radians: radians)
            case "acos": result = inverseTrig(Foundation.acos(value), radians: radians)
            case "atan": result = inverseTrig(Foundation.atan(value), radians: radians)
            case "sind": result = Foundation.sin(value * .pi / 180)
            case "cosd": result = Foundation.cos(value * .pi / 180)
            case "tand": result = Foundation.tan(value * .pi / 180)
            case "log": result = Foundation.log10(value)
            case "ln": result = Foundation.log(value)
            case "abs": result = Swift.abs(value)
            case "floor": result = Foundation.floor(value)
            case "ceil": result = Foundation.ceil(value)
            case "round": result = Foundation.round(value)
            default: throw ParseError.invalid
            }
            guard result.isFinite else { throw ParseError.invalid }
            return result
        }

        private func trig(_ value: Double, radians: Bool, _ function: (Double) -> Double) -> Double {
            let radiansValue = radians ? value : value * .pi / 180
            return snap(function(radiansValue))
        }

        private func inverseTrig(_ radiansValue: Double, radians: Bool) -> Double {
            snap(radians ? radiansValue : radiansValue * 180 / .pi)
        }

        private func snap(_ value: Double) -> Double {
            let nearest = value.rounded()
            return abs(value - nearest) < 0.000_000_001 ? nearest : value
        }

        private func apply(function: String, to first: Double, and second: Double) throws -> Double {
            switch function {
            case "gcd":
                guard let result = CalculatorEngine.integerGCD(first, second) else { throw ParseError.invalid }
                return result
            case "lcm":
                guard let divisor = CalculatorEngine.integerGCD(first, second), divisor != 0 else { throw ParseError.invalid }
                return abs(first.rounded() * second.rounded()) / divisor
            case "mod":
                guard second != 0 else { throw ParseError.invalid }
                return first.truncatingRemainder(dividingBy: second)
            default:
                throw ParseError.invalid
            }
        }
    }

    private enum ParseError: Error { case invalid }

    private func evaluate(_ tokens: [Tok], context: CalculatorContext) -> Double? {
        var parser = Parser(tokens: tokens, context: context)
        return try? parser.parse().approximate
    }

    private static func integerGCD(_ first: Double, _ second: Double) -> Double? {
        guard abs(first.rounded() - first) < 0.000_001, abs(second.rounded() - second) < 0.000_001,
              let firstInteger = Int(exactly: first.rounded()),
              let secondInteger = Int(exactly: second.rounded()) else { return nil }
        var a = firstInteger.magnitude
        var b = secondInteger.magnitude
        while b != 0 {
            let remainder = a % b
            a = b
            b = remainder
        }
        return Double(a)
    }

    private func isConfident(_ query: String, tokens: [Tok]) -> Bool {
        if query.range(of: #"[0-9][eE][+-]?[0-9]"#, options: .regularExpression) != nil { return true }
        if tokens.contains(where: { [.plus, .mul, .div, .pow, .percent].contains($0) }) { return true }
        if query.range(of: #"[+*/×÷^%]"#, options: .regularExpression) != nil,
           query.rangeOfCharacter(from: .decimalDigits) != nil { return true }
        if query.range(of: #"[0-9)]\s*[+\-−*/×÷^%]\s*[0-9(]"#, options: .regularExpression) != nil { return true }
        let functions = ["sqrt", "sin", "cos", "tan", "asin", "acos", "atan", "log", "ln", "abs", "floor", "ceil", "round", "sind", "cosd", "tand", "gcd", "lcm", "mod"]
        if tokens.contains(where: { token in
            if case .word(let word) = token { return functions.contains(word) }
            return false
        }) { return true }
        if tokens.count >= 2, case .num = tokens[0], case .word(let word) = tokens[1], ["pi", "e"].contains(word) {
            return true
        }
        return false
    }

    private func isIncomplete(_ query: String, tokens: [Tok]) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = trimmed.unicodeScalars.last, CharacterSet(charactersIn: "+-−*/×÷^").contains(last) { return true }
        var balance = 0
        for token in tokens {
            if token == .lparen { balance += 1 }
            if token == .rparen {
                balance -= 1
                if balance < 0 { return false }
            }
        }
        if balance > 0 { return true }
        let lower = trimmed.lowercased()
        return lower.hasSuffix(" in") || lower.hasSuffix(" to") || lower.hasSuffix(" into")
    }

    // MARK: - Lexing

    private func lex(_ query: String, locale: Locale, decimalLiterals: inout [Decimal?]) -> [Tok] {
        let characters = Array(query)
        let decimal = Character(locale.decimalSeparator ?? ".")
        let grouping = Character(locale.groupingSeparator ?? ",")
        var tokens: [Tok] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isWhitespace { index += 1; continue }
            if "$€£¥₹".contains(character) {
                tokens.append(.word(String(character)))
                index += 1
                continue
            }
            if let literal = readSpecialLiteral(characters, index: &index) {
                tokens.append(.word(literal))
                continue
            }
            if character.isNumber || character == decimal {
                guard let number = readNumber(characters, index: &index, decimal: decimal, grouping: grouping) else { return [.num(.nan)] }
                tokens.append(.num(number.value))
                var exact = number.decimal
                if let multiplier: Decimal = number.originalSuffix == "M" ? 1_000_000
                    : number.originalSuffix == "B" ? 1_000_000_000
                    : number.gluedSuffix == "k" && CalculatorLexicon.unit(named: "k") == nil ? 1_000 : nil, let decimal = exact {
                    exact = decimal * multiplier
                }
                decimalLiterals.append(exact)
                if number.gluedSuffix != nil, let suffix = number.gluedSuffix {
                    appendSuffix(suffix, original: number.originalSuffix, to: &tokens)
                }
                continue
            }
            if character.isLetter || character == "°" {
                let start = index
                index += 1
                while index < characters.count {
                    let next = characters[index]
                    if next.isLetter || next == "°" || next.isNumber { index += 1; continue }
                    if next == "/", index + 1 < characters.count, characters[index + 1].isLetter { index += 1; continue }
                    break
                }
                let word = String(characters[start..<index])
                if word.contains(":"), word.split(separator: ":").count == 2 {
                    tokens.append(.word(word.lowercased()))
                } else {
                    tokens.append(.word(CalculatorLexicon.normalize(word)))
                }
                continue
            }
            switch character {
            case "+": tokens.append(.plus)
            case "-", "−": tokens.append(.minus)
            case "*", "×": tokens.append(.mul)
            case "/", "÷": tokens.append(.div)
            case "^": tokens.append(.pow)
            case "%": tokens.append(.percent)
            case "(": tokens.append(.lparen)
            case ")": tokens.append(.rparen)
            case ",": tokens.append(.comma)
            default: return []
            }
            index += 1
        }
        return rewriteWords(tokens)
    }

    private struct ScannedNumber {
        var value: Double
        var decimal: Decimal?
        var gluedSuffix: String?
        var originalSuffix: String
    }

    private func readNumber(
        _ characters: [Character],
        index: inout Int,
        decimal: Character,
        grouping: Character
    ) -> ScannedNumber? {
        if characters[index] == "0", index + 1 < characters.count, characters[index + 1] == "x" || characters[index + 1] == "X" {
            index += 2
            let start = index
            while index < characters.count, characters[index].isHexDigit { index += 1 }
            guard let value = Int(String(characters[start..<index]), radix: 16) else { return nil }
            return ScannedNumber(value: Double(value), decimal: Decimal(value), gluedSuffix: nil, originalSuffix: "")
        }
        if characters[index] == "0", index + 1 < characters.count, characters[index + 1] == "b" || characters[index + 1] == "B" {
            index += 2
            let start = index
            while index < characters.count, characters[index] == "0" || characters[index] == "1" { index += 1 }
            guard start < index, let value = Int(String(characters[start..<index]), radix: 2) else { return nil }
            return ScannedNumber(value: Double(value), decimal: Decimal(value), gluedSuffix: nil, originalSuffix: "")
        }
        let start = index
        var text = ""
        var sawDecimal = false
        while index < characters.count {
            let next = characters[index]
            if next.isNumber {
                text.append(next)
                index += 1
                continue
            }
            if next == grouping, grouping != decimal, index + 3 < characters.count,
               characters[(index + 1)...(index + 3)].allSatisfy(\.isNumber),
               index + 4 >= characters.count || !characters[index + 4].isNumber {
                index += 4
                text.append(contentsOf: characters[(index - 3)..<index])
                continue
            }
            if next == decimal, !sawDecimal {
                sawDecimal = true
                text.append(".")
                index += 1
                continue
            }
            break
        }
        guard let mantissa = Double(text), start < index else { return nil }
        if index < characters.count, characters[index] == "e" || characters[index] == "E" {
            var exponentEnd = index + 1
            if exponentEnd < characters.count, characters[exponentEnd] == "+" || characters[exponentEnd] == "-" {
                exponentEnd += 1
            }
            let digitsStart = exponentEnd
            while exponentEnd < characters.count, characters[exponentEnd].isNumber { exponentEnd += 1 }
            if exponentEnd > digitsStart {
                text += String(characters[index..<exponentEnd])
                index = exponentEnd
                if index < characters.count {
                    let next = characters[index]
                    if next == decimal { return nil }
                    if (next == "e" || next == "E"), index + 1 < characters.count,
                       characters[index + 1].isNumber || characters[index + 1] == "+" || characters[index + 1] == "-" { return nil }
                }
                guard let value = Double(text), value.isFinite,
                      mantissa == 0 || value != 0 else { return nil }
            } else if digitsStart != index + 1 {
                return nil
            }
        }
        guard let value = Double(text), value.isFinite else { return nil }
        if index < characters.count, characters[index].isLetter {
            let suffixStart = index
            while index < characters.count, characters[index].isLetter { index += 1 }
            let original = String(characters[suffixStart..<index])
            return ScannedNumber(value: value, decimal: Self.exactDecimal(text), gluedSuffix: original.lowercased(), originalSuffix: original)
        }
        return ScannedNumber(value: value, decimal: Self.exactDecimal(text), gluedSuffix: nil, originalSuffix: "")
    }

    private func appendSuffix(_ suffix: String, original: String, to tokens: inout [Tok]) {
        if original.count == 1, original == "M" {
            if case .num(let value) = tokens.last {
                tokens[tokens.count - 1] = .num(value * 1_000_000)
                return
            }
        }
        if original.count == 1, original == "B" {
            if case .num(let value) = tokens.last {
                tokens[tokens.count - 1] = .num(value * 1_000_000_000)
                return
            }
        }
        if CalculatorLexicon.unit(named: suffix) != nil || suffix.contains("/") {
            tokens.append(.word(CalculatorLexicon.normalize(suffix)))
            return
        }
        if suffix == "k", case .num(let value) = tokens.last {
            tokens[tokens.count - 1] = .num(value * 1_000)
            return
        }
        tokens.append(.word(suffix))
    }

    private func rewriteWords(_ tokens: [Tok]) -> [Tok] {
        tokens.map { token in
            guard case .word(let word) = token else { return token }
            switch word {
            case "plus": return .plus
            case "minus": return .minus
            case "times", "x": return .mul
            case "over": return token
            default: return token
            }
        }
    }

    private func stripFiller(_ tokens: [Tok]) -> [Tok] {
        let filler: Set<String> = ["what", "is", "whats", "what's", "calculate", "convert", "how", "many", "much", "please", "the"]
        var index = 0
        while index < tokens.count {
            guard case .word(let word) = tokens[index], filler.contains(word) else { break }
            index += 1
        }
        return Array(tokens.dropFirst(index))
    }

    private func normalizeEquals(in rawQuery: String) -> (expression: String, explicitlyRequested: Bool)? {
        let equalsIndices = rawQuery.indices.filter { rawQuery[$0] == "=" }
        guard equalsIndices.count <= 1 else { return nil }
        guard let equalsIndex = equalsIndices.first else { return (rawQuery, false) }
        let before = rawQuery[..<equalsIndex]
        let after = rawQuery[rawQuery.index(after: equalsIndex)...]
        let beforeTrimmed = before.trimmingCharacters(in: .whitespacesAndNewlines)
        let afterTrimmed = after.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBoundary = beforeTrimmed.isEmpty || afterTrimmed.isEmpty
        let operators = CharacterSet(charactersIn: "+-−*/×÷^%")
        let isBesideOperator = beforeTrimmed.unicodeScalars.last.map(operators.contains) == true
            || afterTrimmed.unicodeScalars.first.map(operators.contains) == true
        guard isBoundary || isBesideOperator else { return nil }
        let expression = String(before + after).trimmingCharacters(in: .whitespacesAndNewlines)
        return (expression, true)
    }

    private func mightCalculate(_ raw: String) -> Bool {
        if raw.contains(where: \.isNumber) { return true }
        if raw.contains(where: { "$€£¥₹=(".contains($0) }) { return true }
        let hints: Set<String> = ["time", "today", "tomorrow", "yesterday", "now", "date", "days", "next", "unix", "timestamp", "start", "end", "this"]
        let words = raw.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return words.contains(where: { hints.contains($0) })
    }

    // MARK: - Formatting

    private func format(_ value: Double, context: CalculatorContext, maximumFractionDigits: Int? = nil) -> String {
        FormatterBox.shared.string(
            value,
            locale: context.locale,
            maximumSignificantDigits: context.maximumSignificantDigits,
            usesGroupingSeparator: context.usesGroupingSeparator,
            maximumFractionDigits: maximumFractionDigits
        )
    }

    private func formatTime(_ date: Date, zone: TimeZone, context: CalculatorContext) -> String {
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = zone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func formatDate(_ date: Date, context: CalculatorContext) -> String {
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = context.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func shortRateDate(_ providerDate: String, context: CalculatorContext) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: providerDate) else { return providerDate }
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.setLocalizedDateFormatFromTemplate("d MMM")
        return formatter.string(from: date)
    }

    private func plain(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1_000_000_000_000 { return String(Int(value)) }
        return String(value)
    }

    private func token(_ tokens: [Tok], _ index: Int) -> Tok? {
        tokens.indices.contains(index) ? tokens[index] : nil
    }

    private func word(_ tokens: [Tok], _ index: Int) -> String? {
        if case .word(let word) = token(tokens, index) { return word }
        return nil
    }

    private func durationSeconds(_ amount: Double, unitWord: String) -> Double? {
        switch unitWord {
        case "hour", "hours", "hr", "hrs", "h": return amount * 3_600
        case "minute", "minutes", "min", "mins": return amount * 60
        case "second", "seconds", "sec", "s": return amount
        case "day", "days": return amount * 86_400
        default: return nil
        }
    }

    private func dayWord(_ word: String) -> Int? {
        switch word {
        case "today", "now": return 0
        case "tomorrow": return 1
        case "yesterday": return -1
        default: return nil
        }
    }

    private func dateComponent(_ word: String) -> Calendar.Component? {
        switch word {
        case "day", "days": return .day
        case "week", "weeks": return .weekOfYear
        case "month", "months": return .month
        case "year", "years": return .year
        default: return nil
        }
    }

    private let months = [
        "jan": 1, "january": 1, "feb": 2, "february": 2, "mar": 3, "march": 3,
        "apr": 4, "april": 4, "may": 5, "jun": 6, "june": 6, "jul": 7, "july": 7,
        "aug": 8, "august": 8, "sep": 9, "sept": 9, "september": 9, "oct": 10, "october": 10,
        "nov": 11, "november": 11, "dec": 12, "december": 12
    ]

    private let weekdays = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7
    ]
}

private extension CalculatorContext {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        return calendar
    }

    var withoutGrouping: CalculatorContext {
        var copy = self
        copy.usesGroupingSeparator = false
        return copy
    }
}

private final class FormatterBox: @unchecked Sendable {
    static let shared = FormatterBox()
    private let lock = NSLock()
    private var storage: [Key: NumberFormatter] = [:]
    private var integerDigits: [String: [String]] = [:]
    private static let asciiDigits = (0...9).map(String.init)

    func string(
        _ value: Double,
        locale: Locale,
        maximumSignificantDigits: Int,
        usesGroupingSeparator: Bool,
        maximumFractionDigits: Int?
    ) -> String {
        let key = Key(
            locale: locale.identifier,
            digits: min(12, max(1, maximumSignificantDigits)),
            grouping: usesGroupingSeparator,
            fraction: maximumFractionDigits ?? -1
        )
        lock.lock()
        defer { lock.unlock() }
        let formatter = storage[key] ?? {
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .decimal
            formatter.usesGroupingSeparator = usesGroupingSeparator
            if let maximumFractionDigits {
                formatter.minimumFractionDigits = maximumFractionDigits
                formatter.maximumFractionDigits = maximumFractionDigits
            } else {
                formatter.maximumSignificantDigits = key.digits
                formatter.minimumSignificantDigits = 1
            }
            storage[key] = formatter
            return formatter
        }()
        let normalized = value == 0 ? 0.0 : value
        return formatter.string(from: NSNumber(value: normalized)) ?? String(normalized)
    }

    func integerString(_ integer: String, locale: Locale, usesGroupingSeparator: Bool) -> String {
        lock.lock()
        defer { lock.unlock() }
        let key = Key(locale: locale.identifier, digits: 0, grouping: true, fraction: 0)
        let formatter = storage[key] ?? {
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .decimal
            storage[key] = formatter
            return formatter
        }()
        let localizedDigits = integerDigits[locale.identifier] ?? {
            let digits = (0...9).map { value in
                let text = formatter.string(from: NSNumber(value: value)) ?? String(value)
                return String(text.dropFirst(formatter.positivePrefix.count).dropLast(formatter.positiveSuffix.count))
            }
            integerDigits[locale.identifier] = digits
            return digits
        }()
        let negative = integer.hasPrefix("-")
        var digits = integer.dropFirst(negative ? 1 : 0)
        var groups: [String] = []
        var width = max(1, formatter.groupingSize)
        while usesGroupingSeparator && digits.count > width {
            groups.append(String(digits.suffix(width)))
            digits = digits.dropLast(width)
            width = formatter.secondaryGroupingSize > 0 ? formatter.secondaryGroupingSize : width
        }
        groups.append(String(digits))
        let grouped = groups.reversed().joined(separator: usesGroupingSeparator ? formatter.groupingSeparator : "")
        let localized = localizedDigits == Self.asciiDigits ? grouped : grouped.map { character in
            character.wholeNumberValue.map { localizedDigits[$0] } ?? String(character)
        }.joined()
        return (negative ? formatter.negativePrefix : formatter.positivePrefix) + localized
            + (negative ? formatter.negativeSuffix : formatter.positiveSuffix)
    }

    private struct Key: Hashable {
        var locale: String
        var digits: Int
        var grouping: Bool
        var fraction: Int
    }
}
