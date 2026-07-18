import Foundation

/// Codable so a slot can ride a drag-and-drop payload in the calendar grid.
struct MealSlotKey: Hashable, Codable {
    let date: Date
    let index: Int
}

/// What the calendar's edit session is operating on. Copy/paste/clear act on
/// whichever is focused: assigned meals or slot times, never both.
enum CalendarEditFocus {
    case meals, times
}

/// One copied slot's payload, positioned relative to the top-left (earliest
/// day, lowest index) cell of the copied selection. Only the field matching
/// the edit focus at copy time is populated; the clipboard is discarded when
/// the focus switches, so a paste always matches its copy's focus.
struct SlotClipboardCell {
    let dayOffset: Int
    let indexOffset: Int
    let foods: [Int: Double]
    let time: Date?
}

/// Everything the calendar's undo/redo restores. Selection and clipboard are
/// deliberately excluded — they're workflow state, not content.
struct CalendarSnapshot {
    let assignments: [MealSlotKey: [Int: Double]]
    let slotTimes: [MealSlotKey: Date]
    let slotCounts: [Date: Int]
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
    /// Whether the calendar tab's edit session is open, and what it's
    /// focused on. Lives here rather than in CalendarView because other tabs
    /// react to it: the Food tab shows its record-meals UI whenever the
    /// calendar is editing meals, so foods can be picked mid-session.
    @Published var isEditingCalendar = false
    @Published var calendarEditFocus: CalendarEditFocus = .meals
    @Published var selectedSlots: Set<MealSlotKey> = []
    @Published var selectedFoodIDs: Set<Int> = []
    /// Quantity (servings for combos, count for items) entered per food while
    /// recording, keyed by food ID. Missing entries default to 1 in `attemptAssign`.
    @Published var selectedFoodQuantities: [Int: Double] = [:]
    @Published var assignments: [MealSlotKey: [Int: Double]] = [:]
    @Published var slotTimes: [MealSlotKey: Date] = [:]
    /// Copied slot contents awaiting paste. Kept across week navigation so a
    /// pattern can be pasted into a different week; discarded when the
    /// calendar's edit session ends.
    @Published var slotClipboard: [SlotClipboardCell] = []
    /// The source slots of the current clipboard, marked in the grid with a
    /// dashed border until the first paste lands (or a new copy replaces them).
    @Published var copiedSlots: Set<MealSlotKey> = []
    /// Meal slots per day (keyed by start-of-day), defaulting to 4. Owned here
    /// rather than by CalendarView so undo snapshots capture column changes.
    @Published var slotCounts: [Date: Int] = [:]

    @Published private(set) var calendarUndoStack: [CalendarSnapshot] = []
    @Published private(set) var calendarRedoStack: [CalendarSnapshot] = []

    var canUndoCalendar: Bool { !calendarUndoStack.isEmpty }
    var canRedoCalendar: Bool { !calendarRedoStack.isEmpty }

    private var currentCalendarSnapshot: CalendarSnapshot {
        CalendarSnapshot(assignments: assignments, slotTimes: slotTimes, slotCounts: slotCounts)
    }

    /// Call immediately before any undoable calendar mutation (assigning food
    /// or times, clearing, pasting, adding/removing slot columns).
    func snapshotCalendarState() {
        calendarUndoStack.append(currentCalendarSnapshot)
        calendarRedoStack.removeAll()
    }

    func undoCalendar() {
        guard let snapshot = calendarUndoStack.popLast() else { return }
        calendarRedoStack.append(currentCalendarSnapshot)
        restoreCalendar(snapshot)
    }

    func redoCalendar() {
        guard let snapshot = calendarRedoStack.popLast() else { return }
        calendarUndoStack.append(currentCalendarSnapshot)
        restoreCalendar(snapshot)
    }

    /// Selection is cleared on restore: the restored grid may not contain the
    /// selected slots (e.g. undoing a column add).
    private func restoreCalendar(_ snapshot: CalendarSnapshot) {
        assignments = snapshot.assignments
        slotTimes = snapshot.slotTimes
        slotCounts = snapshot.slotCounts
        selectedSlots.removeAll()
    }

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

    /// Bulk toggle for a whole column/row/grid of slots: selects every key in
    /// the group unless all of them are already selected, in which case the
    /// group is deselected.
    func toggleGroup(_ keys: [MealSlotKey]) {
        let keySet = Set(keys)
        if keySet.isSubset(of: selectedSlots) {
            selectedSlots.subtract(keySet)
        } else {
            selectedSlots.formUnion(keySet)
        }
    }

    /// Sets the given time on every selected slot, then deselects them,
    /// mirroring the deselect-after-assign behavior of `attemptAssign`.
    func assignTime(_ time: Date, to slots: Set<MealSlotKey>) {
        guard !slots.isEmpty else { return }
        snapshotCalendarState()
        for slot in slots {
            slotTimes[slot] = time
        }
        selectedSlots.removeAll()
    }

    /// Snapshots the selected slots' focused payload (foods or times),
    /// positioned relative to the selection's top-left cell, then deselects so
    /// the paste targets can be picked next. Empty selected slots are copied
    /// too — a pasted pattern reproduces its gaps.
    func copySelectedSlots(focus: CalendarEditFocus) {
        guard let anchor = selectedSlots.min(by: { ($0.date, $0.index) < ($1.date, $1.index) }) else { return }
        slotClipboard = selectedSlots.map { key in
            SlotClipboardCell(
                dayOffset: Calendar.current.dateComponents([.day], from: anchor.date, to: key.date).day ?? 0,
                indexOffset: key.index - anchor.index,
                foods: focus == .meals ? (assignments[key] ?? [:]) : [:],
                time: focus == .times ? slotTimes[key] : nil
            )
        }
        copiedSlots = selectedSlots
        selectedSlots.removeAll()
    }

    /// Removes the focused payload (assigned foods or slot times) from the
    /// currently selected meal slots and deselects them, but leaves the
    /// editing session active so more slots can be selected right after.
    func clearSelectedSlots(focus: CalendarEditFocus) {
        guard !selectedSlots.isEmpty else { return }
        snapshotCalendarState()
        for slot in selectedSlots {
            switch focus {
            case .meals: assignments.removeValue(forKey: slot)
            case .times: slotTimes.removeValue(forKey: slot)
            }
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
        snapshotCalendarState()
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
