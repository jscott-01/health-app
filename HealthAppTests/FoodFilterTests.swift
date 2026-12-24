import XCTest
@testable import HealthApp

final class FoodFilterTests: XCTestCase {
    private var foods: [HealthItem] = []

    override func setUpWithError() throws {
        foods = [
            try food(1, "Oats", meals: ["breakfast"], staple: true, tags: ["quick"]),
            try food(2, "Tomato Soup", meals: ["lunch", "dinner"], tags: ["quick", "veg"]),
            try food(3, "Steak", meals: ["dinner"], staple: true),
            try food(4, "Apple", meals: ["snack"], tags: ["veg"]),
            try food(5, "Water"),
        ]
    }

    private func food(
        _ id: Int, _ title: String, meals: Set<String> = [], staple: Bool = false, tags: [String] = []
    ) throws -> HealthItem {
        let json: [String: Any] = [
            "id": id, "title": title, "category": "Item", "staple": staple, "tags": tags, "created_at": 0,
            "breakfast": meals.contains("breakfast"), "lunch": meals.contains("lunch"),
            "dinner": meals.contains("dinner"), "snack": meals.contains("snack"),
        ]
        return try JSONDecoder().decode(HealthItem.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func ids(_ filter: FoodFilter) -> [Int] {
        foods.filter(filter.matches).map(\.id)
    }

    func testAnEmptyFilterMatchesEverything() {
        XCTAssertTrue(FoodFilter().isEmpty)
        XCTAssertEqual(ids(FoodFilter()), [1, 2, 3, 4, 5])
    }

    func testEachMealMatchesItsOwnFoods() {
        XCTAssertEqual(ids(FoodFilter(meals: [.breakfast])), [1])
        XCTAssertEqual(ids(FoodFilter(meals: [.lunch])), [2])
        XCTAssertEqual(ids(FoodFilter(meals: [.dinner])), [2, 3])
        XCTAssertEqual(ids(FoodFilter(meals: [.snack])), [4])
    }

    func testSeveralMealsOrTagsMatchAnyOfThem() {
        XCTAssertEqual(ids(FoodFilter(meals: [.breakfast, .dinner])), [1, 2, 3])
        XCTAssertEqual(ids(FoodFilter(tags: ["quick", "veg"])), [1, 2, 4])
    }

    func testTheStarNarrowsMealsButMatchesEveryStapleAlone() {
        XCTAssertEqual(ids(FoodFilter(staplesOnly: true)), [1, 3])
        XCTAssertEqual(ids(FoodFilter(meals: [.dinner], staplesOnly: true)), [3])
    }

    func testSearchIgnoresCaseAndCombinesWithTheRest() {
        XCTAssertEqual(ids(FoodFilter(searchText: "soup")), [2])
        XCTAssertEqual(ids(FoodFilter(meals: [.lunch], tags: ["veg"], searchText: "TOM")), [2])
        XCTAssertEqual(ids(FoodFilter(meals: [.snack], tags: ["veg"], searchText: "tom")), [])
    }

    func testClearingMealFiltersKeepsTagsAndSearch() {
        var filter = FoodFilter(staplesOnly: true, tags: ["veg"], searchText: "a")
        filter.toggle(.lunch)
        filter.toggle(.dinner)
        filter.toggle(.lunch)
        XCTAssertEqual(filter.meals, [.dinner])
        XCTAssertTrue(filter.hasMealFilters)
        filter.clearMealFilters()
        XCTAssertFalse(filter.hasMealFilters)
        XCTAssertEqual(filter, FoodFilter(tags: ["veg"], searchText: "a"))
        XCTAssertFalse(filter.isEmpty, "a list still narrowed by tag or search can't be reordered")
    }
}
