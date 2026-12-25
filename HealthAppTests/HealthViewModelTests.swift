import XCTest
@testable import HealthApp

@MainActor
final class HealthViewModelTests: FakeServerTestCase {
    private func food(_ id: Int, archived: Bool = false, tags: String = "") -> String {
        """
        {"id": \(id), "title": "Food \(id)", "category": "Item", "breakfast": false, "lunch": false,
         "dinner": false, "snack": false, "archived": \(archived), "tags": [\(tags)],
         "created_at": "2026-06-01T08:00:00.123456"}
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

    // MARK: - Undo steps

    /// Two loaded foods, with food 1 already tagged "fruit".
    private func loadedViewModel() async -> HealthViewModel {
        let viewModel = HealthViewModel()
        FakeServer.update { $0.replies["/health"] = "[\(self.food(1, tags: "\"fruit\"")), \(self.food(2))]" }
        await viewModel.loadHealth()
        XCTAssertEqual(viewModel.healths.map(\.id), [1, 2])
        return viewModel
    }

    func testFailedDeleteLeavesNothingToUndo() async {
        let viewModel = await loadedViewModel()
        FakeServer.update { $0.failPaths = ["/health/1", "/health/2"] }
        await viewModel.deleteByIDs([1, 2])
        XCTAssertEqual(viewModel.healths.map(\.id), [1, 2])
        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertFalse(viewModel.canUndo)
    }

    func testFailedTagChangesLeaveNothingToUndo() async {
        let viewModel = await loadedViewModel()
        FakeServer.update { $0.failPaths = ["/health/1", "/health/2"] }
        await viewModel.addTags(["dairy"], toIDs: [1, 2])
        XCTAssertFalse(viewModel.canUndo)
        await viewModel.deleteTags(["fruit"])
        XCTAssertFalse(viewModel.canUndo)
        XCTAssertEqual(viewModel.healths.map(\.tags), [["fruit"], []])
    }

    /// Adding a tag the food already has changes nothing, so it must not add
    /// an undo step or throw away what could be redone.
    func testAddingATagAlreadyThereKeepsUndoAndRedo() async {
        let viewModel = await loadedViewModel()
        viewModel.move(from: IndexSet(integer: 0), to: 2)
        await viewModel.undo()
        XCTAssertTrue(viewModel.canRedo)
        await viewModel.addTags(["fruit"], toIDs: [1])
        XCTAssertFalse(viewModel.canUndo)
        XCTAssertTrue(viewModel.canRedo)
    }

    /// A failed add or edit changes nothing, so what could be redone still
    /// can be. One that works replaces it.
    func testOnlyASuccessfulAddOrEditClearsRedo() async {
        for isAdd in [true, false] {
            let viewModel = await loadedViewModel()
            viewModel.move(from: IndexSet(integer: 0), to: 2)
            await viewModel.undo()
            XCTAssertTrue(viewModel.canRedo)

            let first = viewModel.healths[0]
            let path = isAdd ? "/health" : "/health/1"
            func save() async -> String? {
                isAdd ? await viewModel.addHealth(NewHealthItem(first))
                    : await viewModel.rename(first, values: NewHealthItem(first))
            }

            FakeServer.update { $0.failPaths = [path] }
            let failure = await save()
            XCTAssertNotNil(failure)
            XCTAssertTrue(viewModel.canRedo)
            XCTAssertFalse(viewModel.canUndo)

            FakeServer.update {
                $0.failPaths = []
                $0.replies[path] = self.food(isAdd ? 3 : 1)
            }
            let success = await save()
            XCTAssertNil(success)
            XCTAssertFalse(viewModel.canRedo)
            XCTAssertTrue(viewModel.canUndo)
        }
    }

    /// When only some foods in a batch fail, one undo reverses the rest.
    func testUndoReversesAPartlyFailedDelete() async {
        let viewModel = await loadedViewModel()
        FakeServer.update {
            $0.failPaths = ["/health/1"]
            $0.replies["/health/2"] = #"{"archived": true}"#
        }
        await viewModel.deleteByIDs([1, 2])
        XCTAssertEqual(viewModel.healths.map(\.id), [1])
        XCTAssertTrue(viewModel.canUndo)

        FakeServer.update {
            $0.failPaths = []
            $0.replies["/health/2"] = self.food(2)
        }
        await viewModel.undo()
        XCTAssertEqual(viewModel.healths.map(\.id), [1, 2])
        XCTAssertFalse(viewModel.canUndo)
    }

    func testUndoReversesATagChange() async {
        let viewModel = await loadedViewModel()
        FakeServer.update { $0.replies["/health/2"] = self.food(2, tags: "\"dairy\"") }
        await viewModel.addTags(["dairy"], toIDs: [2])
        XCTAssertEqual(viewModel.healths[1].tags, ["dairy"])

        FakeServer.update { $0.replies["/health/2"] = self.food(2) }
        await viewModel.undo()
        XCTAssertEqual(viewModel.healths[1].tags, [])
        XCTAssertFalse(viewModel.canUndo)
    }
}
