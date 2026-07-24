import SwiftUI

/// Owns all persistent habit data and its backend sync, plus the
/// edit-session selection/clipboard/undo state — the habits counterpart of
/// `MealPlanningCoordinator`. Views keep only UI state (edit mode, alert
/// plumbing, schedule drafts, drag and editor-bar targets).
///
/// Persistence: a `didSet` on each of the five data stores schedules a
/// debounced re-save of structure + the loaded day window (guarded by
/// `isApplyingRemoteData`), so mutation sites never have to remember to
/// save manually. See notes/habits-backend-notes.md for the single-user
/// shortcuts the sync shape takes.
@MainActor
final class HabitsCoordinator: ObservableObject {
    /// Hard cap on subcategory columns per habit group (the counterpart of
    /// the meals grid's `maxMealColumns`), enforced at render and at entry.
    static let maxSubcategories = 12

    /// Hard cap on habit categories: generous for real weekly tracking,
    /// structurally hostile to using the grid as a general life database.
    /// Mirrored server-side in PUT /habits/structure.
    static let maxCategories = 10

    // MARK: Data (persisted)

    @Published var groups: [HabitGroup] = [
        // Supplements ships in the default unnamed-column shape: notes hold
        // the day's plan, the single unnamed checkbox says taken.
        HabitGroup(name: "Supplements", subcategories: []),
        HabitGroup(name: "Exercise", subcategories: ["Cardio", "Upper", "Lower", "Core"]),
    ] { didSet { scheduleSave() } }
    @Published var checked: Set<HabitCellKey> = [] { didSet { scheduleSave() } }
    @Published var notes: [HabitNoteKey: String] = [:] { didSet { scheduleSave() } }
    @Published var schedules: [String: HabitSchedule] = [:] { didSet { scheduleSave() } }
    @Published var collapsedGroups: Set<String> = [] { didSet { scheduleSave() } }

    // MARK: Edit-session state (never saved)

    @Published var selectedCells: Set<HabitCellKey> = []
    @Published var selectedNotes: Set<HabitNoteKey> = []
    @Published var copiedCells: Set<HabitCellKey> = []
    @Published var copiedNotes: Set<HabitNoteKey> = []
    @Published private(set) var undoStack: [HabitsSnapshot] = []
    @Published private(set) var redoStack: [HabitsSnapshot] = []
    // Not published: every clipboard change co-occurs with a published one
    // (copied markers, selection), which is what re-renders the controls.
    private var checkClipboard: [HabitClipboardCell] = []
    private var notesClipboard: [HabitNotesClipboardCell] = []

    /// What a structure edit did, so the view can react (scroll to a new
    /// category, raise the duplicate-name alert) without owning the rules.
    enum EditOutcome: Equatable {
        case done
        case rejected(String)
        case ignored
    }

    private func key(for date: Date, group: String, subcategory: String) -> HabitCellKey {
        HabitCellKey(date: Calendar.current.startOfDay(for: date), group: group, subcategory: subcategory)
    }

    private func noteKey(for date: Date, group: String) -> HabitNoteKey {
        HabitNoteKey(date: Calendar.current.startOfDay(for: date), group: group)
    }

    // MARK: Selection

    /// Tri-state for any bubble: full only when every key it covers (checks
    /// and notes together) is selected.
    func selectionState(checks: [HabitCellKey], notes noteKeys: [HabitNoteKey]) -> GroupSelectionState {
        let selectedCount = checks.filter(selectedCells.contains).count
            + noteKeys.filter(selectedNotes.contains).count
        if selectedCount == 0 { return .empty }
        return selectedCount == checks.count + noteKeys.count ? .full : .partial
    }

    /// Fully-selected groups deselect; anything less selects the remainder,
    /// matching the meals group-toggle behavior.
    func toggleSelection(checks: [HabitCellKey], notes noteKeys: [HabitNoteKey]) {
        if checks.allSatisfy(selectedCells.contains),
           noteKeys.allSatisfy(selectedNotes.contains) {
            checks.forEach { selectedCells.remove($0) }
            noteKeys.forEach { selectedNotes.remove($0) }
        } else {
            selectedCells.formUnion(checks)
            selectedNotes.formUnion(noteKeys)
        }
    }

    /// True once at least one selected cell holds content: copy and Clear
    /// only light up when the selection has something to act on.
    var selectionHasContent: Bool {
        selectedCells.contains { checked.contains($0) }
            || selectedNotes.contains { !(notes[$0] ?? "").isEmpty }
    }

    // MARK: Copy / paste / clear

    /// Every checkbox column in display order, across all groups (an empty
    /// category contributes its unnamed group-level column).
    var columnOrder: [(group: String, subcategory: String)] {
        groups.flatMap { group in
            (group.subcategories.isEmpty ? [""] : group.subcategories)
                .map { (group.name, $0) }
        }
    }

    private func columnIndex(group: String, subcategory: String) -> Int? {
        columnOrder.firstIndex { $0.group == group && $0.subcategory == subcategory }
    }

    /// Every group's notes column in display order — the column space for
    /// the notes clipboard.
    var noteColumnOrder: [String] {
        groups.map(\.name)
    }

    func setChecked(_ isChecked: Bool, for key: HabitCellKey) {
        if isChecked {
            checked.insert(key)
        } else {
            checked.remove(key)
        }
    }

    func toggleCheck(_ key: HabitCellKey) {
        setChecked(!checked.contains(key), for: key)
    }

    func setNote(_ text: String, for key: HabitNoteKey) {
        if text.isEmpty {
            notes.removeValue(forKey: key)
        } else {
            notes[key] = text
        }
    }

    /// Captures the selection's check and note patterns, each relative to
    /// its own top-left cell, and marks the sources with the dashed copied
    /// outline. The two lanes anchor independently — they're different
    /// value types and never cross on paste.
    func copySelection() {
        let calendar = Calendar.current
        let checkItems: [(date: Date, column: Int, checked: Bool)] = selectedCells.compactMap { key in
            guard let column = columnIndex(group: key.group, subcategory: key.subcategory) else { return nil }
            return (key.date, column, checked.contains(key))
        }
        let noteItems: [(date: Date, column: Int, text: String)] = selectedNotes.compactMap { key in
            guard let column = noteColumnOrder.firstIndex(of: key.group) else { return nil }
            return (key.date, column, notes[key] ?? "")
        }
        guard !checkItems.isEmpty || !noteItems.isEmpty else { return }
        if let anchor = checkItems.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
            checkClipboard = checkItems.map {
                HabitClipboardCell(
                    dayOffset: calendar.dateComponents([.day], from: anchor.date, to: $0.date).day ?? 0,
                    columnOffset: $0.column - anchor.column,
                    isChecked: $0.checked
                )
            }
        } else {
            checkClipboard = []
        }
        if let anchor = noteItems.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
            notesClipboard = noteItems.map {
                HabitNotesClipboardCell(
                    dayOffset: calendar.dateComponents([.day], from: anchor.date, to: $0.date).day ?? 0,
                    columnOffset: $0.column - anchor.column,
                    text: $0.text
                )
            }
        } else {
            notesClipboard = []
        }
        copiedCells = selectedCells
        copiedNotes = selectedNotes
        selectedCells.removeAll()
        selectedNotes.removeAll()
    }

    /// True when paste would actually do something: each clipboard lane
    /// only pairs with a same-typed selection.
    var canPaste: Bool {
        (!checkClipboard.isEmpty && !selectedCells.isEmpty)
            || (!notesClipboard.isEmpty && !selectedNotes.isEmpty)
    }

    /// Applies each clipboard lane to its same-typed selection, then
    /// deselects — the meals settle-after-acting behavior. A single copied
    /// cell fills every selected cell of its type; a multi-cell pattern
    /// anchors at that type's top-left selected cell, skipping cells that
    /// would land outside the given week or the existing columns.
    func paste(within weekDates: [Date]) {
        guard canPaste else { return }
        snapshotState()
        let calendar = Calendar.current
        if !checkClipboard.isEmpty, !selectedCells.isEmpty {
            if checkClipboard.count == 1, let cell = checkClipboard.first {
                for key in selectedCells {
                    setChecked(cell.isChecked, for: key)
                }
            } else {
                let targets: [(date: Date, column: Int)] = selectedCells.compactMap { key in
                    guard let column = columnIndex(group: key.group, subcategory: key.subcategory) else { return nil }
                    return (key.date, column)
                }
                if let anchor = targets.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
                    for cell in checkClipboard {
                        guard let date = calendar.date(byAdding: .day, value: cell.dayOffset, to: anchor.date) else { continue }
                        let column = anchor.column + cell.columnOffset
                        guard weekDates.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
                              column >= 0, column < columnOrder.count else { continue }
                        let target = columnOrder[column]
                        setChecked(cell.isChecked, for: key(for: date, group: target.group, subcategory: target.subcategory))
                    }
                }
            }
        }
        if !notesClipboard.isEmpty, !selectedNotes.isEmpty {
            if notesClipboard.count == 1, let cell = notesClipboard.first {
                for key in selectedNotes {
                    setNote(cell.text, for: key)
                }
            } else {
                let targets: [(date: Date, column: Int)] = selectedNotes.compactMap { key in
                    guard let column = noteColumnOrder.firstIndex(of: key.group) else { return nil }
                    return (key.date, column)
                }
                if let anchor = targets.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
                    for cell in notesClipboard {
                        guard let date = calendar.date(byAdding: .day, value: cell.dayOffset, to: anchor.date) else { continue }
                        let column = anchor.column + cell.columnOffset
                        guard weekDates.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
                              column >= 0, column < noteColumnOrder.count else { continue }
                        setNote(cell.text, for: noteKey(for: date, group: noteColumnOrder[column]))
                    }
                }
            }
        }
        selectedCells.removeAll()
        selectedNotes.removeAll()
        copiedCells.removeAll()
        copiedNotes.removeAll()
    }

    /// Unchecks every selected cell and empties every selected note, then
    /// deselects.
    func clearSelectedContent() {
        guard selectionHasContent else { return }
        snapshotState()
        checked.subtract(selectedCells)
        for key in selectedNotes {
            notes.removeValue(forKey: key)
        }
        selectedCells.removeAll()
        selectedNotes.removeAll()
    }

    // MARK: Undo / redo

    private var currentSnapshot: HabitsSnapshot {
        HabitsSnapshot(groups: groups, checked: checked, notes: notes, schedules: schedules)
    }

    /// Pushed before every structural mutation; a new action invalidates
    /// the redo stack.
    private func snapshotState() {
        undoStack.append(currentSnapshot)
        redoStack.removeAll()
    }

    func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        redoStack.append(currentSnapshot)
        restore(snapshot)
    }

    func redo() {
        guard let snapshot = redoStack.popLast() else { return }
        undoStack.append(currentSnapshot)
        restore(snapshot)
    }

    private func restore(_ snapshot: HabitsSnapshot) {
        groups = snapshot.groups
        checked = snapshot.checked
        notes = snapshot.notes
        schedules = snapshot.schedules
    }

    /// Drops everything scoped to an edit session: history, selection,
    /// clipboards, and copied markers.
    func endEditSession() {
        undoStack.removeAll()
        redoStack.removeAll()
        selectedCells.removeAll()
        selectedNotes.removeAll()
        copiedCells.removeAll()
        copiedNotes.removeAll()
        checkClipboard.removeAll()
        notesClipboard.removeAll()
    }

    // MARK: Structure edits

    func addCategory(named rawName: String) -> EditOutcome {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, groups.count < Self.maxCategories else { return .ignored }
        if groups.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return .rejected("A category named \"\(name)\" already exists.")
        }
        snapshotState()
        // No insertion animation: the new category lands at the far right,
        // almost always offscreen, and the view's reveal scroll is the
        // actual reveal.
        groups.append(HabitGroup(name: name, subcategories: []))
        return .done
    }

    func addSubcategory(to groupName: String, named rawName: String) -> EditOutcome {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = groups.firstIndex(where: { $0.name == groupName }),
              !name.isEmpty,
              groups[index].subcategories.count < Self.maxSubcategories
        else { return .ignored }
        if groups[index].subcategories.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return .rejected("\(groupName) already has a column named \"\(name)\".")
        }
        snapshotState()
        let isFirstColumn = groups[index].subcategories.isEmpty
        withAnimation { groups[index].subcategories.append(name) }
        if isFirstColumn {
            // The first add names the category's existing unnamed column,
            // so its checks migrate to the new name instead of stranding
            // under the empty-subcategory key.
            func rekeyed(_ key: HabitCellKey) -> HabitCellKey {
                key.group == groupName && key.subcategory == ""
                    ? HabitCellKey(date: key.date, group: groupName, subcategory: name)
                    : key
            }
            checked = Set(checked.map(rekeyed))
            selectedCells = Set(selectedCells.map(rekeyed))
            copiedCells = Set(copiedCells.map(rekeyed))
        }
        return .done
    }

    /// Renames a category and re-keys every store that used the old name
    /// (checks, notes, collapse state, schedule, selection, copied markers).
    func renameCategory(_ oldName: String, to newName: String) -> EditOutcome {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = groups.firstIndex(where: { $0.name == oldName }),
              !name.isEmpty, name != oldName
        else { return .ignored }
        if groups.contains(where: { $0.name != oldName && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return .rejected("A category named \"\(name)\" already exists.")
        }
        snapshotState()
        withAnimation { groups[index].name = name }
        checked = Set(checked.map {
            $0.group == oldName ? HabitCellKey(date: $0.date, group: name, subcategory: $0.subcategory) : $0
        })
        notes = Dictionary(uniqueKeysWithValues: notes.map { key, value in
            (key.group == oldName ? HabitNoteKey(date: key.date, group: name) : key, value)
        })
        if collapsedGroups.remove(oldName) != nil {
            collapsedGroups.insert(name)
        }
        if let schedule = schedules.removeValue(forKey: oldName) {
            schedules[name] = schedule
        }
        selectedCells = Set(selectedCells.map {
            $0.group == oldName ? HabitCellKey(date: $0.date, group: name, subcategory: $0.subcategory) : $0
        })
        copiedCells = Set(copiedCells.map {
            $0.group == oldName ? HabitCellKey(date: $0.date, group: name, subcategory: $0.subcategory) : $0
        })
        selectedNotes = Set(selectedNotes.map {
            $0.group == oldName ? HabitNoteKey(date: $0.date, group: name) : $0
        })
        copiedNotes = Set(copiedNotes.map {
            $0.group == oldName ? HabitNoteKey(date: $0.date, group: name) : $0
        })
        return .done
    }

    /// Renames a subcategory column, re-keying its checks, selection, and
    /// copied markers.
    func renameSubcategory(in groupName: String, from oldName: String, to newName: String) -> EditOutcome {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = groups.firstIndex(where: { $0.name == groupName }),
              let subIndex = groups[index].subcategories.firstIndex(of: oldName),
              !name.isEmpty, name != oldName
        else { return .ignored }
        if groups[index].subcategories.contains(where: { $0 != oldName && $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return .rejected("\(groupName) already has a column named \"\(name)\".")
        }
        snapshotState()
        withAnimation { groups[index].subcategories[subIndex] = name }
        func rekeyed(_ key: HabitCellKey) -> HabitCellKey {
            key.group == groupName && key.subcategory == oldName
                ? HabitCellKey(date: key.date, group: groupName, subcategory: name)
                : key
        }
        checked = Set(checked.map(rekeyed))
        selectedCells = Set(selectedCells.map(rekeyed))
        copiedCells = Set(copiedCells.map(rekeyed))
        return .done
    }

    func removeSubcategory(_ subcategory: String, from groupName: String) {
        guard let index = groups.firstIndex(where: { $0.name == groupName }) else { return }
        snapshotState()
        withAnimation { groups[index].subcategories.removeAll { $0 == subcategory } }
        // Drop the column's checks so a later same-named column starts clean.
        // Removing the last named column reverts the category to its
        // unnamed single-column state: the notes column, collapse state,
        // and note selection all persist because the category's shape
        // doesn't change — only the column's name and checks go.
        checked = checked.filter { $0.group != groupName || $0.subcategory != subcategory }
        selectedCells = selectedCells.filter { $0.group != groupName || $0.subcategory != subcategory }
        copiedCells = copiedCells.filter { $0.group != groupName || $0.subcategory != subcategory }
    }

    func removeCategory(_ groupName: String) {
        snapshotState()
        withAnimation { groups.removeAll { $0.name == groupName } }
        checked = checked.filter { $0.group != groupName }
        notes = notes.filter { $0.key.group != groupName }
        selectedCells = selectedCells.filter { $0.group != groupName }
        copiedCells = copiedCells.filter { $0.group != groupName }
        selectedNotes = selectedNotes.filter { $0.group != groupName }
        copiedNotes = copiedNotes.filter { $0.group != groupName }
        collapsedGroups.remove(groupName)
        schedules.removeValue(forKey: groupName)
    }

    // MARK: Reordering (normal view)

    /// Moves the dragged category into the target's position; everything
    /// between them shifts one slot toward the gap. Order is presentation
    /// only — every store is keyed by name — so nothing re-keys, and no
    /// undo snapshot: these run outside the edit session, and dragging
    /// back is the undo.
    func moveCategory(named name: String, toPositionOf targetName: String) -> Bool {
        guard name != targetName,
              let from = groups.firstIndex(where: { $0.name == name }),
              let to = groups.firstIndex(where: { $0.name == targetName })
        else { return false }
        withAnimation {
            let moved = groups.remove(at: from)
            groups.insert(moved, at: to)
        }
        return true
    }

    /// Same move, for a subcategory column within its own group.
    func moveSubcategory(in groupName: String, named name: String, toPositionOf targetName: String) -> Bool {
        guard name != targetName,
              let groupIndex = groups.firstIndex(where: { $0.name == groupName }),
              let from = groups[groupIndex].subcategories.firstIndex(of: name),
              let to = groups[groupIndex].subcategories.firstIndex(of: targetName)
        else { return false }
        withAnimation {
            let moved = groups[groupIndex].subcategories.remove(at: from)
            groups[groupIndex].subcategories.insert(moved, at: to)
        }
        return true
    }

    // MARK: Schedules

    /// The saved template texts for a group, or a blank week if none.
    func savedScheduleTexts(for group: String) -> [String] {
        schedules[group]?.texts ?? Array(repeating: "", count: 7)
    }

    /// Commits a draft. An all-blank draft removes the schedule outright.
    /// Effective from the real current week — not the visible one — so
    /// past weeks never pick up template text retroactively.
    func setSchedule(for group: String, texts: [String]) {
        guard texts != savedScheduleTexts(for: group) else { return }
        snapshotState()
        if texts.allSatisfy(\.isEmpty) {
            schedules.removeValue(forKey: group)
        } else {
            schedules[group] = HabitSchedule(
                texts: texts,
                effectiveFrom: CalendarView.startOfWeek(for: Date())
            )
        }
    }

    /// The template text a date's note cell falls back to when it has no
    /// stored note, or nil when no schedule applies.
    func scheduleText(for date: Date, group: String) -> String? {
        guard let schedule = schedules[group], date >= schedule.effectiveFrom else { return nil }
        let index = Self.weekdayIndex(of: date)
        guard !schedule.texts[index].isEmpty else { return nil }
        return schedule.texts[index]
    }

    /// 0–6 position of a date within its Mon–Sun week, matching the grid's
    /// row order and the schedule arrays' indexing.
    static func weekdayIndex(of date: Date) -> Int {
        let weekStart = CalendarView.startOfWeek(for: date)
        let offset = Calendar.current.dateComponents([.day], from: weekStart, to: date).day ?? 0
        return min(max(offset, 0), 6)
    }

    // MARK: Persistence
    //
    // Same idiom as MealPlanningCoordinator: structure (categories, order,
    // collapse, schedules) is fetched once and PUT wholesale; day data
    // (checks, notes) is windowed around the visible week and PUT as a
    // range replacement.

    /// Loaded day-window, start-of-day inclusive to exclusive. Nil until
    /// the first successful fetch; saves are skipped until then so a failed
    /// load can never overwrite stored data with an empty state.
    private var loadedStart: Date?
    private var loadedEnd: Date?
    /// True while server data is being applied, so the didSet save hooks
    /// don't echo a fetch straight back as a save.
    private var isApplyingRemoteData = false
    private var savePending = false
    private var saveTask: Task<Void, Never>?

    /// How far the loaded window extends past the visible week on each
    /// side, matching the meals calendar's buffer.
    private static let bufferWeeks = 2

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Fetches structure plus the day window around the given week start,
    /// unless the visible week is already comfortably inside the loaded
    /// range. Returns true when the window was (re)loaded, so the view can
    /// reset window-scoped UI (editor-bar target, Plan drafts).
    @discardableResult
    func loadWindow(around weekStart: Date) async -> Bool {
        let calendar = Calendar.current
        let visibleStart = calendar.startOfDay(for: weekStart)
        guard let visibleEnd = calendar.date(byAdding: .day, value: 7, to: visibleStart) else { return false }

        if let start = loadedStart, let end = loadedEnd,
           let innerStart = calendar.date(byAdding: .day, value: 7, to: start),
           let innerEnd = calendar.date(byAdding: .day, value: -7, to: end),
           visibleStart >= innerStart, visibleEnd <= innerEnd {
            return false
        }

        // Unsent edits belong to the outgoing window; land them before its
        // local rows are replaced.
        await flushPendingSave()

        guard let start = calendar.date(byAdding: .day, value: -7 * Self.bufferWeeks, to: visibleStart),
              let end = calendar.date(byAdding: .day, value: 7 * (Self.bufferWeeks + 1), to: visibleStart)
        else { return false }

        do {
            async let structure = APIService.fetchHabitStructure()
            async let days = APIService.fetchHabitDays(
                start: Self.dayFormatter.string(from: start),
                end: Self.dayFormatter.string(from: end)
            )
            try await apply(structure: structure, days: days, start: start, end: end)
            return true
        } catch {
            // Keep whatever is loaded; with no successful fetch for this
            // range, saves stay disabled rather than risking data loss.
            print("Habits load failed: \(error)")
            return false
        }
    }

    private func apply(structure: HabitStructureDTO, days: HabitDaysDTO, start: Date, end: Date) {
        let calendar = Calendar.current
        isApplyingRemoteData = true
        defer { isApplyingRemoteData = false }
        // An empty server structure means first run: keep the in-code
        // defaults, which persist on the first edit.
        if !structure.categories.isEmpty {
            groups = structure.categories.map {
                HabitGroup(name: $0.name, subcategories: $0.subcategories)
            }
            collapsedGroups = Set(structure.categories.filter(\.collapsed).map(\.name))
            var loadedSchedules: [String: HabitSchedule] = [:]
            for category in structure.categories {
                guard let texts = category.schedule, texts.count == 7,
                      let fromString = category.scheduleEffectiveFrom,
                      let from = Self.dayFormatter.date(from: fromString)
                else { continue }
                loadedSchedules[category.name] = HabitSchedule(
                    texts: texts,
                    effectiveFrom: calendar.startOfDay(for: from)
                )
            }
            schedules = loadedSchedules
        }
        var loadedChecks: Set<HabitCellKey> = []
        for check in days.checks {
            guard let day = Self.dayFormatter.date(from: check.date) else { continue }
            loadedChecks.insert(HabitCellKey(
                date: calendar.startOfDay(for: day),
                group: check.category,
                subcategory: check.subcategory
            ))
        }
        checked = loadedChecks
        var loadedNotes: [HabitNoteKey: String] = [:]
        for note in days.notes {
            guard !note.text.isEmpty,
                  let day = Self.dayFormatter.date(from: note.date) else { continue }
            loadedNotes[HabitNoteKey(date: calendar.startOfDay(for: day), group: note.category)] = note.text
        }
        notes = loadedNotes
        // Session state referencing the replaced data — old snapshots
        // describe a different window, as with the meals grid.
        endEditSession()
        loadedStart = start
        loadedEnd = end
    }

    /// Debounces a full re-save; runs off the data stores' didSet hooks. A
    /// save failure re-marks the state pending so the next mutation or
    /// window flush retries it.
    private func scheduleSave() {
        guard loadedStart != nil, !isApplyingRemoteData else { return }
        savePending = true
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await performSave()
        }
    }

    func flushPendingSave() async {
        guard savePending else { return }
        saveTask?.cancel()
        saveTask = nil
        await performSave()
    }

    private func performSave() async {
        guard let start = loadedStart, let end = loadedEnd else { return }
        savePending = false
        let structure = HabitStructureDTO(categories: groups.map { group in
            HabitCategoryDTO(
                name: group.name,
                subcategories: group.subcategories,
                collapsed: collapsedGroups.contains(group.name),
                schedule: schedules[group.name]?.texts,
                scheduleEffectiveFrom: schedules[group.name].map {
                    Self.dayFormatter.string(from: $0.effectiveFrom)
                }
            )
        })
        let days = HabitDaysUpdate(
            start: Self.dayFormatter.string(from: start),
            end: Self.dayFormatter.string(from: end),
            checks: checked
                .filter { $0.date >= start && $0.date < end }
                .map {
                    HabitCheckDTO(
                        date: Self.dayFormatter.string(from: $0.date),
                        category: $0.group,
                        subcategory: $0.subcategory
                    )
                },
            notes: notes
                .filter { !$0.value.isEmpty && $0.key.date >= start && $0.key.date < end }
                .map {
                    HabitNoteDTO(
                        date: Self.dayFormatter.string(from: $0.key.date),
                        category: $0.key.group,
                        text: $0.value
                    )
                }
        )
        do {
            try await APIService.saveHabitStructure(structure)
            try await APIService.saveHabitDays(days)
        } catch {
            savePending = true
            print("Habits save failed: \(error)")
        }
    }
}
