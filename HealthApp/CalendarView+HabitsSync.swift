import SwiftUI

extension CalendarView {
    // MARK: Habits persistence
    //
    // Same idiom as MealPlanningCoordinator: structure (categories, order,
    // collapse, schedules) is fetched once and PUT wholesale; day data
    // (checks, notes) is windowed around the visible week and PUT as a
    // range replacement. Every habit mutation calls scheduleHabitsSave(),
    // which debounces a re-save of both — so undo/redo persists for free
    // and no per-row diffing is needed. See notes/habits-backend-notes.md
    // for the single-user shortcuts this shape takes.

    static let habitDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// How far the loaded habits window extends past the visible week on
    /// each side, matching the meals calendar's buffer.
    static let habitBufferWeeks = 2

    /// Fetches structure plus the day window around the given week start,
    /// unless the visible week is already comfortably inside the loaded
    /// range. Called on appear and on week navigation.
    func loadHabitsWindow(around weekStart: Date) async {
        let calendar = Calendar.current
        let visibleStart = calendar.startOfDay(for: weekStart)
        guard let visibleEnd = calendar.date(byAdding: .day, value: 7, to: visibleStart) else { return }

        if let start = habitsLoadedStart, let end = habitsLoadedEnd,
           let innerStart = calendar.date(byAdding: .day, value: 7, to: start),
           let innerEnd = calendar.date(byAdding: .day, value: -7, to: end),
           visibleStart >= innerStart, visibleEnd <= innerEnd {
            return
        }

        // Unsent edits belong to the outgoing window; land them before its
        // local rows are replaced.
        await flushPendingHabitsSave()

        guard let start = calendar.date(byAdding: .day, value: -7 * Self.habitBufferWeeks, to: visibleStart),
              let end = calendar.date(byAdding: .day, value: 7 * (Self.habitBufferWeeks + 1), to: visibleStart)
        else { return }

        do {
            async let structure = APIService.fetchHabitStructure()
            async let days = APIService.fetchHabitDays(
                start: Self.habitDayFormatter.string(from: start),
                end: Self.habitDayFormatter.string(from: end)
            )
            try await applyHabits(structure: structure, days: days, start: start, end: end)
        } catch {
            // Keep whatever is loaded; with no successful fetch for this
            // range, saves stay disabled rather than risking data loss.
            print("Habits load failed: \(error)")
        }
    }

    func applyHabits(structure: HabitStructureDTO, days: HabitDaysDTO, start: Date, end: Date) {
        let calendar = Calendar.current
        // An empty server structure means first run: keep the in-code
        // defaults, which persist on the first edit.
        if !structure.categories.isEmpty {
            habitGroups = structure.categories.map {
                HabitGroup(name: $0.name, subcategories: $0.subcategories)
            }
            collapsedGroups = Set(structure.categories.filter(\.collapsed).map(\.name))
            var schedules: [String: HabitSchedule] = [:]
            for category in structure.categories {
                guard let texts = category.schedule, texts.count == 7,
                      let fromString = category.scheduleEffectiveFrom,
                      let from = Self.habitDayFormatter.date(from: fromString)
                else { continue }
                schedules[category.name] = HabitSchedule(
                    texts: texts,
                    effectiveFrom: calendar.startOfDay(for: from)
                )
            }
            habitSchedules = schedules
        }
        var checks: Set<HabitCellKey> = []
        for check in days.checks {
            guard let day = Self.habitDayFormatter.date(from: check.date) else { continue }
            checks.insert(HabitCellKey(
                date: calendar.startOfDay(for: day),
                group: check.category,
                subcategory: check.subcategory
            ))
        }
        checkedHabits = checks
        var notes: [HabitNoteKey: String] = [:]
        for note in days.notes {
            guard !note.text.isEmpty,
                  let day = Self.habitDayFormatter.date(from: note.date) else { continue }
            notes[HabitNoteKey(date: calendar.startOfDay(for: day), group: note.category)] = note.text
        }
        habitNotes = notes
        // Session chrome referencing the replaced data — old snapshots
        // describe a different window, as with the meals grid.
        habitsUndoStack.removeAll()
        habitsRedoStack.removeAll()
        selectedHabitCells.removeAll()
        selectedHabitNotes.removeAll()
        copiedHabitCells.removeAll()
        copiedHabitNotes.removeAll()
        habitClipboard.removeAll()
        habitNotesClipboard.removeAll()
        habitNoteEditTarget = nil
        if habitsEditMode == .schedule {
            reseedScheduleDrafts()
        }
        habitsLoadedStart = start
        habitsLoadedEnd = end
    }

    /// Debounces a full re-save; called after every habit mutation. A save
    /// failure re-marks the state pending so the next mutation or window
    /// flush retries it.
    func scheduleHabitsSave() {
        guard habitsLoadedStart != nil else { return }
        habitsSavePending = true
        habitsSaveTask?.cancel()
        habitsSaveTask = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await performHabitsSave()
        }
    }

    func flushPendingHabitsSave() async {
        guard habitsSavePending else { return }
        habitsSaveTask?.cancel()
        habitsSaveTask = nil
        await performHabitsSave()
    }

    func performHabitsSave() async {
        guard let start = habitsLoadedStart, let end = habitsLoadedEnd else { return }
        habitsSavePending = false
        let structure = HabitStructureDTO(categories: habitGroups.map { group in
            HabitCategoryDTO(
                name: group.name,
                subcategories: group.subcategories,
                collapsed: collapsedGroups.contains(group.name),
                schedule: habitSchedules[group.name]?.texts,
                scheduleEffectiveFrom: habitSchedules[group.name].map {
                    Self.habitDayFormatter.string(from: $0.effectiveFrom)
                }
            )
        })
        let days = HabitDaysUpdate(
            start: Self.habitDayFormatter.string(from: start),
            end: Self.habitDayFormatter.string(from: end),
            checks: checkedHabits
                .filter { $0.date >= start && $0.date < end }
                .map {
                    HabitCheckDTO(
                        date: Self.habitDayFormatter.string(from: $0.date),
                        category: $0.group,
                        subcategory: $0.subcategory
                    )
                },
            notes: habitNotes
                .filter { !$0.value.isEmpty && $0.key.date >= start && $0.key.date < end }
                .map {
                    HabitNoteDTO(
                        date: Self.habitDayFormatter.string(from: $0.key.date),
                        category: $0.key.group,
                        text: $0.value
                    )
                }
        )
        do {
            try await APIService.saveHabitStructure(structure)
            try await APIService.saveHabitDays(days)
        } catch {
            habitsSavePending = true
            print("Habits save failed: \(error)")
        }
    }
}
