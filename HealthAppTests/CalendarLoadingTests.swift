import XCTest
@testable import HealthApp

/// Loading and saving the calendar's window: no edit may be lost, and a week
/// can't be changed until it has loaded.
@MainActor
final class CalendarLoadingTests: FakeServerTestCase {
    private let coordinator = MealPlanningCoordinator()

    override func tearDown() async throws {
        await finishSaving(coordinator)
        try await super.tearDown()
    }

    func testNothingCanBeSelectedBeforeTheFirstLoad() {
        coordinator.toggleSlot(slot(0, 0))
        coordinator.toggleGroup([slot(0, 0), slot(1, 0)])
        coordinator.addMealColumn(to: [monday])
        XCTAssertFalse(coordinator.isLoaded(monday))
        XCTAssertTrue(coordinator.selectedSlots.isEmpty)
        XCTAssertEqual(coordinator.mealColumnCount(for: [monday]), 4)
    }

    func testAFailedLoadKeepsTheWeekBlockedUntilARetryWorks() async {
        FakeServer.update { $0.failGets = true }
        await coordinator.loadCalendarWindow(around: monday)
        XCTAssertFalse(coordinator.isLoaded(monday))
        XCTAssertFalse(coordinator.isLoadingWindow)
        XCTAssertNotNil(coordinator.syncError)

        FakeServer.update { $0.failGets = false }
        await coordinator.loadCalendarWindow(around: monday)
        coordinator.toggleSlot(slot(0, 0))
        XCTAssertNil(coordinator.syncError)
        XCTAssertEqual(coordinator.selectedSlots, [slot(0, 0)])
    }

    func testTheWindowReachesTwoWeeksEitherSide() async {
        await coordinator.loadCalendarWindow(around: monday)
        XCTAssertFalse(coordinator.isLoaded(day(-15)))
        XCTAssertTrue(coordinator.isLoaded(day(-14)))
        XCTAssertTrue(coordinator.isLoaded(day(20)))
        XCTAssertFalse(coordinator.isLoaded(day(21)))
    }

    /// A week at the window's edge is loaded, but moving to it fetches a new
    /// window. An edit made meanwhile isn't in that reply.
    func testAnEditMadeDuringAFetchIsSavedAndFetchedAgain() async throws {
        await coordinator.loadCalendarWindow(around: monday)
        let gate = DispatchSemaphore(value: 0)
        FakeServer.update { $0.gate = gate; $0.requests = [] }
        let load = Task { await coordinator.loadCalendarWindow(around: day(14)) }
        defer { gate.signal() }
        try await wait { FakeServer.state.requests == ["GET"] }
        XCTAssertTrue(coordinator.isLoaded(day(14)))
        XCTAssertTrue(coordinator.isLoadingWindow)

        coordinator.updateSlot(slot(14, 0)) { $0.foods = [1: 1] }
        FakeServer.update { $0.gate = nil }
        gate.signal()
        await load.value
        XCTAssertEqual(FakeServer.state.requests, ["GET", "PUT", "GET"])
        XCTAssertFalse(coordinator.isLoadingWindow)
    }

    func testTheLatestWeekAskedForWins() async throws {
        let gate = DispatchSemaphore(value: 0)
        FakeServer.update { $0.gate = gate }
        let first = Task { await coordinator.loadCalendarWindow(around: day(70)) }
        defer { gate.signal() }
        try await wait { FakeServer.state.requests.count == 1 }
        let second = Task { await coordinator.loadCalendarWindow(around: day(140)) }
        // Let the second load start before the first one's reply arrives.
        try await Task.sleep(nanoseconds: 100_000_000)
        FakeServer.update { $0.gate = nil }
        gate.signal()
        gate.signal()
        await first.value
        await second.value
        XCTAssertFalse(coordinator.isLoaded(day(70)))
        XCTAssertTrue(coordinator.isLoaded(day(140)))
        XCTAssertFalse(coordinator.isLoadingWindow)
    }

    /// Takes about four seconds: the coordinator's own delay before a retry.
    func testUnsavedEditsAreKeptAndTheNewWeekLoadsOnceTheySave() async throws {
        await coordinator.loadCalendarWindow(around: monday)
        FakeServer.update { $0.failPuts = true }
        coordinator.updateSlot(slot(0, 0)) { $0.foods = [1: 1] }
        await coordinator.loadCalendarWindow(around: day(70))
        XCTAssertEqual(coordinator.contents(of: slot(0, 0)).foods, [1: 1])
        XCTAssertFalse(coordinator.isLoaded(day(70)))
        XCTAssertFalse(coordinator.isLoadingWindow)
        XCTAssertNotNil(coordinator.syncError)

        FakeServer.update { $0.failPuts = false }
        try await wait { coordinator.isLoaded(day(70)) }
        XCTAssertNil(coordinator.syncError)
    }

    /// Takes about twenty seconds: the coordinator's own delays before the
    /// first retry and the one after it.
    func testSavingKeepsRetryingThroughALongOutage() async throws {
        await coordinator.loadCalendarWindow(around: monday)
        FakeServer.update { $0.failPuts = true; $0.requests = [] }
        coordinator.updateSlot(slot(0, 0)) { $0.foods = [1: 1] }
        // The banner appears at the second failure.
        try await wait { coordinator.syncError != nil }
        XCTAssertEqual(FakeServer.state.requests, ["PUT", "PUT"])

        FakeServer.update { $0.failPuts = false; $0.lastPutBody = Data() }
        try await wait(upTo: 30) { coordinator.syncError == nil }
        XCTAssertEqual(FakeServer.state.requests, ["PUT", "PUT", "PUT"])
        struct Saved: Decodable { let slots: [CalendarSlotDTO] }
        let saved = try JSONDecoder().decode(Saved.self, from: FakeServer.state.lastPutBody).slots
        XCTAssertEqual(saved.map(\.foods), [[1: 1]])
    }
}
