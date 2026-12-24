import Foundation

/// What the food list is narrowed to. One value, so the Food tab can set the
/// whole filter aside and bring it back in one step.
struct FoodFilter: Equatable {
    enum Meal: String, CaseIterable {
        case breakfast = "Breakfast", lunch = "Lunch", dinner = "Dinner", snack = "Snack"
    }

    var meals: Set<Meal> = []
    var staplesOnly = false
    var tags: Set<String> = []
    var searchText = ""

    var isEmpty: Bool { self == FoodFilter() }

    /// Whether any of the filter bar's circles (the meals and the star) is on.
    var hasMealFilters: Bool { !meals.isEmpty || staplesOnly }

    mutating func toggle(_ meal: Meal) {
        if meals.remove(meal) == nil { meals.insert(meal) }
    }

    mutating func clearMealFilters() {
        meals.removeAll()
        staplesOnly = false
    }

    /// A food passes with any one of the chosen meals and any one of the
    /// chosen tags. The star narrows the chosen meals (Dinner + star = starred
    /// dinners) rather than adding to them; alone it matches every staple.
    func matches(_ food: HealthItem) -> Bool {
        (meals.isEmpty || meals.contains { Self.isFood(food, for: $0) })
            && (!staplesOnly || food.staple)
            && (tags.isEmpty || !tags.isDisjoint(with: food.tags))
            && (searchText.isEmpty || food.title.localizedCaseInsensitiveContains(searchText))
    }

    private static func isFood(_ food: HealthItem, for meal: Meal) -> Bool {
        switch meal {
        case .breakfast: food.breakfast
        case .lunch: food.lunch
        case .dinner: food.dinner
        case .snack: food.snack
        }
    }
}
