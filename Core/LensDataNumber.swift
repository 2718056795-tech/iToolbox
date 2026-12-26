import Foundation

enum LensDataNumber {
    /// Rounds to at most `digits` significant figures for the surface table.
    static func compact(_ value: Double?, digits: Int = 5) -> String {
        guard let value, value.isFinite, value != 0 else { return special(value) }
        let precision = min(max(digits, 1), formats.count)
        let format = formats[precision - 1]
        let magnitude = abs(value)
        if magnitude < 0.0001 || magnitude >= format.scientificThreshold {
            return value.formatted(format.scientific).lowercased()
        }
        return value.formatted(format.decimal)
    }

    /// Uses Swift's shortest lossless representation for the surface details.
    static func precise(_ value: Double?) -> String {
        guard let value, value.isFinite, value != 0 else { return special(value) }
        let text = String(value)
        if text.hasSuffix(".0") { return String(text.dropLast(2)) }
        if let exponent = text.range(of: "e+") {
            return text.replacingCharacters(in: exponent, with: "e")
        }
        return text
    }

    private static func special(_ value: Double?) -> String {
        if value?.isNaN == true { return "NaN" }
        if value == 0 { return "0" }
        return OpticsDocument.number(value)
    }

    private static let formats: [(
        decimal: FloatingPointFormatStyle<Double>,
        scientific: FloatingPointFormatStyle<Double>,
        scientificThreshold: Double
    )] = {
        let locale = Locale(identifier: "en_US_POSIX")
        return (1...17).map { digits in
            let style = FloatingPointFormatStyle<Double>.number
                .locale(locale)
                .grouping(.never)
                .precision(.significantDigits(1...digits))
            // Show the exponent when rounding carries into an extra integer digit.
            return (style, style.notation(.scientific), pow(10, Double(digits)) - 0.5)
        }
    }()
}
