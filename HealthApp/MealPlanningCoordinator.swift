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
    /// Quantity (servings for combos, count for items) entered per food while
    /// recording, keyed by food ID. Missing entries default to 1 in `attemptAssign`.
    @Published var selectedFoodQuantities: [Int: Double] = [:]
    @Published var assignments: [MealSlotKey: [Int: Double]] = [:]
    @Published var slotTimes: [MealSlotKey: Date] = [:]

    func begin() {
        isActive = true
    }

    func cancel() {
        isActive = false
        selectedSlots.removeAll()
        selectedFoodIDs.removeAll()
        selectedFoodQuantities.removeAll()
    }

    func toggleSlot(_ key: MealSlotKey) {
        if selectedSlots.contains(key) {
            selectedSlots.remove(key)
        } else {
            selectedSlots.insert(key)
        }
    }

    /// Sets the given time on every selected slot, then deselects them,
    /// mirroring the deselect-after-assign behavior of `attemptAssign`.
    func assignTime(_ time: Date, to slots: Set<MealSlotKey>) {
        for slot in slots {
            slotTimes[slot] = time
        }
        selectedSlots.removeAll()
    }

    /// Removes any assigned foods from the currently selected meal slots and
    /// deselects them, but leaves the editing session active so more slots
    /// can be selected (for clearing or assigning) right after.
    func clearSelectedSlots() {
        for slot in selectedSlots {
            assignments.removeValue(forKey: slot)
            slotTimes.removeValue(forKey: slot)
        }
        selectedSlots.removeAll()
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
            for id in selectedFoodIDs {
                let quantity = selectedFoodQuantities[id] ?? 1
                assignments[slot, default: [:]][id, default: 0] += quantity
            }
        }
        isActive = false
        selectedSlots.removeAll()
        selectedFoodIDs.removeAll()
        selectedFoodQuantities.removeAll()
        activeTab = .calendar
    }
}
