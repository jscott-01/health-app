import XCTest
@testable import HealthApp

@MainActor
final class HealthViewModelTests: FakeServerTestCase {
    private func food(_ id: Int, archived: Bool) -> String {
        """
        {"id": \(id), "title": "Food \(id)", "category": "Item", "breakfast": false, "lunch": false,
         "dinner": false, "snack": false, "archived": \(archived), "created_at": "2026-06-01T08:00:00.123456"}
        """
    }

    /// Meals keep a deleted food's id, so the lookup must cover archived foods
    /// too, and follow a food that moves between the lists on a reload.
    func testMealsCanLookUpArchivedFoods() async {
        let viewModel = HealthViewModel()
        FakeServer.update { $0.replies["/health"] = "[\(self.food(1, archived: false)), \(self.food(2, archived: true))]" }
        await viewModel.loadHealth()
        XCTAssertEqual(viewModel.healths.map(\.id), [1])
        XCTAssertEqual(viewModel.foodsByID[2]?.title, "Food 2")

        FakeServer.update { $0.replies["/health"] = "[\(self.food(1, archived: true)), \(self.food(2, archived: false))]" }
        await viewModel.loadHealth()
        XCTAssertEqual(viewModel.healths.map(\.id), [2])
        XCTAssertEqual(viewModel.foodsByID.count, 2)
        XCTAssertEqual(viewModel.foodsByID[1]?.archived, true)
        XCTAssertEqual(viewModel.foodsByID[2]?.archived, false)
    }
}
