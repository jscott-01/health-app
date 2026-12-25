import XCTest
@testable import HealthApp

/// Editing meal slots. Every operation must treat a slot's foods and its
/// one-off entries as one.
@MainActor
final class CalendarSlotTests: FakeServerTestCase {
    private let coordinator = MealPlanningCoordinator()

    override func tearDown() async throws {
        await finishSaving(coordinator)
        try await super.tearDown()
    }
    private var week: [Date] { (0..<7).map(day) }

    private var both: MealSlotKey { slot(0, 0) }
    private var foodOnly: MealSlotKey { slot(0, 1) }
    private var entryOnly: MealSlotKey { slot(1, 0) }

    override func setUp() async throws {
        try await super.setUp()
        await coordinator.loadCalendarWindow(around: monday)
        coordinator.updateSlot(both) { $0.foods = [1: 2]; $0.entries = [MealEntry(name: "soup")] }
        coordinator.updateSlot(foodOnly) { $0.foods = [2: 1] }
        coordinator.updateSlot(entryOnly) { $0.entries = [MealEntry(name: "cake")] }
    }

    private func assertSlot(
        _ key: MealSlotKey, foods: [Int: Double] = [:], entries: [String] = [],
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let contents = coordinator.contents(of: key)
        XCTAssertEqual(contents.foods, foods, file: file, line: line)
        XCTAssertEqual(contents.entries.map(\.name), entries, file: file, line: line)
    }

    func testSwapUndoAndRedo() {
        XCTAssertTrue(coordinator.swapSlots(both, entryOnly))
        assertSlot(both, entries: ["cake"])
        assertSlot(entryOnly, foods: [1: 2], entries: ["soup"])
        coordinator.undoCalendar()
        assertSlot(both, foods: [1: 2], entries: ["soup"])
        assertSlot(entryOnly, entries: ["cake"])
        coordinator.redoCalendar()
        assertSlot(both, entries: ["cake"])
    }

    func testSwapIntoAnEmptySlotLeavesTheSourceEmpty() {
        XCTAssertTrue(coordinator.swapSlots(both, slot(3, 3)))
        XCTAssertNil(coordinator.slots[both])
        assertSlot(slot(3, 3), foods: [1: 2], entries: ["soup"])
    }

    func testASwapWithNothingToMoveAddsNoUndoStep() {
        XCTAssertFalse(coordinator.swapSlots(slot(5, 0), slot(5, 1)))
        XCTAssertFalse(coordinator.swapSlots(both, both))
        XCTAssertFalse(coordinator.canUndoCalendar)
    }

    func testOneCopiedSlotFillsEverySelectedSlot() {
        coordinator.toggleSlot(both)
        coordinator.copySelectedSlots()
        coordinator.toggleGroup([slot(4, 0), slot(5, 0)])
        coordinator.pasteClipboard(within: week)
        assertSlot(slot(4, 0), foods: [1: 2], entries: ["soup"])
        assertSlot(slot(5, 0), foods: [1: 2], entries: ["soup"])
        let ids = [both, slot(4, 0), slot(5, 0)].map { coordinator.contents(of: $0).entries[0].id }
        XCTAssertEqual(Set(ids).count, 3, "each pasted entry needs its own id")
        XCTAssertTrue(coordinator.selectedSlots.isEmpty)
        XCTAssertTrue(coordinator.copiedSlots.isEmpty)

        coordinator.undoCalendar()
        XCTAssertNil(coordinator.slots[slot(4, 0)])
        XCTAssertNil(coordinator.slots[slot(5, 0)])
    }

    func testAPatternKeepsItsLayoutAndItsGaps() {
        let gap = slot(1, 1)
        coordinator.toggleGroup([both, foodOnly, entryOnly, gap])
        coordinator.copySelectedSlots()
        coordinator.updateSlot(slot(5, 1)) { $0.foods = [9: 1] }
        coordinator.toggleSlot(slot(4, 0))
        coordinator.pasteClipboard(within: week)
        assertSlot(slot(4, 0), foods: [1: 2], entries: ["soup"])
        assertSlot(slot(4, 1), foods: [2: 1])
        assertSlot(slot(5, 0), entries: ["cake"])
        XCTAssertNil(coordinator.slots[slot(5, 1)], "the copied gap clears its target")
    }

    func testAPatternIsClippedAtTheWeekAndColumnEdges() {
        coordinator.toggleGroup([both, foodOnly, entryOnly])
        coordinator.copySelectedSlots()
        let before = coordinator.slots.count
        coordinator.toggleSlot(slot(6, 3))
        coordinator.pasteClipboard(within: week)
        XCTAssertEqual(coordinator.slots.count, before + 1)
        assertSlot(slot(6, 3), foods: [1: 2], entries: ["soup"])
    }

    func testClearEmptiesTheSelectedSlots() {
        coordinator.toggleGroup([both, foodOnly])
        coordinator.clearSelectedSlots()
        XCTAssertEqual(Array(coordinator.slots.keys), [entryOnly])
    }

    func testARemovedColumnStaysEmptyWhenAddedBack() {
        coordinator.addMealColumn(to: week)
        XCTAssertEqual(coordinator.mealColumnCount(for: week), 5)
        coordinator.updateSlot(slot(2, 4)) { $0.foods = [3: 1]; $0.entries = [MealEntry(name: "tea")] }
        coordinator.removeLastMealColumn(from: week)
        coordinator.addMealColumn(to: week)
        XCTAssertNil(coordinator.slots[slot(2, 4)])
    }

    func testColumnsStayBetweenOneAndTheMaximum() {
        for _ in 0..<12 { coordinator.addMealColumn(to: week) }
        XCTAssertEqual(coordinator.mealColumnCount(for: week), MealPlanningCoordinator.maxMealColumns)
        for _ in 0..<12 { coordinator.removeLastMealColumn(from: week) }
        XCTAssertEqual(coordinator.mealColumnCount(for: week), 1)
    }

    func testAssigningAddsToWhatTheSlotHolds() {
        coordinator.selectedFoodIDs = [1, 7]
        coordinator.selectedFoodServings = [1: "3"]
        coordinator.toggleSlot(both)
        coordinator.attemptAssign()
        assertSlot(both, foods: [1: 5, 7: 1], entries: ["soup"])
    }

    /// Selecting a food offers every visible row's default again, including
    /// rows a search hid and brought back. Servings already typed must win.
    func testTypedServingsAreNotReplacedByTheDefault() {
        coordinator.selectedFoodIDs = [7, 8]
        coordinator.selectedFoodServings[7] = "3"
        coordinator.fillInServings(for: 7, default: "1")
        coordinator.fillInServings(for: 8, default: "1/2")
        coordinator.toggleSlot(slot(3, 0))
        coordinator.attemptAssign()
        assertSlot(slot(3, 0), foods: [7: 3, 8: 0.5])
        XCTAssertTrue(coordinator.selectedFoodServings.isEmpty)
    }

    func testTheSaveHoldsBothKindsAndNoEmptiedSlots() async throws {
        coordinator.updateSlot(foodOnly) { $0.foods = [:] }
        coordinator.updateSlot(entryOnly) { $0.entries = [] }
        XCTAssertEqual(Array(coordinator.slots.keys), [both])
        await coordinator.flushPendingSave()

        struct Saved: Decodable { let slots: [CalendarSlotDTO] }
        let saved = try JSONDecoder().decode(Saved.self, from: FakeServer.state.lastPutBody).slots
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.date, "2026-06-01")
        XCTAssertEqual(saved.first?.foods, [1: 2])
        XCTAssertEqual(saved.first?.entries.map(\.name), ["soup"])
    }
}
