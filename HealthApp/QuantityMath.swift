import Foundation

/// Shared parsing and formatting for user-entered quantities, which may be
/// plain numbers ("2.5"), simple fractions ("1/2"), or, in ingredient
/// strings, mixed numbers with a trailing unit ("1 1/2 cups").
enum QuantityMath {
    /// Parses a quantity field, accepting plain numbers ("5") or simple
    /// fractions ("1/2"). Falls back to 1 for empty/invalid input.
    static func parse(_ text: String) -> Double {
        let s = text.trimmingCharacters(in: .whitespaces)
        if let d = Double(s) { return d }
        if let frac = parseFraction(Substring(s)) { return frac }
        return 1
    }

    /// Splits an ingredient quantity like "1 1/2 cups" into its numeric value
    /// and trailing unit text. Handles mixed numbers ("1 1/2", "1 and 1/2",
    /// "1 & 1/2"), pure fractions, and decimals. Returns nil when the string
    /// doesn't start with a number.
    static func parseLeadingNumber(_ text: String) -> (Double, String)? {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let tokens = s.split(separator: " ", omittingEmptySubsequences: true)
        guard !tokens.isEmpty else { return nil }

        func unitAfter(_ tokenCount: Int) -> String {
            let consumed = tokens.prefix(tokenCount).map(String.init).joined(separator: " ")
            let rest = s.dropFirst(consumed.count).trimmingCharacters(in: .whitespaces)
            return rest
        }

        // "1 1/2 cups" — mixed number
        if tokens.count >= 2, let whole = Double(tokens[0]),
           whole.truncatingRemainder(dividingBy: 1) == 0,
           let frac = parseFraction(tokens[1]) {
            return (whole + frac, unitAfter(2))
        }
        // "1 and 1/2 cups" or "1 & 1/2 cups" — mixed number with conjunction
        if tokens.count >= 3, let whole = Double(tokens[0]),
           whole.truncatingRemainder(dividingBy: 1) == 0,
           (tokens[1] == "and" || tokens[1] == "&"),
           let frac = parseFraction(tokens[2]) {
            return (whole + frac, unitAfter(3))
        }
        // "1/2 cups" — pure fraction
        if let frac = parseFraction(tokens[0]) {
            return (frac, unitAfter(1))
        }
        // "2.5 cups" or "2 cups"
        if let val = Double(tokens[0]) {
            return (val, unitAfter(1))
        }
        return nil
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
