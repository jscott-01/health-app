import Foundation

/// Shared formatter for the calories/fat/protein/carbs quartet that shows up
/// throughout the app for items, combo items, and combo totals.
struct Nutrition {
    static let defaultLabels = ["Cal", "Fat", "Pro", "Carb", "Fiber"]

    let calories: String
    let fat: String
    let protein: String
    let carbs: String
    let fiber: String

    var isEmpty: Bool {
        calories.isEmpty && fat.isEmpty && protein.isEmpty && carbs.isEmpty && fiber.isEmpty
    }

    /// Carbs minus fiber, clamped at 0 — mirrors the backend's net_carbs calculation.
    var netCarbs: String {
        guard let carbsValue = Double(carbs) else { return "" }
        let fiberValue = Double(fiber) ?? 0
        let net = max(carbsValue - fiberValue, 0)
        return net.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(net)) : String(format: "%.1f", net)
    }

    func parts(labels: [String] = Nutrition.defaultLabels, netCarbsEnabled: Bool = false, displayFiberEnabled: Bool = true) -> [String] {
        let values = [calories, fat, protein, netCarbsEnabled ? netCarbs : carbs, displayFiberEnabled ? fiber : ""]
        let effectiveLabels = netCarbsEnabled
            ? labels.map { $0.contains("Carb") ? $0.replacingOccurrences(of: "Carb", with: "Net Carb") : $0 }
            : labels
        return zip(effectiveLabels, values).compactMap { label, value in
            value.isEmpty ? nil : "\(label) \(value)"
        }
    }

    func summary(labels: [String] = Nutrition.defaultLabels, separator: String = ", ", netCarbsEnabled: Bool = false, displayFiberEnabled: Bool = true) -> String? {
        let parts = parts(labels: labels, netCarbsEnabled: netCarbsEnabled, displayFiberEnabled: displayFiberEnabled)
        return parts.isEmpty ? nil : parts.joined(separator: separator)
    }
}
