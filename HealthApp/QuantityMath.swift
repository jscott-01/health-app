import Foundation

/// Shared parsing and formatting for user-entered quantities, which may be
/// plain numbers ("2.5"), simple fractions ("1/2"), or, in ingredient
/// strings, mixed numbers with a trailing unit ("1 1/2 cups").
enum QuantityMath {
    /// Parses a quantity field, accepting plain numbers ("5") or simple
    /// fractions ("1/2"). Falls back to 1 for empty/invalid input, and holds
    /// the result to `maxQuantity`.
    static func parse(_ text: String) -> Double {
        let s = text.trimmingCharacters(in: .whitespaces)
        return limited(Double(s) ?? parseFraction(Substring(s)) ?? 1)
    }

    /// The largest serving or quantity kept, for the same reason as
    /// `Nutrition.maxValue`.
    static let maxQuantity = 9_999.0

    static func limited(_ quantity: Double) -> Double {
        quantity.isNaN ? 1 : min(max(quantity, -maxQuantity), maxQuantity)
    }

    /// Multiplies the amount an ingredient quantity starts with, keeping the
    /// rest of the text: "1 1/2 cups" doubled is "3 cups", "200g" is "400g",
    /// and "2 to 3 cups" is "4 to 6 cups". Text that doesn't start with an
    /// amount ("a pinch") comes back unchanged, as does everything at 1x.
    static func scale(_ text: String, by factor: Double) -> String {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard factor != 1, let first = leadingNumber(s[...]) else { return text }

        var amounts = [first.value]
        var joiner = ""
        var rest = first.rest
        if let match = rest.prefixMatch(of: #/\s*(?:-|–|—)\s*|\s+(?:to|or)\s+/#),
           let second = leadingNumber(rest[match.range.upperBound...]) {
            let isDash = !match.output.contains(where: \.isLetter)
            if isDash, second.value < 1, first.value >= 1, first.value == first.value.rounded() {
                // "1-1/2 cups" is one and a half, not a range.
                amounts = [first.value + second.value]
                rest = second.rest
            } else if !isDash || second.value <= first.value * 3 {
                amounts.append(second.value)
                joiner = String(match.output)
                rest = second.rest
            }
            // Otherwise a dash before a much larger number: "2 - 14 oz cans"
            // is two cans, so only the count is scaled.
        }
        // "2-inch piece" gives a size, not an amount.
        if rest.prefixMatch(of: #/-[A-Za-z]/#) != nil { return text }

        let scaled = amounts.map { $0 * factor }
        guard scaled.allSatisfy({ $0.isFinite && $0 < 1_000_000_000 }) else { return text }
        return scaled.map(formatAsFraction).joined(separator: joiner) + rest
    }

    private static let fractionSymbols: [Character: Double] = [
        "½": 1.0/2, "⅓": 1.0/3, "⅔": 2.0/3, "¼": 1.0/4, "¾": 3.0/4,
        "⅕": 1.0/5, "⅖": 2.0/5, "⅗": 3.0/5, "⅘": 4.0/5, "⅙": 1.0/6, "⅚": 5.0/6,
        "⅛": 1.0/8, "⅜": 3.0/8, "⅝": 5.0/8, "⅞": 7.0/8,
    ]

    /// The number at the very start of the text and what follows it: a
    /// decimal, a fraction ("1/2", "½"), or a mixed number ("1 1/2",
    /// "1 and 1/2", "1½"). A unit may touch it ("200g").
    private static func leadingNumber(_ s: Substring) -> (value: Double, rest: Substring)? {
        let value: Double
        let rest: Substring
        if let m = s.prefixMatch(of: #/(?:([0-9]+)\s+(?:(?:and|&)\s+)?)?([0-9]+)[\/⁄]([0-9]+)/#) {
            guard let top = Double(m.2), let bottom = Double(m.3), bottom != 0 else { return nil }
            value = (m.1.flatMap { Double($0) } ?? 0) + top / bottom
            rest = s[m.range.upperBound...]
        } else if let m = s.prefixMatch(of: #/(?:([0-9]+)\s*(?:(?:and|&)\s*)?)?([½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞])/#) {
            guard let symbol = m.2.first, let part = fractionSymbols[symbol] else { return nil }
            value = (m.1.flatMap { Double($0) } ?? 0) + part
            rest = s[m.range.upperBound...]
        } else if let m = s.prefixMatch(of: #/[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?|\.[0-9]+/#) {
            guard let number = Double(m.output.replacing(",", with: "")) else { return nil }
            value = number
            rest = s[m.range.upperBound...]
        } else {
            return nil
        }
        // More digits mean the number wasn't understood ("1,5"): leave it be.
        if rest.prefixMatch(of: #/[.,\/⁄]?[0-9]/#) != nil { return nil }
        return (value, rest)
    }

    /// Formats a value using the nearest common cooking fraction ("1 1/2"),
    /// falling back to one decimal place.
    static func formatAsFraction(_ value: Double) -> String {
        let whole = Int(value)
        let frac = value - Double(whole)

        if abs(frac) < 0.001 { return String(whole) }

        let commonFractions: [(Double, String)] = [
            (1.0/8, "1/8"), (1.0/4, "1/4"), (1.0/3, "1/3"), (3.0/8, "3/8"),
            (1.0/2, "1/2"), (5.0/8, "5/8"), (2.0/3, "2/3"), (3.0/4, "3/4"),
            (7.0/8, "7/8")
        ]
        for (fracVal, fracStr) in commonFractions {
            if abs(frac - fracVal) < 0.02 {
                return whole > 0 ? "\(whole) \(fracStr)" : fracStr
            }
        }

        return formatOneDecimal(value)
    }

    /// Rounds to one decimal place and drops a trailing ".0".
    static func formatOneDecimal(_ value: Double) -> String {
        let rounded = ((value * 10).rounded()) / 10
        return rounded.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(rounded))
            : String(format: "%.1f", rounded)
    }

    private static func parseFraction(_ t: Substring) -> Double? {
        let parts = t.split(separator: "/")
        guard parts.count == 2,
              let num = Double(parts[0]), let den = Double(parts[1]), den != 0
        else { return nil }
        return num / den
    }
}
