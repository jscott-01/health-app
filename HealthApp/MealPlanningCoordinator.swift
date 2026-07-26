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
    @Published var assignments: [MealSlotKey: [Int: Double]] = [:] {
        didSet { scheduleSave() }
    }
    @Published var slotTimes: [MealSlotKey: Date] = [:] {
        didSet { scheduleSave() }
    }
    /// Copied slot contents awaiting paste. Kept across week navigation so a
    /// pattern can be pasted into a different week; discarded when the
    /// calendar's edit session ends.
    @Published var slotClipboard: [SlotClipboardCell] = []
    /// The source slots of the current clipboard, marked in the grid with a
    /// dashed border until the first paste lands (or a new copy replaces them).
    @Published var copiedSlots: Set<MealSlotKey> = []
    /// Meal slots per day (keyed by start-of-day), defaulting to 4. Owned here
    /// rather than by CalendarView so undo snapshots capture column changes.
    @Published var slotCounts: [Date: Int] = [:] {
        didSet { scheduleSave() }
    }

    @Published private(set) var calendarUndoStack: [CalendarSnapshot] = []
    @Published private(set) var calendarRedoStack: [CalendarSnapshot] = []

    /// Last save/load failure, shown as the calendar's sync banner —
    /// silent failures here are how "cleared meals came back" mysteries
    /// happen. Cleared on the next success (or by dismissing the banner).
    @Published var syncError: String?

    // MARK: Persistence
    //
    // The calendar is windowed: the dictionaries above only ever hold the
    // loaded date range (visible week ± a buffer), fetched from the backend
    // per range rather than hydrating full history — so launch time, memory,
    // and SwiftUI diffing stay flat as years of data accumulate, and undo
    // snapshots stay cheap to copy. Every mutation (the dictionaries' didSet)
    // schedules a debounced re-save of the whole window; PUT /calendar
    // replaces the range wholesale, so no per-row diffing is needed and
    // undo/redo persists for free.

    /// Loaded range, start-of-day inclusive to exclusive. Nil until the first
    /// successful fetch; saves are skipped until then so a failed load can
    /// never overwrite stored data with an empty window.
    private var loadedRangeStart: Date?
    private var loadedRangeEnd: Date?
    /// True while server data is being applied to the dictionaries, so the
    /// didSet save hooks don't echo a fetch straight back as a save.
    private var isApplyingRemoteData = false
    private var hasPendingChanges = false
    private var saveTask: Task<Void, Never>?
    /// Consecutive save failures. The banner only appears from the second
    /// one on — a lone blip gets a silent automatic retry instead.
    private var saveFailureStreak = 0

    /// How far the loaded window extends past the visible week on each side.
    private static let bufferWeeks = 2

    /// Local-calendar day key, e.g. "2026-07-21". The calendar grid is a
    /// wall-clock construct, so dates (and times below) travel as strings —
    /// never as UTC datetimes that would shift across timezones.
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func timeString(from date: Date) -> String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    /// Rebuilds a slot time on today's date, mirroring how CalendarView's
    /// time picker constructs them — only hour/minute are ever shown.
    private static func timeDate(from string: String) -> Date? {
        let parts = string.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = parts[0]
        components.minute = parts[1]
        return Calendar.current.date(from: components)
    }

    /// Fetches the window around the given week start if the visible week
    /// isn't already comfortably inside the loaded range. Called on calendar
    /// appear and on week navigation; a no-op while the buffer still covers
    /// the visible week, so most week flips don't touch the network.
    func loadCalendarWindow(around weekStart: Date) async {
        let calendar = Calendar.current
        let visibleStart = calendar.startOfDay(for: weekStart)
        guard let visibleEnd = calendar.date(byAdding: .day, value: 7, to: visibleStart) else { return }

        if let start = loadedRangeStart, let end = loadedRangeEnd,
           let innerStart = calendar.date(byAdding: .day, value: 7, to: start),
           let innerEnd = calendar.date(byAdding: .day, value: -7, to: end),
           visibleStart >= innerStart, visibleEnd <= innerEnd {
            return
        }

        // Unsent edits belong to the outgoing window; land them before its
        // rows are replaced.
        await flushPendingSave()

        guard let start = calendar.date(byAdding: .day, value: -7 * Self.bufferWeeks, to: visibleStart),
              let end = calendar.date(byAdding: .day, value: 7 * (Self.bufferWeeks + 1), to: visibleStart)
        else { return }

        do {
            let window = try await APIService.fetchCalendar(
                start: Self.dayFormatter.string(from: start),
                end: Self.dayFormatter.string(from: end)
            )
            apply(window, start: start, end: end)
            syncError = nil
        } catch {
            // Keep whatever is loaded; with no successful fetch for this
            // range, saves stay disabled rather than risking data loss.
            syncError = "Couldn't load calendar data."
            print("Calendar load failed: \(error)")
        }
    }

    private func apply(_ window: CalendarWindowDTO, start: Date, end: Date) {
        let calendar = Calendar.current
        var newAssignments: [MealSlotKey: [Int: Double]] = [:]
        var newTimes: [MealSlotKey: Date] = [:]
        var newCounts: [Date: Int] = [:]
        for slot in window.slots {
            guard let day = Self.dayFormatter.date(from: slot.date) else { continue }
            let key = MealSlotKey(date: calendar.startOfDay(for: day), index: slot.slotIndex)
            if !slot.foods.isEmpty {
                newAssignments[key] = slot.foods
            }
            if let time = slot.time.flatMap(Self.timeDate(from:)) {
                newTimes[key] = time
            }
        }
        for day in window.dayCounts {
            guard let date = Self.dayFormatter.date(from: day.date) else { continue }
            newCounts[calendar.startOfDay(for: date)] = day.slotCount
        }

        isApplyingRemoteData = true
        assignments = newAssignments
        slotTimes = newTimes
        slotCounts = newCounts
        isApplyingRemoteData = false
        // Old snapshots describe a different window; restoring one here would
        // resurrect evicted weeks and wipe the freshly loaded ones.
        calendarUndoStack.removeAll()
        calendarRedoStack.removeAll()
        selectedSlots.removeAll()
        loadedRangeStart = start
        loadedRangeEnd = end
    }

    private func scheduleSave() {
        guard !isApplyingRemoteData, loadedRangeStart != nil else { return }
        hasPendingChanges = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            await self?.saveLoadedWindow()
        }
    }

    /// Internal so CalendarView can land unsent edits when the app
    /// backgrounds — the debounce window is otherwise lost if iOS kills
    /// the process, and the server would resurrect the pre-edit state on
    /// next launch.
    func flushPendingSave() async {
        saveTask?.cancel()
        if hasPendingChanges {
            await saveLoadedWindow()
        }
    }

    private func saveLoadedWindow() async {
        guard let start = loadedRangeStart, let end = loadedRangeEnd else { return }
        hasPendingChanges = false

        let slotKeys = Set(assignments.keys).union(slotTimes.keys)
        let slots = slotKeys.compactMap { key -> CalendarSlotDTO? in
            guard key.date >= start, key.date < end else { return nil }
            return CalendarSlotDTO(
                date: Self.dayFormatter.string(from: key.date),
                slotIndex: key.index,
                time: slotTimes[key].map(Self.timeString(from:)),
                foods: assignments[key] ?? [:]
            )
        }
        let dayCounts = slotCounts.compactMap { date, count -> CalendarDayCountDTO? in
            guard date >= start, date < end else { return nil }
            return CalendarDayCountDTO(date: Self.dayFormatter.string(from: date), slotCount: count)
        }

        do {
            try await APIService.saveCalendar(CalendarWindowUpdate(
                start: Self.dayFormatter.string(from: start),
                end: Self.dayFormatter.string(from: end),
                slots: slots,
                dayCounts: dayCounts
            ))
            saveFailureStreak = 0
            syncError = nil
        } catch {
            // Marked dirty again so the next edit (or window change) retries.
            hasPendingChanges = true
            saveFailureStreak += 1
            print("Calendar save failed: \(error)")
            if saveFailureStreak == 1 {
                // Transient blips (backend waking, brief network drop) heal
                // on retry; hold the banner until a second miss proves it's
                // a real outage.
                saveTask?.cancel()
                saveTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    guard !Task.isCancelled else { return }
                    await self?.saveLoadedWindow()
                }
            } else {
                syncError = "Meal changes couldn't be saved — will retry."
            }
        }
    }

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
