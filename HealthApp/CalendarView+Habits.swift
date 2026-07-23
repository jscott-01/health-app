import SwiftUI

// Habits state logic: selection, clipboard, undo, category/column
// editing, schedules, and reordering. Views live in
// CalendarView+HabitsGrid.swift, persistence in
// CalendarView+HabitsSync.swift.
extension CalendarView {
    // MARK: Habits

    /// Hard cap on subcategory columns per habit group (the counterpart of
    /// `maxMealColumns`), enforced at render and at entry.
    static let maxHabitSubcategories = 12

    /// Hard cap on habit categories, in the same "about ten-ish" family as
    /// `maxMealColumns`: generous for real weekly tracking, structurally
    /// hostile to using the grid as a general life database. Enforce
    /// server-side too once habits persist.
    static let maxHabitCategories = 10

    /// Extra breathing room between category groups' column runs.
    var habitGroupSpacing: CGFloat { 20 }

    /// Floor for the category title/notes column: a bit wider than the
    /// meals view's Nutrition column.
    var habitCategoryColumnBaseWidth: CGFloat { summaryColumnWidth + 16 }

    /// The category title/notes column, per category: the base width grows
    /// to fit a longer name — measured at the title's font, plus room for
    /// the chevron/selection bubble and edge breathing space — up to a cap,
    /// past which the title falls back to scaling down and truncating.
    func habitCategoryColumnWidth(for name: String) -> CGFloat {
        let style: UIFont.TextStyle = isRegularWidth ? .subheadline : .caption1
        let pointSize = UIFont.preferredFont(forTextStyle: style).pointSize
        let font = UIFont.systemFont(ofSize: pointSize, weight: .semibold)
        let nameWidth = ceil((name as NSString).size(withAttributes: [.font: font]).width)
        let needed = nameWidth + 32
        return min(max(habitCategoryColumnBaseWidth, needed), habitCategoryColumnBaseWidth + 32)
    }

    /// Fill behind each category's header run, marking where one category's
    /// columns end and the next begin.
    var habitSectionShading: Color {
        Color(.secondarySystemBackground).opacity(0.6)
    }

    /// Width of the add-column button while editing, mirrored by a row
    /// spacer so groups to its right keep their columns under their headers.
    var habitAddButtonWidth: CGFloat { 28 }

    /// The subcategory columns actually rendered for a group, capped.
    func visibleSubcategories(of group: HabitGroup) -> [String] {
        Array(group.subcategories.prefix(CalendarView.maxHabitSubcategories))
    }

    func habitKey(for date: Date, group: String, subcategory: String) -> HabitCellKey {
        HabitCellKey(
            date: Calendar.current.startOfDay(for: date),
            group: group,
            subcategory: subcategory
        )
    }

    func habitNoteKey(for date: Date, group: String) -> HabitNoteKey {
        HabitNoteKey(date: Calendar.current.startOfDay(for: date), group: group)
    }

    // MARK: Habit selection (Cells sub-mode only)

    var isLayoutHabitsMode: Bool { isEditingHabits && habitsEditMode == .layout }
    var isCellsHabitsMode: Bool { isEditingHabits && habitsEditMode == .cells }
    var isScheduleHabitsMode: Bool { isEditingHabits && habitsEditMode == .schedule }

    /// Width reserved for the selection circles at each group's leading edge
    /// in the Cells sub-mode (category select-all in the header, row circles
    /// beside the day rows), kept identical so the columns stay aligned.
    var habitRowSelectWidth: CGFloat { 24 }

    /// One category's row on one day: every subcategory cell (or the
    /// group-level checkbox for an empty category).
    func dayCategoryKeys(for date: Date, group: HabitGroup) -> [HabitCellKey] {
        let subcategories = group.subcategories.isEmpty ? [""] : visibleSubcategories(of: group)
        return subcategories.map { habitKey(for: date, group: group.name, subcategory: $0) }
    }

    /// Note-column keys for a group's week, feeding category selection.
    func noteColumnKeys(group: String) -> [HabitNoteKey] {
        weekDates.map { habitNoteKey(for: $0, group: group) }
    }

    /// Whole-category selection: every checkbox cell and note cell the
    /// group owns across the visible week.
    func categoryCheckKeys(for group: HabitGroup) -> [HabitCellKey] {
        weekDates.flatMap { dayCategoryKeys(for: $0, group: group) }
    }

    func categoryNoteKeys(for group: HabitGroup) -> [HabitNoteKey] {
        noteColumnKeys(group: group.name)
    }

    /// Tri-state for any bubble: full only when every key it covers (checks
    /// and notes together) is selected.
    func habitSelectionState(checks: [HabitCellKey], notes: [HabitNoteKey]) -> GroupSelectionState {
        let selectedCount = checks.filter(selectedHabitCells.contains).count
            + notes.filter(selectedHabitNotes.contains).count
        if selectedCount == 0 { return .empty }
        return selectedCount == checks.count + notes.count ? .full : .partial
    }

    /// Fully-selected groups deselect; anything less selects the remainder,
    /// matching the meals group-toggle behavior.
    func toggleHabitSelection(checks: [HabitCellKey], notes: [HabitNoteKey]) {
        if checks.allSatisfy(selectedHabitCells.contains),
           notes.allSatisfy(selectedHabitNotes.contains) {
            checks.forEach { selectedHabitCells.remove($0) }
            notes.forEach { selectedHabitNotes.remove($0) }
        } else {
            selectedHabitCells.formUnion(checks)
            selectedHabitNotes.formUnion(notes)
        }
    }

    func categorySelectionState(for group: HabitGroup) -> GroupSelectionState {
        habitSelectionState(checks: categoryCheckKeys(for: group), notes: categoryNoteKeys(for: group))
    }

    func toggleCategorySelection(for group: HabitGroup) {
        toggleHabitSelection(checks: categoryCheckKeys(for: group), notes: categoryNoteKeys(for: group))
    }

    /// One checkbox column's week (an empty category's single column is
    /// keyed by the empty subcategory).
    func columnHabitKeys(group: String, subcategory: String) -> [HabitCellKey] {
        weekDates.map { habitKey(for: $0, group: group, subcategory: subcategory) }
    }

    func columnSelectionState(group: String, subcategory: String) -> GroupSelectionState {
        habitSelectionState(checks: columnHabitKeys(group: group, subcategory: subcategory), notes: [])
    }

    func toggleColumnSelection(group: String, subcategory: String) {
        toggleHabitSelection(checks: columnHabitKeys(group: group, subcategory: subcategory), notes: [])
    }

    func noteColumnSelectionState(for group: String) -> GroupSelectionState {
        habitSelectionState(checks: [], notes: noteColumnKeys(group: group))
    }

    func toggleNoteColumnSelection(for group: String) {
        toggleHabitSelection(checks: [], notes: noteColumnKeys(group: group))
    }

    /// One category's day row: its checkbox cells plus that day's note.
    /// Only offered for populated groups — an empty category's "row" is a
    /// single cell, already covered by cell and column selection.
    func rowSelectionState(for date: Date, group: HabitGroup) -> GroupSelectionState {
        habitSelectionState(
            checks: dayCategoryKeys(for: date, group: group),
            notes: [habitNoteKey(for: date, group: group.name)]
        )
    }

    func toggleRowSelection(for date: Date, group: HabitGroup) {
        toggleHabitSelection(
            checks: dayCategoryKeys(for: date, group: group),
            notes: [habitNoteKey(for: date, group: group.name)]
        )
    }

    // MARK: Habit copy / paste / clear (edit mode only)

    /// Every checkbox column in display order, across all groups (an empty
    /// category contributes its group-level checkbox column).
    var habitColumnOrder: [(group: String, subcategory: String)] {
        habitGroups.flatMap { group in
            (group.subcategories.isEmpty ? [""] : visibleSubcategories(of: group))
                .map { (group.name, $0) }
        }
    }

    func habitColumnIndex(group: String, subcategory: String) -> Int? {
        habitColumnOrder.firstIndex { $0.group == group && $0.subcategory == subcategory }
    }

    func setChecked(_ checked: Bool, for key: HabitCellKey) {
        if checked {
            checkedHabits.insert(key)
        } else {
            checkedHabits.remove(key)
        }
    }

    /// Every group's notes column in display order — the column space for
    /// the notes clipboard. Every category owns a notes column, including
    /// ones whose single check column is still unnamed.
    var habitNoteColumnOrder: [String] {
        habitGroups.map(\.name)
    }

    func setNote(_ text: String, for key: HabitNoteKey) {
        if text.isEmpty {
            habitNotes.removeValue(forKey: key)
        } else {
            habitNotes[key] = text
        }
    }

    /// Captures the selection's check and note patterns, each relative to
    /// its own top-left cell, and marks the sources with the dashed copied
    /// outline. The two lanes anchor independently — they're different
    /// value types and never cross on paste.
    func copySelectedHabitCells() {
        let calendar = Calendar.current
        let checkItems: [(date: Date, column: Int, checked: Bool)] = selectedHabitCells.compactMap { key in
            guard let column = habitColumnIndex(group: key.group, subcategory: key.subcategory) else { return nil }
            return (key.date, column, checkedHabits.contains(key))
        }
        let noteItems: [(date: Date, column: Int, text: String)] = selectedHabitNotes.compactMap { key in
            guard let column = habitNoteColumnOrder.firstIndex(of: key.group) else { return nil }
            return (key.date, column, habitNotes[key] ?? "")
        }
        guard !checkItems.isEmpty || !noteItems.isEmpty else { return }
        if let anchor = checkItems.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
            habitClipboard = checkItems.map {
                HabitClipboardCell(
                    dayOffset: calendar.dateComponents([.day], from: anchor.date, to: $0.date).day ?? 0,
                    columnOffset: $0.column - anchor.column,
                    isChecked: $0.checked
                )
            }
        } else {
            habitClipboard = []
        }
        if let anchor = noteItems.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
            habitNotesClipboard = noteItems.map {
                HabitNotesClipboardCell(
                    dayOffset: calendar.dateComponents([.day], from: anchor.date, to: $0.date).day ?? 0,
                    columnOffset: $0.column - anchor.column,
                    text: $0.text
                )
            }
        } else {
            habitNotesClipboard = []
        }
        copiedHabitCells = selectedHabitCells
        copiedHabitNotes = selectedHabitNotes
        selectedHabitCells.removeAll()
        selectedHabitNotes.removeAll()
    }

    /// True when paste would actually do something: each clipboard lane
    /// only pairs with a same-typed selection.
    var canPasteHabits: Bool {
        (!habitClipboard.isEmpty && !selectedHabitCells.isEmpty)
            || (!habitNotesClipboard.isEmpty && !selectedHabitNotes.isEmpty)
    }

    /// Applies each clipboard lane to its same-typed selection, then
    /// deselects — the meals settle-after-acting behavior. A single copied
    /// cell fills every selected cell of its type; a multi-cell pattern
    /// anchors at that type's top-left selected cell, skipping cells that
    /// would land outside the visible week or the existing columns.
    /// Type-mismatched combinations are simply no-ops.
    func pasteHabitClipboard() {
        guard canPasteHabits else { return }
        snapshotHabitsState()
        let calendar = Calendar.current
        if !habitClipboard.isEmpty, !selectedHabitCells.isEmpty {
            if habitClipboard.count == 1, let cell = habitClipboard.first {
                for key in selectedHabitCells {
                    setChecked(cell.isChecked, for: key)
                }
            } else {
                let targets: [(date: Date, column: Int)] = selectedHabitCells.compactMap { key in
                    guard let column = habitColumnIndex(group: key.group, subcategory: key.subcategory) else { return nil }
                    return (key.date, column)
                }
                if let anchor = targets.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
                    for cell in habitClipboard {
                        guard let date = calendar.date(byAdding: .day, value: cell.dayOffset, to: anchor.date) else { continue }
                        let column = anchor.column + cell.columnOffset
                        guard weekDates.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
                              column >= 0, column < habitColumnOrder.count else { continue }
                        let target = habitColumnOrder[column]
                        setChecked(cell.isChecked, for: habitKey(for: date, group: target.group, subcategory: target.subcategory))
                    }
                }
            }
        }
        if !habitNotesClipboard.isEmpty, !selectedHabitNotes.isEmpty {
            if habitNotesClipboard.count == 1, let cell = habitNotesClipboard.first {
                for key in selectedHabitNotes {
                    setNote(cell.text, for: key)
                }
            } else {
                let targets: [(date: Date, column: Int)] = selectedHabitNotes.compactMap { key in
                    guard let column = habitNoteColumnOrder.firstIndex(of: key.group) else { return nil }
                    return (key.date, column)
                }
                if let anchor = targets.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
                    for cell in habitNotesClipboard {
                        guard let date = calendar.date(byAdding: .day, value: cell.dayOffset, to: anchor.date) else { continue }
                        let column = anchor.column + cell.columnOffset
                        guard weekDates.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
                              column >= 0, column < habitNoteColumnOrder.count else { continue }
                        setNote(cell.text, for: habitNoteKey(for: date, group: habitNoteColumnOrder[column]))
                    }
                }
            }
        }
        selectedHabitCells.removeAll()
        selectedHabitNotes.removeAll()
        copiedHabitCells.removeAll()
        copiedHabitNotes.removeAll()
        scheduleHabitsSave()
    }

    /// Unchecks every selected cell and empties every selected note, then
    /// deselects.
    func clearSelectedHabitCells() {
        guard habitSelectionHasContent else { return }
        snapshotHabitsState()
        checkedHabits.subtract(selectedHabitCells)
        for key in selectedHabitNotes {
            habitNotes.removeValue(forKey: key)
        }
        selectedHabitCells.removeAll()
        selectedHabitNotes.removeAll()
        scheduleHabitsSave()
    }

    // MARK: Habit editing

    var currentHabitsSnapshot: HabitsSnapshot {
        HabitsSnapshot(groups: habitGroups, checked: checkedHabits, notes: habitNotes, schedules: habitSchedules)
    }

    /// Pushed before every structural mutation, like the meal grid's
    /// `snapshotCalendarState`; a new action invalidates the redo stack.
    func snapshotHabitsState() {
        habitsUndoStack.append(currentHabitsSnapshot)
        habitsRedoStack.removeAll()
    }

    func undoHabits() {
        guard let snapshot = habitsUndoStack.popLast() else { return }
        habitsRedoStack.append(currentHabitsSnapshot)
        habitGroups = snapshot.groups
        checkedHabits = snapshot.checked
        habitNotes = snapshot.notes
        habitSchedules = snapshot.schedules
        refreshPlanAfterHistoryStep()
        scheduleHabitsSave()
    }

    func redoHabits() {
        guard let snapshot = habitsRedoStack.popLast() else { return }
        habitsUndoStack.append(currentHabitsSnapshot)
        habitGroups = snapshot.groups
        checkedHabits = snapshot.checked
        habitNotes = snapshot.notes
        habitSchedules = snapshot.schedules
        refreshPlanAfterHistoryStep()
        scheduleHabitsSave()
    }

    /// While Plan mode is open, a history step re-seeds the drafts so the
    /// view reflects the restored schedules — discarding any un-Set draft
    /// edits, which is what "undo" should mean there — and closes the
    /// editor bar in case the step removed its target group.
    func refreshPlanAfterHistoryStep() {
        guard habitsEditMode == .schedule else { return }
        reseedScheduleDrafts()
        habitNoteEditTarget = nil
    }

    /// Queues the duplicate-name alert a beat after the add/rename alert
    /// dismisses — presenting the second alert in the same update as the
    /// first one's dismissal can silently drop it.
    func warnDuplicateName(_ message: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            duplicateNameWarning = message
        }
    }

    func addCategory() {
        let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        newCategoryName = ""
        guard !name.isEmpty,
              habitGroups.count < CalendarView.maxHabitCategories
        else { return }
        if habitGroups.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            warnDuplicateName("A category named \"\(name)\" already exists.")
            return
        }
        snapshotHabitsState()
        // No insertion animation: the new category lands at the far right,
        // almost always offscreen, so animating it only read as a pause
        // before the reveal scroll. An instant append also can't race the
        // scroll's trailing-offset math the way the animated one did —
        // the scroll itself is the reveal.
        habitGroups.append(HabitGroup(name: name, subcategories: []))
        pendingCategoryScroll = name
        scheduleHabitsSave()
    }

    func addSubcategory(to groupName: String) {
        let name = newSubcategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        newSubcategoryName = ""
        guard let index = habitGroups.firstIndex(where: { $0.name == groupName }),
              !name.isEmpty,
              habitGroups[index].subcategories.count < CalendarView.maxHabitSubcategories
        else { return }
        if habitGroups[index].subcategories.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            warnDuplicateName("\(groupName) already has a column named \"\(name)\".")
            return
        }
        snapshotHabitsState()
        let isFirstColumn = habitGroups[index].subcategories.isEmpty
        withAnimation { habitGroups[index].subcategories.append(name) }
        if isFirstColumn {
            // The first add names the category's existing unnamed column,
            // so its checks migrate to the new name instead of stranding
            // under the empty-subcategory key.
            func rekeyed(_ key: HabitCellKey) -> HabitCellKey {
                key.group == groupName && key.subcategory == ""
                    ? HabitCellKey(date: key.date, group: groupName, subcategory: name)
                    : key
            }
            checkedHabits = Set(checkedHabits.map(rekeyed))
            selectedHabitCells = Set(selectedHabitCells.map(rekeyed))
            copiedHabitCells = Set(copiedHabitCells.map(rekeyed))
        }
        scheduleHabitsSave()
    }

    /// Renames a category and re-keys every store that used the old name
    /// (checks, notes, collapse state, selection, copied markers).
    func renameCategory(_ oldName: String, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = habitGroups.firstIndex(where: { $0.name == oldName }),
              !name.isEmpty, name != oldName
        else { return }
        if habitGroups.contains(where: { $0.name != oldName && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            warnDuplicateName("A category named \"\(name)\" already exists.")
            return
        }
        snapshotHabitsState()
        withAnimation { habitGroups[index].name = name }
        checkedHabits = Set(checkedHabits.map {
            $0.group == oldName ? HabitCellKey(date: $0.date, group: name, subcategory: $0.subcategory) : $0
        })
        habitNotes = Dictionary(uniqueKeysWithValues: habitNotes.map { key, value in
            (key.group == oldName ? HabitNoteKey(date: key.date, group: name) : key, value)
        })
        if collapsedGroups.remove(oldName) != nil {
            collapsedGroups.insert(name)
        }
        if let schedule = habitSchedules.removeValue(forKey: oldName) {
            habitSchedules[name] = schedule
        }
        if let draft = scheduleDrafts.removeValue(forKey: oldName) {
            scheduleDrafts[name] = draft
        }
        selectedHabitCells = Set(selectedHabitCells.map {
            $0.group == oldName ? HabitCellKey(date: $0.date, group: name, subcategory: $0.subcategory) : $0
        })
        copiedHabitCells = Set(copiedHabitCells.map {
            $0.group == oldName ? HabitCellKey(date: $0.date, group: name, subcategory: $0.subcategory) : $0
        })
        selectedHabitNotes = Set(selectedHabitNotes.map {
            $0.group == oldName ? HabitNoteKey(date: $0.date, group: name) : $0
        })
        copiedHabitNotes = Set(copiedHabitNotes.map {
            $0.group == oldName ? HabitNoteKey(date: $0.date, group: name) : $0
        })
        scheduleHabitsSave()
    }

    /// Renames a subcategory column, re-keying its checks, selection, and
    /// copied markers.
    func renameSubcategory(in groupName: String, from oldName: String, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = habitGroups.firstIndex(where: { $0.name == groupName }),
              let subIndex = habitGroups[index].subcategories.firstIndex(of: oldName),
              !name.isEmpty, name != oldName
        else { return }
        if habitGroups[index].subcategories.contains(where: { $0 != oldName && $0.caseInsensitiveCompare(name) == .orderedSame }) {
            warnDuplicateName("\(groupName) already has a column named \"\(name)\".")
            return
        }
        snapshotHabitsState()
        withAnimation { habitGroups[index].subcategories[subIndex] = name }
        func rekeyed(_ key: HabitCellKey) -> HabitCellKey {
            key.group == groupName && key.subcategory == oldName
                ? HabitCellKey(date: key.date, group: groupName, subcategory: name)
                : key
        }
        checkedHabits = Set(checkedHabits.map(rekeyed))
        selectedHabitCells = Set(selectedHabitCells.map(rekeyed))
        copiedHabitCells = Set(copiedHabitCells.map(rekeyed))
        scheduleHabitsSave()
    }

    func removeSubcategory(_ subcategory: String, from groupName: String) {
        guard let index = habitGroups.firstIndex(where: { $0.name == groupName }) else { return }
        snapshotHabitsState()
        withAnimation { habitGroups[index].subcategories.removeAll { $0 == subcategory } }
        // Drop the column's checks so a later same-named column starts clean.
        // Removing the last named column reverts the category to its
        // unnamed single-column state: the notes column, collapse state,
        // and note selection all persist because the category's shape
        // doesn't change — only the column's name and checks go.
        checkedHabits = checkedHabits.filter { $0.group != groupName || $0.subcategory != subcategory }
        selectedHabitCells = selectedHabitCells.filter { $0.group != groupName || $0.subcategory != subcategory }
        copiedHabitCells = copiedHabitCells.filter { $0.group != groupName || $0.subcategory != subcategory }
        scheduleHabitsSave()
    }

    /// Fetches the category's all-time row counts, then raises the
    /// remove-confirmation alert — so "delete two years of data" reads
    /// differently from "delete an empty category". Flushes pending saves
    /// first so the counts include this session's edits; a failed fetch
    /// (server down) still shows the alert, with the generic warning.
    func requestCategoryRemoval(_ groupName: String) {
        Task {
            await flushPendingHabitsSave()
            categoryRemovalStats = try? await APIService.fetchHabitCategoryStats(name: groupName)
            categoryPendingRemoval = groupName
        }
    }

    func removeCategory(_ groupName: String) {
        snapshotHabitsState()
        withAnimation { habitGroups.removeAll { $0.name == groupName } }
        checkedHabits = checkedHabits.filter { $0.group != groupName }
        habitNotes = habitNotes.filter { $0.key.group != groupName }
        selectedHabitCells = selectedHabitCells.filter { $0.group != groupName }
        copiedHabitCells = copiedHabitCells.filter { $0.group != groupName }
        selectedHabitNotes = selectedHabitNotes.filter { $0.group != groupName }
        copiedHabitNotes = copiedHabitNotes.filter { $0.group != groupName }
        collapsedGroups.remove(groupName)
        habitSchedules.removeValue(forKey: groupName)
        scheduleDrafts.removeValue(forKey: groupName)
        scheduleHabitsSave()
    }

    // MARK: Habit schedules (Schedule sub-mode)

    /// The saved template texts for a group, or a blank week if none.
    func savedScheduleTexts(for group: String) -> [String] {
        habitSchedules[group]?.texts ?? Array(repeating: "", count: 7)
    }

    /// Rebuilds every category's working draft from the saved schedules —
    /// on entering Plan mode, and after undo/redo while in it (the history
    /// restores `habitSchedules`, but Plan displays the drafts).
    func reseedScheduleDrafts() {
        var drafts: [String: [String]] = [:]
        for group in habitGroups {
            drafts[group.name] = savedScheduleTexts(for: group.name)
        }
        scheduleDrafts = drafts
    }

    /// A category's Set button lights up only once its draft differs from
    /// the saved schedule.
    func scheduleDraftIsDirty(for group: String) -> Bool {
        guard let draft = scheduleDrafts[group] else { return false }
        return draft != savedScheduleTexts(for: group)
    }

    /// Commits a category's draft. An all-blank draft removes the schedule
    /// outright. Effective from the real current week — not the visible
    /// one — so past weeks never pick up template text retroactively.
    func setSchedule(for group: String) {
        guard let draft = scheduleDrafts[group], scheduleDraftIsDirty(for: group) else { return }
        snapshotHabitsState()
        if draft.allSatisfy(\.isEmpty) {
            habitSchedules.removeValue(forKey: group)
        } else {
            habitSchedules[group] = HabitSchedule(
                texts: draft,
                effectiveFrom: CalendarView.startOfWeek(for: Date())
            )
        }
        scheduleHabitsSave()
    }

    /// 0–6 position of a date within its Mon–Sun week, matching the grid's
    /// row order and the schedule arrays' indexing.
    func weekdayIndex(of date: Date) -> Int {
        let weekStart = CalendarView.startOfWeek(for: date)
        let offset = Calendar.current.dateComponents([.day], from: weekStart, to: date).day ?? 0
        return min(max(offset, 0), 6)
    }

    /// The template text a date's note cell falls back to when it has no
    /// stored note, or nil when no schedule applies.
    func scheduleText(for date: Date, group: String) -> String? {
        guard let schedule = habitSchedules[group], date >= schedule.effectiveFrom else { return nil }
        let index = weekdayIndex(of: date)
        guard !schedule.texts[index].isEmpty else { return nil }
        return schedule.texts[index]
    }

    // MARK: Habit reordering (normal view)

    /// Moves the dragged category into the target's position; everything
    /// between them shifts one slot toward the gap. Order is presentation
    /// only — every store is keyed by name — so nothing re-keys, and no
    /// undo snapshot: these run outside the edit session, and dragging
    /// back is the undo.
    func moveCategory(named name: String, toPositionOf targetName: String) -> Bool {
        guard name != targetName,
              let from = habitGroups.firstIndex(where: { $0.name == name }),
              let to = habitGroups.firstIndex(where: { $0.name == targetName })
        else { return false }
        withAnimation {
            let moved = habitGroups.remove(at: from)
            habitGroups.insert(moved, at: to)
        }
        scheduleHabitsSave()
        return true
    }

    /// Same move, for a subcategory column within its own group.
    func moveSubcategory(in groupName: String, named name: String, toPositionOf targetName: String) -> Bool {
        guard name != targetName,
              let groupIndex = habitGroups.firstIndex(where: { $0.name == groupName }),
              let from = habitGroups[groupIndex].subcategories.firstIndex(of: name),
              let to = habitGroups[groupIndex].subcategories.firstIndex(of: targetName)
        else { return false }
        withAnimation {
            let moved = habitGroups[groupIndex].subcategories.remove(at: from)
            habitGroups[groupIndex].subcategories.insert(moved, at: to)
        }
        scheduleHabitsSave()
        return true
    }

    /// True once at least one selected cell is actually checked — the
    /// habits counterpart of `selectionHasFocusedContent`: copy and Clear
    /// only light up when the selection holds something to act on.
    var habitSelectionHasContent: Bool {
        selectedHabitCells.contains { checkedHabits.contains($0) }
            || selectedHabitNotes.contains { !(habitNotes[$0] ?? "").isEmpty }
    }

    /// Habits counterpart of `editClipboardControls`, with the same
    /// enablement rules: copy/Clear need a selection with content, paste
    /// needs a clipboard and a target selection.
    var habitsClipboardControls: some View {
        HStack(spacing: 16) {
            Button {
                withAnimation { copySelectedHabitCells() }
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 16))
            }
            .foregroundStyle(habitSelectionHasContent ? Color.blue : Color.blue.opacity(0.35))
            .disabled(!habitSelectionHasContent)
            Button {
                withAnimation { pasteHabitClipboard() }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 16))
            }
            .foregroundStyle(canPasteHabits ? Color.blue : Color.blue.opacity(0.35))
            .disabled(!canPasteHabits)
            Button("Clear") {
                withAnimation { clearSelectedHabitCells() }
            }
            .foregroundStyle(habitSelectionHasContent ? Color.red : Color.red.opacity(0.35))
            .disabled(!habitSelectionHasContent)
        }
    }

    /// Habits-edit counterpart of `undoRedoControls`, same styling.
    var habitsUndoRedoControls: some View {
        HStack(spacing: 22) {
            Button {
                withAnimation { undoHabits() }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(habitsUndoStack.isEmpty ? Color.primary.opacity(0.3) : Color.primary)
            .disabled(habitsUndoStack.isEmpty)
            Button {
                withAnimation { redoHabits() }
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(habitsRedoStack.isEmpty ? Color.primary.opacity(0.3) : Color.primary)
            .disabled(habitsRedoStack.isEmpty)
        }
    }

}
