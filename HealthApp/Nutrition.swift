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

    func parts(labels: [String] = Nutrition.defaultLabels, netCarbsEnabled: Bool = false, displayFiberEnabled: Bool = true, displaySugarEnabled: Bool = true) -> [String] {
        let values = [calories, fat, protein, netCarbsEnabled ? netCarbs : carbs, displayFiberEnabled ? fiber : nil, displaySugarEnabled ? sugar : nil]
        let effectiveLabels = netCarbsEnabled
            ? labels.map { $0.contains("Carb") ? $0.replacingOccurrences(of: "Carb", with: "Net Carb") : $0 }
            : labels
        return zip(effectiveLabels, values).compactMap { label, value in
            value.map { "\(label) \(QuantityMath.formatOneDecimal($0))" }
        }
    }

    func summary(labels: [String] = Nutrition.defaultLabels, separator: String = ", ", netCarbsEnabled: Bool = false, displayFiberEnabled: Bool = true, displaySugarEnabled: Bool = true) -> String? {
        let parts = parts(labels: labels, netCarbsEnabled: netCarbsEnabled, displayFiberEnabled: displayFiberEnabled, displaySugarEnabled: displaySugarEnabled)
        return parts.isEmpty ? nil : parts.joined(separator: separator)
    }

    /// Parses a nutrition text field: empty or non-numeric → nil (unknown).
    static func fieldValue(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces))
    }

    /// Formats a nutrition value for a text field, preserving precision:
    /// nil → "", whole numbers without the trailing ".0".
    static func fieldText(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(value))
            : String(value)
    }
}
