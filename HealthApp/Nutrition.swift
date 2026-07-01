import Foundation

/// Shared formatter for the calories/fat/protein/carbs quartet that shows up
/// throughout the app for items, combo items, and combo totals.
struct Nutrition {
    static let defaultLabels = ["Cal", "Fat", "Pro", "Carb"]

    let calories: String
    let fat: String
    let protein: String
    let carbs: String

    var isEmpty: Bool {
        calories.isEmpty && fat.isEmpty && protein.isEmpty && carbs.isEmpty
    }

    func parts(labels: [String] = Nutrition.defaultLabels) -> [String] {
        zip(labels, [calories, fat, protein, carbs]).compactMap { label, value in
            value.isEmpty ? nil : "\(label) \(value)"
        }
    }

    func summary(labels: [String] = Nutrition.defaultLabels, separator: String = ", ") -> String? {
        let parts = parts(labels: labels)
        return parts.isEmpty ? nil : parts.joined(separator: separator)
    }
}
