import SwiftUI

/// Owns all persistent habit data and its backend sync, plus the
/// edit-session selection/clipboard/undo state — the habits counterpart of
/// `MealPlanningCoordinator`. Views keep only UI state (edit mode, alert
/// plumbing, schedule drafts, drag and editor-bar targets).
///
/// Everything keys by category/column UUID, so renames touch a single name
/// field. The wire format is still name-keyed (single-user interim — see
/// notes/habits-backend-notes.md): `apply` mints IDs and translates day
/// rows names→IDs on load, `performSave` translates back.
///
/// Persistence: a `didSet` on each of the five data stores schedules a
/// debounced re-save of structure + the loaded day window (guarded by
/// `isApplyingRemoteData`), so mutation sites never have to remember to
/// save manually.
@MainActor
final class HabitsCoordinator: ObservableObject {
    /// Hard cap on subcategory columns per habit group (the counterpart of
    /// the meals grid's `maxMealColumns`), enforced at render and at entry.
    static let maxSubcategories = 12

    /// Hard cap on habit categories: generous for real weekly tracking,
    /// structurally hostile to using the grid as a general life database.
    /// Mirrored server-side in PUT /habits/structure.
    static let maxCategories = 20

    // MARK: Data (persisted)

    @Published var groups: [HabitGroup] = [
        // Supplements ships in the default unnamed-column shape: notes hold
        // the day's plan, the single unnamed checkbox says taken.
        HabitGroup(name: "Supplements", color: "indigo"),
        HabitGroup(name: "Exercise", subcategories: ["Cardio", "Upper", "Lower", "Core"].map { HabitColumn(name: $0) }, color: "teal"),
    ] { didSet { scheduleSave() } }
    @Published var checked: Set<HabitCellKey> = [] { didSet { scheduleSave() } }
    @Published var notes: [HabitNoteKey: String] = [:] { didSet { scheduleSave() } }
    @Published var schedules: [UUID: HabitSchedule] = [:] { didSet { scheduleSave() } }
    @Published var collapsedGroups: Set<UUID> = [] { didSet { scheduleSave() } }

    // MARK: Edit-session state (never saved)

    @Published var selectedCells: Set<HabitCellKey> = []
    @Published var selectedNotes: Set<HabitNoteKey> = []
    @Published var copiedCells: Set<HabitCellKey> = []
    @Published var copiedNotes: Set<HabitNoteKey> = []
    @Published private(set) var undoStack: [HabitsSnapshot] = []
    @Published private(set) var redoStack: [HabitsSnapshot] = []
    /// Last save/load failure, shown as the calendar's sync banner.
    /// Cleared on the next success (or by dismissing the banner).
    @Published var syncError: String?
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

    func group(_ id: UUID) -> HabitGroup? {
        groups.first { $0.id == id }
    }

    private func key(for date: Date, groupID: UUID, columnID: UUID?) -> HabitCellKey {
        HabitCellKey(date: Calendar.current.startOfDay(for: date), groupID: groupID, columnID: columnID)
    }

    private func noteKey(for date: Date, groupID: UUID) -> HabitNoteKey {
        HabitNoteKey(date: Calendar.current.startOfDay(for: date), groupID: groupID)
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
    /// category contributes its unnamed group-level column as nil).
    var columnOrder: [(groupID: UUID, columnID: UUID?)] {
        groups.flatMap { group in
            group.subcategories.isEmpty
                ? [(group.id, nil)]
                : group.subcategories.map { (group.id, $0.id) }
        }
    }

    private func columnIndex(groupID: UUID, columnID: UUID?) -> Int? {
        columnOrder.firstIndex { $0.groupID == groupID && $0.columnID == columnID }
    }

    /// Every group's notes column in display order — the column space for
    /// the notes clipboard.
    var noteColumnOrder: [UUID] {
        groups.map(\.id)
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
            guard let column = columnIndex(groupID: key.groupID, columnID: key.columnID) else { return nil }
            return (key.date, column, checked.contains(key))
        }
        let noteItems: [(date: Date, column: Int, text: String)] = selectedNotes.compactMap { key in
            guard let column = noteColumnOrder.firstIndex(of: key.groupID) else { return nil }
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
                    guard let column = columnIndex(groupID: key.groupID, columnID: key.columnID) else { return nil }
                    return (key.date, column)
                }
                if let anchor = targets.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
                    for cell in checkClipboard {
                        guard let date = calendar.date(byAdding: .day, value: cell.dayOffset, to: anchor.date) else { continue }
                        let column = anchor.column + cell.columnOffset
                        guard weekDates.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
                              column >= 0, column < columnOrder.count else { continue }
                        let target = columnOrder[column]
                        setChecked(cell.isChecked, for: key(for: date, groupID: target.groupID, columnID: target.columnID))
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
                    guard let column = noteColumnOrder.firstIndex(of: key.groupID) else { return nil }
                    return (key.date, column)
                }
                if let anchor = targets.min(by: { ($0.date, $0.column) < ($1.date, $1.column) }) {
                    for cell in notesClipboard {
                        guard let date = calendar.date(byAdding: .day, value: cell.dayOffset, to: anchor.date) else { continue }
                        let column = anchor.column + cell.columnOffset
                        guard weekDates.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
                              column >= 0, column < noteColumnOrder.count else { continue }
                        setNote(cell.text, for: noteKey(for: date, groupID: noteColumnOrder[column]))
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
        groups.append(HabitGroup(name: name))
        return .done
    }

    func addSubcategory(to groupID: UUID, named rawName: String) -> EditOutcome {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = groups.firstIndex(where: { $0.id == groupID }),
              !name.isEmpty,
              groups[index].subcategories.count < Self.maxSubcategories
        else { return .ignored }
        if groups[index].subcategories.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return .rejected("\(groups[index].name) already has a column named \"\(name)\".")
        }
        snapshotState()
        let isFirstColumn = groups[index].subcategories.isEmpty
        let column = HabitColumn(name: name)
        withAnimation { groups[index].subcategories.append(column) }
        if isFirstColumn {
            // The first add names the category's existing unnamed column,
            // so its checks migrate from the nil column key to the new
            // column's ID instead of stranding.
            func rekeyed(_ key: HabitCellKey) -> HabitCellKey {
                key.groupID == groupID && key.columnID == nil
                    ? HabitCellKey(date: key.date, groupID: groupID, columnID: column.id)
                    : key
            }
            checked = Set(checked.map(rekeyed))
            selectedCells = Set(selectedCells.map(rekeyed))
            copiedCells = Set(copiedCells.map(rekeyed))
        }
        return .done
    }

    /// Renames a category — a one-field change now that every store keys
    /// by the group's ID.
    func renameCategory(_ groupID: UUID, to newName: String) -> EditOutcome {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = groups.firstIndex(where: { $0.id == groupID }),
              !name.isEmpty, name != groups[index].name
        else { return .ignored }
        if groups.contains(where: { $0.id != groupID && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return .rejected("A category named \"\(name)\" already exists.")
        }
        snapshotState()
        withAnimation { groups[index].name = name }
        return .done
    }

    /// Sets or clears (nil) a category's accent color. Undoable like any
    /// structure edit; unknown palette names are stored as-is and simply
    /// render neutral.
    func setCategoryColor(_ colorName: String?, for groupID: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }),
              groups[index].color != colorName
        else { return }
        snapshotState()
        groups[index].color = colorName
    }

    /// Renames a subcategory column — likewise just the name field.
    func renameSubcategory(in groupID: UUID, columnID: UUID, to newName: String) -> EditOutcome {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = groups.firstIndex(where: { $0.id == groupID }),
              let subIndex = groups[index].subcategories.firstIndex(where: { $0.id == columnID }),
              !name.isEmpty, name != groups[index].subcategories[subIndex].name
        else { return .ignored }
        if groups[index].subcategories.contains(where: { $0.id != columnID && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return .rejected("\(groups[index].name) already has a column named \"\(name)\".")
        }
        snapshotState()
        withAnimation { groups[index].subcategories[subIndex].name = name }
        return .done
    }

    func removeSubcategory(_ columnID: UUID, from groupID: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        snapshotState()
        withAnimation { groups[index].subcategories.removeAll { $0.id == columnID } }
        // Drop the column's checks so a later same-named column starts clean.
        // Removing the last named column reverts the category to its
        // unnamed single-column state: the notes column, collapse state,
        // and note selection all persist because the category's shape
        // doesn't change — only the column and its checks go.
        checked = checked.filter { $0.columnID != columnID }
        selectedCells = selectedCells.filter { $0.columnID != columnID }
        copiedCells = copiedCells.filter { $0.columnID != columnID }
    }

    func removeCategory(_ groupID: UUID) {
        snapshotState()
        withAnimation { groups.removeAll { $0.id == groupID } }
        checked = checked.filter { $0.groupID != groupID }
        notes = notes.filter { $0.key.groupID != groupID }
        selectedCells = selectedCells.filter { $0.groupID != groupID }
        copiedCells = copiedCells.filter { $0.groupID != groupID }
        selectedNotes = selectedNotes.filter { $0.groupID != groupID }
        copiedNotes = copiedNotes.filter { $0.groupID != groupID }
        collapsedGroups.remove(groupID)
        schedules.removeValue(forKey: groupID)
    }

    // MARK: Reordering (normal view)

    /// Moves the dragged category into the target's position; everything
    /// between them shifts one slot toward the gap. Order is presentation
    /// only, so nothing re-keys, and no undo snapshot: these run outside
    /// the edit session, and dragging back is the undo.
    func moveCategory(_ groupID: UUID, toPositionOf targetID: UUID) -> Bool {
        guard groupID != targetID,
              let from = groups.firstIndex(where: { $0.id == groupID }),
              let to = groups.firstIndex(where: { $0.id == targetID })
        else { return false }
        withAnimation {
            let moved = groups.remove(at: from)
            groups.insert(moved, at: to)
        }
        return true
    }

    /// Same move, for a subcategory column within its own group.
    func moveSubcategory(in groupID: UUID, columnID: UUID, toPositionOf targetID: UUID) -> Bool {
        guard columnID != targetID,
              let groupIndex = groups.firstIndex(where: { $0.id == groupID }),
              let from = groups[groupIndex].subcategories.firstIndex(where: { $0.id == columnID }),
              let to = groups[groupIndex].subcategories.firstIndex(where: { $0.id == targetID })
        else { return false }
        withAnimation {
            let moved = groups[groupIndex].subcategories.remove(at: from)
            groups[groupIndex].subcategories.insert(moved, at: to)
        }
        return true
    }

    // MARK: Schedules

    /// The saved template texts for a group, or a blank week if none.
    func savedScheduleTexts(for groupID: UUID) -> [String] {
        schedules[groupID]?.texts ?? Array(repeating: "", count: 7)
    }

    /// Commits a draft. An all-blank draft removes the schedule outright.
    /// Effective from the real current week — not the visible one — so
    /// past weeks never pick up template text retroactively.
    func setSchedule(for groupID: UUID, texts: [String]) {
        guard texts != savedScheduleTexts(for: groupID) else { return }
        snapshotState()
        if texts.allSatisfy(\.isEmpty) {
            schedules.removeValue(forKey: groupID)
        } else {
            schedules[groupID] = HabitSchedule(
                texts: texts,
                effectiveFrom: CalendarView.startOfWeek(for: Date())
            )
        }
    }

    /// The template text a date's note cell falls back to when it has no
    /// stored note, or nil when no schedule applies.
    func scheduleText(for date: Date, groupID: UUID) -> String? {
        guard let schedule = schedules[groupID], date >= schedule.effectiveFrom else { return nil }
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
    // range replacement. The wire format is name-keyed, so both directions
    // translate at this boundary.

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
    /// Consecutive save failures. The banner only appears from the second
    /// one on — a lone blip gets a silent automatic retry instead.
    private var saveFailureStreak = 0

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
            syncError = nil
            return true
        } catch {
            // Keep whatever is loaded; with no successful fetch for this
            // range, saves stay disabled rather than risking data loss.
            syncError = "Couldn't load habits data."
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
            groups = structure.categories.map { category in
                HabitGroup(
                    name: category.name,
                    subcategories: category.subcategories.map { HabitColumn(name: $0) },
                    color: category.color
                )
            }
            var collapsed: Set<UUID> = []
            var loadedSchedules: [UUID: HabitSchedule] = [:]
            for (category, group) in zip(structure.categories, groups) {
                if category.collapsed {
                    collapsed.insert(group.id)
                }
                if let texts = category.schedule, texts.count == 7,
                   let fromString = category.scheduleEffectiveFrom,
                   let from = Self.dayFormatter.date(from: fromString) {
                    loadedSchedules[group.id] = HabitSchedule(
                        texts: texts,
                        effectiveFrom: calendar.startOfDay(for: from)
                    )
                }
            }
            collapsedGroups = collapsed
            schedules = loadedSchedules
        }
        // Name → ID lookup for the day rows. Rows naming a category or
        // column that no longer exists can't be keyed and are dropped —
        // within the loaded window they'll be purged by the next save.
        var groupsByName: [String: HabitGroup] = [:]
        for group in groups {
            groupsByName[group.name] = group
        }
        func cellKey(category: String, subcategory: String, date: Date) -> HabitCellKey? {
            guard let group = groupsByName[category] else { return nil }
            if subcategory.isEmpty {
                return HabitCellKey(date: date, groupID: group.id, columnID: nil)
            }
            guard let column = group.subcategories.first(where: { $0.name == subcategory }) else { return nil }
            return HabitCellKey(date: date, groupID: group.id, columnID: column.id)
        }
        var loadedChecks: Set<HabitCellKey> = []
        for check in days.checks {
            guard let day = Self.dayFormatter.date(from: check.date),
                  let key = cellKey(
                      category: check.category,
                      subcategory: check.subcategory,
                      date: calendar.startOfDay(for: day)
                  )
            else { continue }
            loadedChecks.insert(key)
        }
        checked = loadedChecks
        var loadedNotes: [HabitNoteKey: String] = [:]
        for note in days.notes {
            guard !note.text.isEmpty,
                  let day = Self.dayFormatter.date(from: note.date),
                  let group = groupsByName[note.category] else { continue }
            loadedNotes[HabitNoteKey(date: calendar.startOfDay(for: day), groupID: group.id)] = note.text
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
        // ID → name translation back to the wire format.
        var groupNames: [UUID: String] = [:]
        var columnNames: [UUID: String] = [:]
        for group in groups {
            groupNames[group.id] = group.name
            for column in group.subcategories {
                columnNames[column.id] = column.name
            }
        }
        let structure = HabitStructureDTO(categories: groups.map { group in
            HabitCategoryDTO(
                name: group.name,
                subcategories: group.subcategories.map(\.name),
                collapsed: collapsedGroups.contains(group.id),
                color: group.color,
                schedule: schedules[group.id]?.texts,
                scheduleEffectiveFrom: schedules[group.id].map {
                    Self.dayFormatter.string(from: $0.effectiveFrom)
                }
            )
        })
        let days = HabitDaysUpdate(
            start: Self.dayFormatter.string(from: start),
            end: Self.dayFormatter.string(from: end),
            checks: checked
                .filter { $0.date >= start && $0.date < end }
                .compactMap { key in
                    guard let category = groupNames[key.groupID] else { return nil }
                    let subcategory = key.columnID.flatMap { columnNames[$0] }
                    // A named column whose name can't resolve no longer
                    // exists; drop the row rather than mislabel it.
                    if key.columnID != nil && subcategory == nil { return nil }
                    return HabitCheckDTO(
                        date: Self.dayFormatter.string(from: key.date),
                        category: category,
                        subcategory: subcategory ?? ""
                    )
                },
            notes: notes
                .filter { !$0.value.isEmpty && $0.key.date >= start && $0.key.date < end }
                .compactMap { entry in
                    guard let category = groupNames[entry.key.groupID] else { return nil }
                    return HabitNoteDTO(
                        date: Self.dayFormatter.string(from: entry.key.date),
                        category: category,
                        text: entry.value
                    )
                }
        )
        do {
            try await APIService.saveHabitStructure(structure)
            try await APIService.saveHabitDays(days)
            saveFailureStreak = 0
            syncError = nil
        } catch {
            savePending = true
            saveFailureStreak += 1
            print("Habits save failed: \(error)")
            if saveFailureStreak == 1 {
                // Transient blips (backend waking, brief network drop) heal
                // on retry; hold the banner until a second miss proves it's
                // a real outage.
                saveTask?.cancel()
                saveTask = Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    guard !Task.isCancelled else { return }
                    await performSave()
                }
            } else {
                syncError = "Habit changes couldn't be saved — will retry."
            }
        }
    }
}
