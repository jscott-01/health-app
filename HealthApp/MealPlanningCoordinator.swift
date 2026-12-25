import Foundation

/// Codable so a slot can ride a drag-and-drop payload in the calendar grid.
struct MealSlotKey: Hashable, Codable {
    let date: Date
    let index: Int
}

/// Everything a meal slot holds. Kept as one value so whatever copies, moves,
/// clears or restores a slot's meals can't handle one kind and miss the other.
struct SlotContents {
    /// Foods from the food list: food id to quantity.
    var foods: [Int: Double] = [:]
    /// One-off meals that aren't in the food list.
    var entries: [MealEntry] = []

    var isEmpty: Bool { foods.isEmpty && entries.isEmpty }
}

/// One copied slot's payload, positioned relative to the top-left (earliest
/// day, lowest index) cell of the copied selection.
struct SlotClipboardCell {
    let dayOffset: Int
    let indexOffset: Int
    let contents: SlotContents
}

/// Everything the calendar's undo/redo restores. Selection and clipboard are
/// deliberately excluded — they're workflow state, not content.
struct CalendarSnapshot {
    let slots: [MealSlotKey: SlotContents]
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
    @Published var selectedSlots: Set<MealSlotKey> = []
    @Published var selectedFoodIDs: Set<Int> = []
    /// Servings per food while recording, as typed, keyed by food ID. Kept
    /// here rather than in the food's row, because a row loses its state when
    /// a search or filter hides it. Missing entries count as 1 in `attemptAssign`.
    @Published var selectedFoodServings: [Int: String] = [:]
    /// What each meal slot holds. An empty slot has no entry here. Changed
    /// through the methods below, which keep it that way.
    @Published private(set) var slots: [MealSlotKey: SlotContents] = [:] {
        didSet { scheduleSave() }
    }
    /// Copied slot contents awaiting paste. Kept across week navigation so a
    /// pattern can be pasted into a different week; discarded when the
    /// calendar's edit session ends.
    @Published private(set) var slotClipboard: [SlotClipboardCell] = []
    /// The source slots of the current clipboard, marked in the grid with a
    /// dashed border until the first paste lands (or a new copy replaces them).
    @Published private(set) var copiedSlots: Set<MealSlotKey> = []
    /// Meal slots per day (keyed by start-of-day), defaulting to 4. Owned here
    /// rather than by CalendarView so undo snapshots capture column changes.
    @Published private(set) var slotCounts: [Date: Int] = [:] {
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
    @Published private var loadedRangeStart: Date?
    @Published private var loadedRangeEnd: Date?
    /// True while the requested week's window is being fetched.
    @Published private(set) var isLoadingWindow = false
    /// Counts local edits, so a load can tell that one was made while its
    /// fetch was out and the fetched data predates it.
    private var editRevision = 0
    /// True while server data is being applied to the dictionaries, so the
    /// didSet save hooks don't echo a fetch straight back as a save.
    private var isApplyingRemoteData = false
    private var hasPendingChanges = false
    private var saveTask: Task<Void, Never>?
    /// Consecutive save failures. The banner only appears from the second
    /// one on — a lone blip gets a silent automatic retry instead.
    private var saveFailureStreak = 0
    /// The week most recently asked for, so a slower, superseded load can
    /// tell that it no longer applies.
    private var requestedWeekStart: Date?
    /// A week whose load is on hold because the outgoing window's edits
    /// couldn't be saved. Loaded as soon as a save succeeds.
    private var deferredWeekStart: Date?

    /// How far the loaded window extends past the visible week on each side.
    private static let bufferWeeks = 2

    /// Local-calendar day key, e.g. "2026-07-21". The calendar grid is a
    /// wall-clock construct, so dates travel as strings —
    /// never as UTC datetimes that would shift across timezones.
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Whether a day's stored meals are loaded. Until they are, the grid can't
    /// show what the day holds, and an edit there would be dropped when the
    /// window arrives, so nothing on it may be selected or changed.
    func isLoaded(_ date: Date) -> Bool {
        guard let start = loadedRangeStart, let end = loadedRangeEnd else { return false }
        return date >= start && date < end
    }

    /// Fetches the window around the given week start if the visible week
    /// isn't already comfortably inside the loaded range. Called on calendar
    /// appear and on week navigation; a no-op while the buffer still covers
    /// the visible week, so most week flips don't touch the network.
    func loadCalendarWindow(around weekStart: Date) async {
        let calendar = Calendar.current
        let visibleStart = calendar.startOfDay(for: weekStart)
        guard let visibleEnd = calendar.date(byAdding: .day, value: 7, to: visibleStart) else { return }
        requestedWeekStart = visibleStart
        deferredWeekStart = nil

        if let start = loadedRangeStart, let end = loadedRangeEnd,
           let innerStart = calendar.date(byAdding: .day, value: 7, to: start),
           let innerEnd = calendar.date(byAdding: .day, value: -7, to: end),
           visibleStart >= innerStart, visibleEnd <= innerEnd {
            isLoadingWindow = false
            return
        }
        isLoadingWindow = true

        // Unsent edits belong to the outgoing window; land them before its
        // rows are replaced. If they can't be saved, the loaded window is the
        // only copy, so it stays put and this load waits for a save to work.
        await flushPendingSave()
        guard requestedWeekStart == visibleStart else { return }
        guard !hasPendingChanges else {
            deferredWeekStart = visibleStart
            syncError = "Meal changes couldn't be saved, so this week hasn't loaded yet — will retry."
            isLoadingWindow = false
            scheduleSaveRetry()
            return
        }

        let revision = editRevision
        guard let start = calendar.date(byAdding: .day, value: -7 * Self.bufferWeeks, to: visibleStart),
              let end = calendar.date(byAdding: .day, value: 7 * (Self.bufferWeeks + 1), to: visibleStart)
        else { return }

        do {
            let window = try await APIService.fetchCalendar(
                start: Self.dayFormatter.string(from: start),
                end: Self.dayFormatter.string(from: end)
            )
            guard requestedWeekStart == visibleStart else { return }
            // The loaded window stays editable while a new one is fetched.
            // An edit made meanwhile is missing from this reply, so save it
            // and fetch again rather than replacing it.
            guard editRevision == revision else {
                await loadCalendarWindow(around: weekStart)
                return
            }
            apply(window, start: start, end: end)
            isLoadingWindow = false
            syncError = nil
        } catch {
            guard requestedWeekStart == visibleStart else { return }
            isLoadingWindow = false
            // Keep whatever is loaded; with no successful fetch for this
            // range, saves stay disabled rather than risking data loss.
            syncError = "Couldn't load calendar data."
            print("Calendar load failed: \(error)")
        }
    }

    private func apply(_ window: CalendarWindowDTO, start: Date, end: Date) {
        let calendar = Calendar.current
        var newSlots: [MealSlotKey: SlotContents] = [:]
        var newCounts: [Date: Int] = [:]
        for slot in window.slots {
            guard let day = Self.dayFormatter.date(from: slot.date) else { continue }
            let key = MealSlotKey(date: calendar.startOfDay(for: day), index: slot.slotIndex)
            let contents = SlotContents(foods: slot.foods, entries: slot.entries)
            if !contents.isEmpty { newSlots[key] = contents }
        }
        for day in window.dayCounts {
            guard let date = Self.dayFormatter.date(from: day.date) else { continue }
            newCounts[calendar.startOfDay(for: date)] = day.slotCount
        }

        isApplyingRemoteData = true
        slots = newSlots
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
        editRevision += 1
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
    ///
    /// A save already in flight is cancelled and waited for first: it marks
    /// its edits pending again, so they are re-sent here. The save runs in
    /// its own task so a view going away can't cancel it midway.
    func flushPendingSave() async {
        let running = saveTask
        running?.cancel()
        await running?.value
        guard hasPendingChanges else { return }
        let save = Task { await saveLoadedWindow() }
        saveTask = save
        await save.value
    }

    private func saveLoadedWindow() async {
        guard let start = loadedRangeStart, let end = loadedRangeEnd else { return }
        hasPendingChanges = false

        let slotRows = slots.compactMap { key, contents -> CalendarSlotDTO? in
            guard key.date >= start, key.date < end else { return nil }
            return CalendarSlotDTO(
                date: Self.dayFormatter.string(from: key.date),
                slotIndex: key.index,
                foods: contents.foods,
                entries: contents.entries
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
                slots: slotRows,
                dayCounts: dayCounts
            ))
            saveFailureStreak = 0
            syncError = nil
            if let week = deferredWeekStart {
                deferredWeekStart = nil
                // A separate task: the load flushes, which cancels and waits
                // for the save task this may be running in.
                Task { await loadCalendarWindow(around: week) }
            }
        } catch {
            // Marked dirty again so the next edit (or window change) retries.
            hasPendingChanges = true
            // Cancelled by a newer edit or a flush, which sends these edits
            // itself: not a failure, and its save must not be replaced.
            guard !Task.isCancelled else { return }
            saveFailureStreak += 1
            print("Calendar save failed: \(error)")
            // Keep retrying until a save works: there may be no further edit
            // to trigger the next attempt, and until then the edits exist
            // only in memory. Transient blips (backend waking, brief network
            // drop) heal on the first retry, so hold the banner until a
            // second miss proves it's a real outage.
            scheduleSaveRetry()
            if saveFailureStreak > 1 {
                syncError = "Meal changes couldn't be saved — will retry."
            }
        }
    }

    /// Quick after a first failure, slower once it looks like an outage.
    private func scheduleSaveRetry() {
        let delay: UInt64 = saveFailureStreak <= 1 ? 4_000_000_000 : 15_000_000_000
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            await self?.saveLoadedWindow()
        }
    }

    var canUndoCalendar: Bool { !calendarUndoStack.isEmpty }
    var canRedoCalendar: Bool { !calendarRedoStack.isEmpty }

    private var currentCalendarSnapshot: CalendarSnapshot {
        CalendarSnapshot(slots: slots, slotCounts: slotCounts)
    }

    /// Call immediately before any undoable calendar mutation (assigning food
    /// clearing, pasting, adding/removing slot columns).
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
        slots = snapshot.slots
        slotCounts = snapshot.slotCounts
        selectedSlots.removeAll()
    }

    // MARK: Slot contents and columns

    static let maxMealColumns = 10

    func contents(of key: MealSlotKey) -> SlotContents {
        slots[key] ?? SlotContents()
    }

    /// Changes one slot's contents. A slot left empty is dropped, matching how
    /// the grid and the server treat empty slots. Takes no undo snapshot: the
    /// caller decides what counts as one step.
    func updateSlot(_ key: MealSlotKey, _ change: (inout SlotContents) -> Void) {
        var contents = contents(of: key)
        change(&contents)
        slots[key] = contents.isEmpty ? nil : contents
    }

    /// Swaps two slots' contents (a swap so a mis-drop never destroys the
    /// target's). Returns false when there is nothing to swap.
    @discardableResult
    func swapSlots(_ source: MealSlotKey, _ target: MealSlotKey) -> Bool {
        guard source != target, isLoaded(source.date), isLoaded(target.date),
              slots[source] != nil || slots[target] != nil
        else { return false }
        snapshotCalendarState()
        var swapped = slots
        swapped[source] = slots[target]
        swapped[target] = slots[source]
        slots = swapped
        return true
    }

    func slotCount(for date: Date) -> Int {
        slotCounts[Calendar.current.startOfDay(for: date)] ?? 4
    }

    /// Columns needed to show every slot of the given days.
    func mealColumnCount(for days: [Date]) -> Int {
        days.map(slotCount(for:)).max() ?? 4
    }

    func addMealColumn(to days: [Date]) {
        guard days.allSatisfy(isLoaded), mealColumnCount(for: days) < Self.maxMealColumns else { return }
        snapshotCalendarState()
        for date in days {
            slotCounts[Calendar.current.startOfDay(for: date), default: 4] += 1
        }
    }

    /// Removes the last meal column along with whatever its slots hold, which
    /// would otherwise stay saved out of sight and come back when the column
    /// is re-added.
    func removeLastMealColumn(from days: [Date]) {
        let removedIndex = mealColumnCount(for: days) - 1
        guard days.allSatisfy(isLoaded), removedIndex > 0 else { return }
        snapshotCalendarState()
        for date in days {
            let day = Calendar.current.startOfDay(for: date)
            let key = MealSlotKey(date: day, index: removedIndex)
            slotCounts[day, default: 4] -= 1
            selectedSlots.remove(key)
            slots[key] = nil
        }
    }

    /// Gives a newly selected food its default servings, unless some were
    /// already entered for it in this session.
    func fillInServings(for id: Int, default text: String) {
        if selectedFoodServings[id] == nil { selectedFoodServings[id] = text }
    }

    func begin() {
        isActive = true
    }

    /// The slot a recording was started for from the slot sheet. Entering
    /// the edit session clears the slot selection, so CalendarView applies
    /// this once that has happened.
    var pendingRecordingSlot: MealSlotKey?

    /// Starts a recording aimed at one slot and hands over to the Food tab
    /// to pick what goes in it; its Add button then assigns and returns.
    func beginRecording(for slot: MealSlotKey) {
        pendingRecordingSlot = slot
        selectedFoodIDs.removeAll()
        selectedFoodServings.removeAll()
        isActive = true
        activeTab = .food
    }

    func cancel() {
        isActive = false
        pendingRecordingSlot = nil
        selectedSlots.removeAll()
        selectedFoodIDs.removeAll()
        selectedFoodServings.removeAll()
    }

    func toggleSlot(_ key: MealSlotKey) {
        guard isLoaded(key.date) else { return }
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
        guard keys.allSatisfy({ isLoaded($0.date) }) else { return }
        let keySet = Set(keys)
        if keySet.isSubset(of: selectedSlots) {
            selectedSlots.subtract(keySet)
        } else {
            selectedSlots.formUnion(keySet)
        }
    }

    /// Snapshots the selected slots' contents, positioned relative to the selection's top-left cell, then deselects so
    /// the paste targets can be picked next. Empty selected slots are copied
    /// too — a pasted pattern reproduces its gaps.
    func copySelectedSlots() {
        guard let anchor = selectedSlots.min(by: { ($0.date, $0.index) < ($1.date, $1.index) }) else { return }
        slotClipboard = selectedSlots.map { key in
            SlotClipboardCell(
                dayOffset: Calendar.current.dateComponents([.day], from: anchor.date, to: key.date).day ?? 0,
                indexOffset: key.index - anchor.index,
                contents: contents(of: key)
            )
        }
        copiedSlots = selectedSlots
        selectedSlots.removeAll()
    }

    /// Applies the clipboard to the current selection, then deselects (the
    /// same settle-after-acting behavior as Clear).
    /// A single copied cell fills every selected slot; a multi-cell pattern is
    /// anchored at the selection's top-left cell, keeping its relative layout.
    /// Pattern cells that would land outside `days` (the visible week) or
    /// beyond a day's slot count are skipped rather than growing the grid.
    func pasteClipboard(within days: [Date]) {
        guard !slotClipboard.isEmpty,
              let anchor = selectedSlots.min(by: { ($0.date, $0.index) < ($1.date, $1.index) })
        else { return }
        snapshotCalendarState()
        if slotClipboard.count == 1, let cell = slotClipboard.first {
            for key in selectedSlots { paste(cell, into: key) }
        } else {
            let calendar = Calendar.current
            for cell in slotClipboard {
                guard let date = calendar.date(byAdding: .day, value: cell.dayOffset, to: anchor.date) else { continue }
                let index = anchor.index + cell.indexOffset
                guard days.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
                      index >= 0, index < slotCount(for: date) else { continue }
                paste(cell, into: MealSlotKey(date: calendar.startOfDay(for: date), index: index))
            }
        }
        selectedSlots.removeAll()
        copiedSlots.removeAll()
    }

    /// Paste replaces the target slot's contents outright: an empty copied
    /// cell clears it.
    private func paste(_ cell: SlotClipboardCell, into key: MealSlotKey) {
        updateSlot(key) { contents in
            contents = cell.contents
            // Pasted one-off entries get fresh ids so each copy is its own entry.
            for index in contents.entries.indices {
                contents.entries[index].id = UUID().uuidString
            }
        }
    }

    func discardClipboard() {
        slotClipboard.removeAll()
        copiedSlots.removeAll()
    }

    /// Removes everything from the currently selected meal slots and deselects them, but leaves the
    /// editing session active so more slots can be selected right after.
    func clearSelectedSlots() {
        guard !selectedSlots.isEmpty else { return }
        snapshotCalendarState()
        for slot in selectedSlots {
            slots[slot] = nil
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
            updateSlot(slot) { contents in
                for id in selectedFoodIDs {
                    contents.foods[id, default: 0] += selectedFoodServings[id].map(QuantityMath.parse) ?? 1
                }
            }
        }
        isActive = false
        selectedSlots.removeAll()
        selectedFoodIDs.removeAll()
        selectedFoodServings.removeAll()
        activeTab = .calendar
    }
}
