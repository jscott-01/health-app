import Foundation

struct MealSlotKey: Hashable {
    let date: Date
    let index: Int
}

enum AppTab: Hashable {
    case calendar, food, settings
}

/// Shared across the calendar and food tabs so that starting, cancelling, or
/// completing the "assign foods to meal slots" flow from either tab keeps
/// the other tab's UI in sync, without either view owning the other's state.
@MainActor
final class MealPlanningCoordinator: ObservableObject {
    @Published var activeTab: AppTab = .calendar
    @Published var isActive = false
    @Published var selectedSlots: Set<MealSlotKey> = []
    @Published var selectedFoodIDs: Set<Int> = []
    @Published var assignments: [MealSlotKey: Set<Int>] = [:]

    func begin() {
        isActive = true
    }

    func cancel() {
        isActive = false
        selectedSlots.removeAll()
        selectedFoodIDs.removeAll()
    }

    func toggleSlot(_ key: MealSlotKey) {
        if selectedSlots.contains(key) {
            selectedSlots.remove(key)
        } else {
            selectedSlots.insert(key)
        }
    }

    /// Called from either the calendar's "Add Food" button or the food tab's
    /// "Add" button. Routes to whichever tab still needs a selection; once
    /// both a meal slot and a food selection exist, assigns and settles on
    /// the calendar tab (a no-op switch if already there).
    func attemptAssign() {
        guard !selectedSlots.isEmpty else {
            activeTab = .calendar
            return
        }
        guard !selectedFoodIDs.isEmpty else {
            activeTab = .food
            return
        }
        for slot in selectedSlots {
            assignments[slot, default: []].formUnion(selectedFoodIDs)
        }
        isActive = false
        selectedSlots.removeAll()
        selectedFoodIDs.removeAll()
        activeTab = .calendar
    }
}
