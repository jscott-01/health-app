import Foundation

/// Shared formatter for the calories/fat/protein/carbs quartet that shows up
/// throughout the app for items, combo items, and combo totals.
/// nil means unknown/not entered — distinct from an explicit 0.
struct Nutrition {
    static let defaultLabels = ["Cal", "Fat", "Pro", "Carb", "Fiber", "Sugar"]

    let calories: Double?
    let fat: Double?
    let protein: Double?
    let carbs: Double?
    let fiber: Double?
    let sugar: Double?

    init(calories: Double?, fat: Double?, protein: Double?, carbs: Double?, fiber: Double?, sugar: Double?) {
        self.calories = calories
        self.fat = fat
        self.protein = protein
        self.carbs = carbs
        self.fiber = fiber
        self.sugar = sugar
    }

    /// From form text-field state: empty or non-numeric text means unknown.
    init(calories: String, fat: String, protein: String, carbs: String, fiber: String, sugar: String) {
        self.init(
            calories: Self.fieldValue(calories),
            fat: Self.fieldValue(fat),
            protein: Self.fieldValue(protein),
            carbs: Self.fieldValue(carbs),
            fiber: Self.fieldValue(fiber),
            sugar: Self.fieldValue(sugar)
        )
    }

    var isEmpty: Bool {
        calories == nil && fat == nil && protein == nil && carbs == nil && fiber == nil && sugar == nil
    }

    /// Carbs minus fiber, clamped at 0 — mirrors the backend's net_carbs calculation.
    var netCarbs: Double? {
        guard let carbs else { return nil }
        return max(carbs - (fiber ?? 0), 0)
    }

    /// Display text for a nutrition value outside the entry form: rounded to
    /// a whole number, since the figures are estimates. Rounding happens
    /// here, at display time, so totals are still summed from exact values.
    static func displayText(_ value: Double) -> String {
        String(Int(value.rounded()))
    }

    /// `exact` keeps one decimal place instead of rounding to whole numbers;
    /// the entry form uses it so a typed 0.4 doesn't read back as 0.
    func parts(labels: [String] = Nutrition.defaultLabels, netCarbsEnabled: Bool = false, exact: Bool = false) -> [String] {
        let values = [calories, fat, protein, netCarbsEnabled ? netCarbs : carbs, fiber, sugar]
        let effectiveLabels = netCarbsEnabled
            ? labels.map { $0.contains("Carb") ? $0.replacingOccurrences(of: "Carb", with: "Net Carb") : $0 }
            : labels
        return zip(effectiveLabels, values).compactMap { label, value in
            value.map { "\(label) \(exact ? QuantityMath.formatOneDecimal($0) : Nutrition.displayText($0))" }
        }
    }

    func summary(labels: [String] = Nutrition.defaultLabels, separator: String = ", ", netCarbsEnabled: Bool = false, exact: Bool = false) -> String? {
        let parts = parts(labels: labels, netCarbsEnabled: netCarbsEnabled, exact: exact)
        return parts.isEmpty ? nil : parts.joined(separator: separator)
    }

    /// The largest nutrition value kept. Far above any real one, and small
    /// enough that totals stay within Int, which the formatters convert to:
    /// that conversion crashes past about 19 digits. Applied wherever a value
    /// enters the app, so the formatters don't each have to check.
    static let maxValue = 99_999.0

    static func limited(_ value: Double?) -> Double? {
        guard let value, !value.isNaN else { return nil }
        return min(max(value, -maxValue), maxValue)
    }

    /// Parses a nutrition text field: empty or non-numeric → nil (unknown).
    static func fieldValue(_ text: String) -> Double? {
        limited(Double(text.trimmingCharacters(in: .whitespaces)))
    }

    /// Formats a nutrition value for a text field, preserving precision:
    /// nil → "", whole numbers without the trailing ".0".
    static func fieldText(_ value: Double?) -> String {
        guard let value = limited(value) else { return "" }
        return value.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(value))
            : String(value)
    }
}

extension KeyedDecodingContainer {
    /// Decodes a nutrition value, held to `Nutrition.maxValue`.
    func decodeNutrition(forKey key: Key) throws -> Double? {
        Nutrition.limited(try decodeIfPresent(Double.self, forKey: key))
    }
}
