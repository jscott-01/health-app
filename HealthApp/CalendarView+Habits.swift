import SwiftUI

// The view-side habits layer: layout metrics, week-scoped key building,
// alert plumbing, and thin same-named bridges onto HabitsCoordinator so
// the grid code (CalendarView+HabitsGrid.swift) reads naturally. All data
// mutation and persistence lives in the coordinator; everything keys by
// category/column UUID.
extension CalendarView {
    static let maxHabitSubcategories = HabitsCoordinator.maxSubcategories
    static let maxHabitCategories = HabitsCoordinator.maxCategories

    // MARK: Coordinator bridges

    var habitGroups: [HabitGroup] { habits.groups }
    var habitSchedules: [UUID: HabitSchedule] { habits.schedules }
    var habitsUndoStack: [HabitsSnapshot] { habits.undoStack }
    var habitsRedoStack: [HabitsSnapshot] { habits.redoStack }
    var canPasteHabits: Bool { habits.canPaste }
    var habitSelectionHasContent: Bool { habits.selectionHasContent }

    var checkedHabits: Set<HabitCellKey> {
        get { habits.checked }
        nonmutating set { habits.checked = newValue }
    }

    var habitNotes: [HabitNoteKey: String] {
        get { habits.notes }
        nonmutating set { habits.notes = newValue }
    }

    var collapsedGroups: Set<UUID> {
        get { habits.collapsedGroups }
        nonmutating set { habits.collapsedGroups = newValue }
    }

    var selectedHabitCells: Set<HabitCellKey> {
        get { habits.selectedCells }
        nonmutating set { habits.selectedCells = newValue }
    }

    var selectedHabitNotes: Set<HabitNoteKey> {
        get { habits.selectedNotes }
        nonmutating set { habits.selectedNotes = newValue }
    }

    var copiedHabitCells: Set<HabitCellKey> {
        get { habits.copiedCells }
        nonmutating set { habits.copiedCells = newValue }
    }

    var copiedHabitNotes: Set<HabitNoteKey> {
        get { habits.copiedNotes }
        nonmutating set { habits.copiedNotes = newValue }
    }

    // MARK: Layout metrics

    /// Extra breathing room between category groups' column runs.
    var habitGroupSpacing: CGFloat { 20 }

    /// Floor for the category title/notes column: comfortably wider than
    /// the note boxes, so even short-named categories keep real band
    /// margins beside their boxes instead of a 4pt sliver.
    var habitCategoryColumnBaseWidth: CGFloat { summaryColumnWidth + 32 }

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

    /// The category's accent color, resolved from its stored palette name;
    /// nil for the neutral (uncolored) look.
    func habitAccent(for group: HabitGroup) -> Color? {
        HabitPalette.color(named: group.color)
    }

    /// Fill behind each category's header run, marking where one category's
    /// columns end and the next begin — the accent color when the category
    /// has one, the neutral gray otherwise.
    func habitSectionShading(for group: HabitGroup) -> Color {
        habitAccent(for: group)?.opacity(0.18) ?? Color(.secondarySystemBackground).opacity(0.6)
    }

    /// Fill for a category's note/plan boxes: the header's shade, so boxes
    /// read as fixed structure over the lighter column band — per-cell
    /// washes looked like Cells-mode selection.
    func habitCellShading(for group: HabitGroup) -> Color {
        habitAccent(for: group)?.opacity(0.18) ?? Color(.secondarySystemBackground)
    }

    /// Full-height band behind a colored category's day rows — the "column
    /// of color" the boxes sit on. Clear when neutral, keeping the plain
    /// grid background.
    func habitBandShading(for group: HabitGroup) -> Color {
        habitAccent(for: group)?.opacity(0.08) ?? .clear
    }

    /// How far the band overhangs the content's trailing edge, so
    /// Cells-mode selection washes on the last checkbox column keep band
    /// color around them instead of running flush to the edge. Plan mode
    /// drops it — no checkbox columns to contrast with, and its single
    /// centered box would sit visibly off the widened band's center — and
    /// a collapsed group drops it for the same centering reason (collapse
    /// never coexists with Cells mode, so nothing is lost).
    func habitBandOverhang(for group: HabitGroup) -> CGFloat {
        if isScheduleHabitsMode { return 0 }
        if !isEditingHabits && collapsedGroups.contains(group.id) { return 0 }
        return 6
    }

    /// Cells-mode selection wash. Blue is the app-wide selection color;
    /// over a colored band it needs more strength than over the plain
    /// background to keep the same pop.
    func habitSelectionWash(for group: HabitGroup) -> Color {
        Color.blue.opacity(habitAccent(for: group) == nil ? 0.12 : 0.2)
    }

    /// Width of the add-column button while editing, mirrored by a row
    /// spacer so groups to its right keep their columns under their headers.
    var habitAddButtonWidth: CGFloat { 28 }

    /// Width reserved for the selection circles at each group's leading edge
    /// in the Cells sub-mode (category select-all in the header, row circles
    /// beside the day rows), kept identical so the columns stay aligned.
    var habitRowSelectWidth: CGFloat { 24 }

    /// The subcategory columns actually rendered for a group, capped.
    func visibleSubcategories(of group: HabitGroup) -> [HabitColumn] {
        Array(group.subcategories.prefix(CalendarView.maxHabitSubcategories))
    }

    /// Preview-only word wrap for the note/plan boxes. TextKit falls back
    /// to character wrapping when a single token is wider than the line —
    /// orphaned commas, mid-word hyphens — so previews pre-break the text
    /// instead: greedy word fill, an overlong token ellipsized on its own
    /// line, capped at `maxLines` with a trailing ellipsis when more text
    /// remains. Display only; the stored note is untouched.
    func habitNotePreview(_ text: String, lineWidth: CGFloat, maxLines: Int = 3) -> String {
        let style: UIFont.TextStyle = isRegularWidth ? .subheadline : .caption1
        let font = UIFont.preferredFont(forTextStyle: style)
        // Margin absorbing SwiftUI/TextKit measurement drift, so a "fits"
        // verdict here can't wrap into a hidden fourth line there.
        let limit = lineWidth - 1
        func width(_ string: String) -> CGFloat {
            ceil((string as NSString).size(withAttributes: [.font: font]).width)
        }
        func ellipsized(_ string: String) -> String {
            var kept = string
            while !kept.isEmpty, width(kept + "…") > limit {
                kept.removeLast()
            }
            return kept.trimmingCharacters(in: .whitespaces) + "…"
        }
        var lines: [String] = []
        var current = ""
        func flush() {
            if !current.isEmpty {
                lines.append(current)
                current = ""
            }
        }
        for paragraph in text.components(separatedBy: .newlines) {
            if paragraph.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
                lines.append("")
                continue
            }
            for token in paragraph.split(separator: " ").map(String.init) {
                let candidate = current.isEmpty ? token : current + " " + token
                if width(candidate) <= limit {
                    current = candidate
                } else {
                    flush()
                    if width(token) <= limit {
                        current = token
                    } else {
                        lines.append(ellipsized(token))
                    }
                }
            }
            flush()
        }
        guard lines.count > maxLines else { return lines.joined(separator: "\n") }
        var kept = Array(lines.prefix(maxLines))
        let last = kept[maxLines - 1]
        if !last.hasSuffix("…") {
            kept[maxLines - 1] = width(last + "…") <= limit ? last + "…" : ellipsized(last)
        }
        return kept.joined(separator: "\n")
    }

    /// Full width of one category's stretch of a day row in the normal
    /// view: the title/notes column plus its checkbox columns, or just the
    /// title column while collapsed. Keeps the collapsed-face toggle row's
    /// slots aligned under their categories.
    func habitGroupStretchWidth(for group: HabitGroup) -> CGFloat {
        let columnWidth = habitCategoryColumnWidth(for: group.name)
        guard !collapsedGroups.contains(group.id) else { return columnWidth }
        let columnCount = max(1, visibleSubcategories(of: group).count)
        return columnWidth + CGFloat(columnCount) * (slotSpacing + slotWidth)
    }

    func habitKey(for date: Date, groupID: UUID, columnID: UUID?) -> HabitCellKey {
        HabitCellKey(
            date: Calendar.current.startOfDay(for: date),
            groupID: groupID,
            columnID: columnID
        )
    }

    func habitNoteKey(for date: Date, groupID: UUID) -> HabitNoteKey {
        HabitNoteKey(date: Calendar.current.startOfDay(for: date), groupID: groupID)
    }

    // MARK: Edit sub-modes

    var isLayoutHabitsMode: Bool { isEditingHabits && habitsEditMode == .layout }
    var isCellsHabitsMode: Bool { isEditingHabits && habitsEditMode == .cells }
    var isScheduleHabitsMode: Bool { isEditingHabits && habitsEditMode == .schedule }

    // MARK: Selection (week-scoped key building)

    /// One category's row on one day: every column cell (or the unnamed
    /// group-level checkbox for an empty category).
    func dayCategoryKeys(for date: Date, group: HabitGroup) -> [HabitCellKey] {
        let columnIDs: [UUID?] = group.subcategories.isEmpty
            ? [nil]
            : visibleSubcategories(of: group).map(\.id)
        return columnIDs.map { habitKey(for: date, groupID: group.id, columnID: $0) }
    }

    /// Note-column keys for a group's week, feeding category selection.
    func noteColumnKeys(groupID: UUID) -> [HabitNoteKey] {
        weekDates.map { habitNoteKey(for: $0, groupID: groupID) }
    }

    /// Whole-category selection: every checkbox cell and note cell the
    /// group owns across the visible week.
    func categoryCheckKeys(for group: HabitGroup) -> [HabitCellKey] {
        weekDates.flatMap { dayCategoryKeys(for: $0, group: group) }
    }

    func categoryNoteKeys(for group: HabitGroup) -> [HabitNoteKey] {
        noteColumnKeys(groupID: group.id)
    }

    func categorySelectionState(for group: HabitGroup) -> GroupSelectionState {
        habits.selectionState(checks: categoryCheckKeys(for: group), notes: categoryNoteKeys(for: group))
    }

    func toggleCategorySelection(for group: HabitGroup) {
        habits.toggleSelection(checks: categoryCheckKeys(for: group), notes: categoryNoteKeys(for: group))
    }

    /// One checkbox column's week (nil column = an empty category's
    /// unnamed column).
    func columnHabitKeys(groupID: UUID, columnID: UUID?) -> [HabitCellKey] {
        weekDates.map { habitKey(for: $0, groupID: groupID, columnID: columnID) }
    }

    func columnSelectionState(groupID: UUID, columnID: UUID?) -> GroupSelectionState {
        habits.selectionState(checks: columnHabitKeys(groupID: groupID, columnID: columnID), notes: [])
    }

    func toggleColumnSelection(groupID: UUID, columnID: UUID?) {
        habits.toggleSelection(checks: columnHabitKeys(groupID: groupID, columnID: columnID), notes: [])
    }

    func noteColumnSelectionState(for groupID: UUID) -> GroupSelectionState {
        habits.selectionState(checks: [], notes: noteColumnKeys(groupID: groupID))
    }

    func toggleNoteColumnSelection(for groupID: UUID) {
        habits.toggleSelection(checks: [], notes: noteColumnKeys(groupID: groupID))
    }

    /// One category's day row: its checkbox cells plus that day's note.
    func rowSelectionState(for date: Date, group: HabitGroup) -> GroupSelectionState {
        habits.selectionState(
            checks: dayCategoryKeys(for: date, group: group),
            notes: [habitNoteKey(for: date, groupID: group.id)]
        )
    }

    func toggleRowSelection(for date: Date, group: HabitGroup) {
        habits.toggleSelection(
            checks: dayCategoryKeys(for: date, group: group),
            notes: [habitNoteKey(for: date, groupID: group.id)]
        )
    }

    // MARK: Clipboard / undo bridges

    func copySelectedHabitCells() {
        habits.copySelection()
    }

    func pasteHabitClipboard() {
        habits.paste(within: weekDates)
    }

    func clearSelectedHabitCells() {
        habits.clearSelectedContent()
    }

    func undoHabits() {
        habits.undo()
        refreshPlanAfterHistoryStep()
    }

    func redoHabits() {
        habits.redo()
        refreshPlanAfterHistoryStep()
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

    // MARK: Structure edits (alert plumbing around coordinator rules)

    /// Queues the duplicate-name alert a beat after the add/rename alert
    /// dismisses — presenting the second alert in the same update as the
    /// first one's dismissal can silently drop it.
    func warnDuplicateName(_ message: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            duplicateNameWarning = message
        }
    }

    private func warnIfRejected(_ outcome: HabitsCoordinator.EditOutcome) {
        if case .rejected(let message) = outcome {
            warnDuplicateName(message)
        }
    }

    func addCategory() {
        let name = newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        newCategoryName = ""
        let outcome = habits.addCategory(named: name)
        warnIfRejected(outcome)
        if outcome == .done {
            pendingCategoryScroll = name
        }
    }

    func addSubcategory(to groupID: UUID) {
        let name = newSubcategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        newSubcategoryName = ""
        warnIfRejected(habits.addSubcategory(to: groupID, named: name))
    }

    func renameCategory(_ groupID: UUID, to newName: String) {
        warnIfRejected(habits.renameCategory(groupID, to: newName))
    }

    func renameSubcategory(in groupID: UUID, columnID: UUID, to newName: String) {
        warnIfRejected(habits.renameSubcategory(in: groupID, columnID: columnID, to: newName))
    }

    func setCategoryColor(_ colorName: String?, for groupID: UUID) {
        withAnimation { habits.setCategoryColor(colorName, for: groupID) }
    }

    func removeSubcategory(_ columnID: UUID, from groupID: UUID) {
        habits.removeSubcategory(columnID, from: groupID)
    }

    /// Column counterpart of `requestCategoryRemoval`, but conditional: a
    /// column with no stored checks anywhere deletes immediately — the
    /// warning is keyed to history loss, not structure. A failed stats
    /// fetch (server down) still asks, with the generic message.
    func requestColumnRemoval(_ columnID: UUID, from groupID: UUID) {
        guard let group = habits.group(groupID),
              let column = group.subcategories.first(where: { $0.id == columnID })
        else { return }
        Task {
            await habits.flushPendingSave()
            let stats = try? await APIService.fetchHabitCategoryStats(
                name: group.name, subcategory: column.name
            )
            if let stats, stats.checks == 0 {
                removeSubcategory(columnID, from: groupID)
                return
            }
            columnRemovalChecks = stats?.checks
            columnPendingRemoval = (groupID, columnID)
        }
    }

    /// Fetches the category's all-time row counts, then raises the
    /// remove-confirmation alert — so "delete two years of data" reads
    /// differently from "delete an empty category". Flushes pending saves
    /// first so the counts include this session's edits; a failed fetch
    /// (server down) still shows the alert, with the generic warning. The
    /// stats endpoint speaks the name-keyed wire format.
    func requestCategoryRemoval(_ groupID: UUID) {
        guard let name = habits.group(groupID)?.name else { return }
        Task {
            await habits.flushPendingSave()
            categoryRemovalStats = try? await APIService.fetchHabitCategoryStats(name: name)
            categoryPendingRemoval = groupID
        }
    }

    func removeCategory(_ groupID: UUID) {
        habits.removeCategory(groupID)
        scheduleDrafts.removeValue(forKey: groupID)
    }

    func moveCategory(_ groupID: UUID, toPositionOf targetID: UUID) -> Bool {
        habits.moveCategory(groupID, toPositionOf: targetID)
    }

    func moveSubcategory(in groupID: UUID, columnID: UUID, toPositionOf targetID: UUID) -> Bool {
        habits.moveSubcategory(in: groupID, columnID: columnID, toPositionOf: targetID)
    }

    // MARK: Schedules (Plan sub-mode drafts)

    /// Rebuilds every category's working draft from the saved schedules —
    /// on entering Plan mode, and after undo/redo while in it (the history
    /// restores the schedules, but Plan displays the drafts).
    func reseedScheduleDrafts() {
        var drafts: [UUID: [String]] = [:]
        for group in habits.groups {
            drafts[group.id] = habits.savedScheduleTexts(for: group.id)
        }
        scheduleDrafts = drafts
    }

    /// A category's Set button lights up only once its draft differs from
    /// the saved schedule.
    func scheduleDraftIsDirty(for groupID: UUID) -> Bool {
        guard let draft = scheduleDrafts[groupID] else { return false }
        return draft != habits.savedScheduleTexts(for: groupID)
    }

    func setSchedule(for groupID: UUID) {
        guard let draft = scheduleDrafts[groupID] else { return }
        habits.setSchedule(for: groupID, texts: draft)
    }

    func weekdayIndex(of date: Date) -> Int {
        HabitsCoordinator.weekdayIndex(of: date)
    }

    func scheduleText(for date: Date, groupID: UUID) -> String? {
        habits.scheduleText(for: date, groupID: groupID)
    }

    // MARK: Edit-session controls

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
