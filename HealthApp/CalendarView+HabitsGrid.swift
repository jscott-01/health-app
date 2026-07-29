import SwiftUI

// The habits grid and its edit-mode chrome; state logic lives in
// HabitsCoordinator, view-side helpers in CalendarView+Habits.swift.
extension CalendarView {
    /// One category's stretch of the header row: its collapse-toggling
    /// title, then the subcategory column names, then (in Layout mode) an
    /// add-column button. In Cells mode the titles grow selection bubbles
    /// instead; in Layout mode tapping a title renames it.
    @ViewBuilder
    func habitGroupHeader(for group: HabitGroup) -> some View {
        // Every category is collapsible — a single-column category (named
        // or unnamed) collapses to its live checkbox column, hiding notes.
        // While editing, every group is forced expanded and the toggle is
        // off — `collapsedGroups` is deliberately left untouched so the
        // pre-edit view returns when the session ends.
        let isCollapsible = !isEditingHabits
        let isCollapsed = isCollapsible && collapsedGroups.contains(group.id)
        let titleLabel = HStack(spacing: 4) {
            Text(group.name)
                .font(isRegularWidth ? .subheadline : .caption)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if isCollapsible {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: isRegularWidth ? 12 : 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            if isLayoutHabitsMode {
                // Accent-color dot in the slot the (edit-hidden) chevron
                // vacates; its own Button so the tap wins over the
                // container's tap-to-rename.
                habitColorDot(for: group)
            }
        }
        HStack(spacing: slotSpacing) {
            if isCellsHabitsMode {
                // Category select-all bubble, in the same slot the day rows
                // use for their row circles. Present for every category —
                // even single-column ones, where it's the one-tap "select
                // the whole week, notes included" — so the Cells anatomy
                // is identical across groups.
                GroupSelectIndicator(state: categorySelectionState(for: group), size: 16)
                    .frame(width: habitRowSelectWidth, height: headerRowHeight)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        toggleCategorySelection(for: group)
                    }
                    .transition(.opacity)
            }
            // A plain label with a tap gesture rather than a Button, both so
            // the category name never grays and so the long-press reorder
            // lift has no button gesture to fight.
            let titleColumn = HStack(spacing: 6) {
                titleLabel
                if isCellsHabitsMode {
                    // The notes column's bubble, beside the title it sits
                    // under. Every category has a notes column now.
                    GroupSelectIndicator(state: noteColumnSelectionState(for: group.id))
                        .transition(.opacity)
                }
            }
            // Guaranteed clearance from the shading's edges: names at the
            // width cap scale/truncate against this inset, not the edge.
            .padding(.horizontal, 8)
            .frame(width: habitCategoryColumnWidth(for: group.name), height: headerRowHeight, alignment: .center)
            .background(
                // Reorder drop-target wash, matching the meals slots'
                // targeted feedback.
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.blue.opacity(dragTargetHabitCategory == group.id ? 0.12 : 0))
            )
            .contentShape(Rectangle())
            .onTapGesture {
                // Layout: tap-to-rename. Cells: toggle the notes column
                // under the title. Normal view: collapse/expand.
                if isLayoutHabitsMode {
                    renameText = group.name
                    renamingCategory = group.id
                } else if isCellsHabitsMode {
                    toggleNoteColumnSelection(for: group.id)
                } else if isCollapsible {
                    withAnimation {
                        if isCollapsed {
                            collapsedGroups.remove(group.id)
                        } else {
                            collapsedGroups.insert(group.id)
                        }
                    }
                }
            }
            if isEditingHabits {
                titleColumn
            } else {
                // Long-press lifts the category for reordering; dropping it
                // on another title moves it into that position. Inert while
                // editing, where taps already carry mode-specific meanings.
                titleColumn
                    .draggable(DraggedHabitCategory(id: group.id))
                    .dropDestination(for: DraggedHabitCategory.self) { items, _ in
                        guard let dragged = items.first else { return false }
                        return moveCategory(dragged.id, toPositionOf: group.id)
                    } isTargeted: { targeted in
                        if targeted {
                            dragTargetHabitCategory = group.id
                        } else if dragTargetHabitCategory == group.id {
                            dragTargetHabitCategory = nil
                        }
                    }
            }
            if !isCollapsed && !isScheduleHabitsMode {
                if group.subcategories.isEmpty {
                    // The unnamed first column's header slot. Layout puts
                    // the naming + directly above the column it names —
                    // adding here christens this column rather than
                    // creating another. Cells shows the column's bubble;
                    // the normal view leaves the slot blank.
                    Group {
                        if isLayoutHabitsMode {
                            Button {
                                addingSubcategoryToGroup = group.id
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(.blue)
                            }
                            .buttonStyle(.plain)
                        } else if isCellsHabitsMode {
                            GroupSelectIndicator(state: columnSelectionState(groupID: group.id, columnID: nil))
                                .transition(.opacity)
                        } else {
                            Color.clear
                        }
                    }
                    // No column separator while unnamed — the divider line
                    // only appears once the first named column exists.
                    .frame(width: slotWidth, height: headerRowHeight)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard isCellsHabitsMode else { return }
                        toggleColumnSelection(groupID: group.id, columnID: nil)
                    }
                }
                ForEach(visibleSubcategories(of: group)) { column in
                    let columnRef = DraggedHabitColumn(groupID: group.id, columnID: column.id)
                    let columnHeader = HStack(spacing: 3) {
                        Text(column.name)
                            .font(isRegularWidth ? .subheadline : .caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if isCellsHabitsMode {
                            // Column bubble, as on the meal headers.
                            GroupSelectIndicator(state: columnSelectionState(groupID: group.id, columnID: column.id))
                                .transition(.opacity)
                        }
                    }
                    .frame(width: slotWidth)
                    .overlay(alignment: .leading) {
                        // Same column separator as the meal headers; the
                        // first column divides from the category column.
                        Rectangle()
                            .fill(Color.gray.opacity(0.25))
                            .frame(width: 1, height: 16)
                            .offset(x: -slotSpacing / 2 - 0.5)
                    }
                    .frame(height: headerRowHeight)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.blue.opacity(dragTargetHabitColumn == columnRef ? 0.12 : 0))
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if isLayoutHabitsMode {
                            renameText = column.name
                            renamingSubcategory = (group.id, column.id)
                        } else if isCellsHabitsMode {
                            toggleColumnSelection(groupID: group.id, columnID: column.id)
                        }
                    }
                    if isCellsHabitsMode {
                        // Inert in Cells, where header taps mean selection.
                        columnHeader
                    } else {
                        // Columns reorder within their own group; a drop
                        // from another group is rejected. Active in Layout
                        // too — tap still renames, long-press lifts.
                        columnHeader
                            .draggable(columnRef)
                            .dropDestination(for: DraggedHabitColumn.self) { items, _ in
                                guard let dragged = items.first, dragged.groupID == group.id else { return false }
                                return moveSubcategory(in: group.id, columnID: dragged.columnID, toPositionOf: column.id)
                            } isTargeted: { targeted in
                                if targeted {
                                    dragTargetHabitColumn = columnRef
                                } else if dragTargetHabitColumn == columnRef {
                                    dragTargetHabitColumn = nil
                                }
                            }
                    }
                }
                if isLayoutHabitsMode && !group.subcategories.isEmpty
                    && group.subcategories.count < CalendarView.maxHabitSubcategories {
                    // Trailing + adds another named column; an unnamed
                    // column's naming + lives in its own header slot above.
                    Button {
                        addingSubcategoryToGroup = group.id
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)
                    .frame(width: habitAddButtonWidth)
                }
            }
        }
        .frame(height: headerRowHeight)
        // Same trailing overhang as the band below, so the pill's right
        // edge meets the band's instead of stopping a sliver short.
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(habitSectionShading(for: group))
                .padding(.trailing, -habitBandOverhang(for: group))
        )
        // The column band starts under the header pill, so the pill/band
        // seam and the pill's rounded-corner notches show band color
        // instead of bare background. Top corners round off the band's
        // upper end; the last day row rounds the lower one.
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8)
                .fill(habitBandShading(for: group))
                .padding(.trailing, -habitBandOverhang(for: group))
        )
    }

    /// Layout-mode accent swatch beside the category title: a rounded
    /// square — circles are Cells mode's selection language — filled with
    /// the current color, or a rainbow gradient when none is set so it
    /// reads as "pick a color", not an empty selection bubble. Opens the
    /// swatch popover.
    func habitColorDot(for group: HabitGroup) -> some View {
        Button {
            colorPickingCategory = group.id
        } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(
                    habitAccent(for: group).map(AnyShapeStyle.init)
                        ?? AnyShapeStyle(AngularGradient(
                            colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                            center: .center
                        ))
                )
                .frame(width: 13, height: 13)
                // Small glyph, comfortable tap.
                .padding(4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(
            isPresented: Binding(
                get: { colorPickingCategory == group.id },
                set: { if !$0 { colorPickingCategory = nil } }
            )
        ) {
            habitColorPalette(for: group)
                .presentationCompactAdaptation(.popover)
        }
    }

    /// The swatch grid inside the popover: no-color first, then the fixed
    /// palette. The current choice wears a ring.
    func habitColorPalette(for group: HabitGroup) -> some View {
        // 6 across: with 11 colors plus no-color, the grid fills 6×2
        // exactly instead of leaving stragglers on the second row.
        let options: [String?] = [nil] + HabitPalette.names
        let columns = Array(repeating: GridItem(.fixed(30), spacing: 8), count: 6)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(options, id: \.self) { name in
                Button {
                    setCategoryColor(name, for: group.id)
                    colorPickingCategory = nil
                } label: {
                    Group {
                        if let color = HabitPalette.color(named: name) {
                            Circle().fill(color)
                        } else {
                            Image(systemName: "circle.slash")
                                .font(.system(size: 22, weight: .light))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .overlay {
                        if group.color == name {
                            Circle()
                                .strokeBorder(Color.secondary, lineWidth: 2)
                                .frame(width: 32, height: 32)
                        }
                    }
                    .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
    }

    /// The header row across every category group. Adding a category lives
    /// in the week navigation bar (Layout mode), not here, so it never
    /// hides at the end of the horizontal scroll.
    var habitHeaderRow: some View {
        HStack(spacing: habitGroupSpacing) {
            ForEach(habitGroups) { group in
                habitGroupHeader(for: group)
            }
        }
        // Same edge padding as mealHeaderRow, keeping the two views'
        // headers aligned when toggling between them.
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: headerRowHeight, alignment: .leading)
    }

    /// One day's note for a category, shown as a read-only preview — full
    /// editing happens in the bottom editor bar, which fits sentence-length
    /// text the slot-sized box never could. Text renders as a Text view so
    /// truncation keeps whole words plus an ellipsis ("Magnesium, k2…")
    /// instead of TextEditor's mid-word wrapping. Stored notes render
    /// primary; with none, the schedule template shows dimmed (a stored
    /// note wins while it exists; deleting it in the bar restores the
    /// template, since emptied notes are removed rather than kept as "").
    func habitNoteCell(for date: Date, group: HabitGroup) -> some View {
        let key = habitNoteKey(for: date, groupID: group.id)
        let isSelected = selectedHabitNotes.contains(key)
        let isCopied = copiedHabitNotes.contains(key)
        let stored = habitNotes[key]
        let template = stored == nil ? scheduleText(for: date, groupID: group.id) : nil
        let columnWidth = habitCategoryColumnWidth(for: group.name)
        // Constant box width for every category — the column grows with
        // longer names to fit the title, but note boxes shouldn't inherit
        // that; name length and note space are unrelated. The 24pt spread
        // leaves ~12pt of band visible on each side.
        let boxWidth = habitCategoryColumnBaseWidth - 24
        // Pre-broken to the box's text width (6pt padding each side) —
        // see habitNotePreview for why previews don't use natural wrap.
        return Text(habitNotePreview(stored ?? template ?? "", lineWidth: boxWidth - 12))
            .font(isRegularWidth ? .subheadline : .caption)
            .foregroundStyle(stored != nil ? Color.primary : Color.secondary)
            .lineLimit(3)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(6)
            // The box fills its column (small inset aside) rather than
            // staying meal-slot sized — the column was already wider, so
            // this is free text width with no layout overlap.
            .frame(width: boxWidth, height: slotHeight)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(habitCellShading(for: group))
            )
            .overlay(
                // Same selected wash as the checkbox cells.
                RoundedRectangle(cornerRadius: 10)
                    .fill(isCellsHabitsMode && isSelected ? habitSelectionWash(for: group) : .clear)
                    .allowsHitTesting(false)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.blue.opacity(0.6))
                    .opacity(isCellsHabitsMode && isCopied && !isSelected ? 1 : 0)
            )
            .overlay(
                // Marks the cell the editor bar is currently targeting.
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.blue.opacity(0.7), lineWidth: 1.5)
                    .opacity(habitNoteEditTarget == key ? 1 : 0)
            )
            .overlay(alignment: .topTrailing) {
                // Meals-style selection circle on the slot corner. Fine here
                // where it can't be confused with a checkbox — the checkbox
                // cells rely on the wash alone for exactly that reason.
                if isCellsHabitsMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: isRegularWidth ? 16 : 14))
                        .foregroundStyle(isSelected ? Color.blue : Color.secondary.opacity(0.5))
                        .background(Circle().fill(Color(.systemBackground)))
                        .offset(x: 4, y: -4)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                // Cells mode: selection. Normal view: open the editor bar
                // for this note. Grid/Plan modes: inert.
                if isCellsHabitsMode {
                    if isSelected {
                        selectedHabitNotes.remove(key)
                    } else {
                        selectedHabitNotes.insert(key)
                    }
                } else if !isEditingHabits {
                    habitNoteEditTarget = key
                    noteBarFocused = true
                }
            }
            .frame(width: columnWidth, alignment: .center)
    }

    /// The bar edits the week's notes in the normal view, and the schedule
    /// draft in Plan mode. Done never publishes anything: draft text still
    /// commits only through the category's Set button, keeping the bar's
    /// meaning identical in both views.
    func noteBarBinding(for target: HabitNoteKey) -> Binding<String> {
        if isScheduleHabitsMode {
            let dayIndex = weekdayIndex(of: target.date)
            return Binding(
                get: { scheduleDrafts[target.groupID]?[dayIndex] ?? "" },
                set: { scheduleDrafts[target.groupID, default: Array(repeating: "", count: 7)][dayIndex] = $0 }
            )
        }
        return Binding(
            get: { habitNotes[target] ?? "" },
            // Emptying a note removes it entirely rather than storing "",
            // so the schedule template (when one applies) comes back the
            // moment the text is gone.
            set: { habitNotes[target] = $0.isEmpty ? nil : $0 }
        )
    }

    /// Bottom editor bar for the note or plan cell the user tapped — the
    /// meals bars' pattern (addFoodBar/editTimeBar), giving full-width
    /// space to text the grid cell can only preview. Just the field and
    /// Done: the target cell's blue outline already says which note this
    /// is. In the normal view the field's prompt is the day's schedule
    /// template when one applies, mirroring the cell's fallback display.
    var habitNoteEditBar: some View {
        HStack(spacing: 8) {
            if let target = habitNoteEditTarget {
                let text = noteBarBinding(for: target)
                ZStack(alignment: .topLeading) {
                    // A TextField prompt always renders single-line, eliding
                    // with "…" whatever the axis, so the empty-note fallback
                    // (the day's schedule template) is drawn as an overlay
                    // that wraps just like typed text.
                    if text.wrappedValue.isEmpty {
                        Text(
                            isScheduleHabitsMode
                                ? "Plan"
                                : (scheduleText(for: target.date, groupID: target.groupID) ?? "Notes")
                        )
                        .lineLimit(6)
                        // Darker than the system placeholder shade so a
                        // template plan stays readable, matching the grid
                        // cell's fallback color so it reads as the same text.
                        .foregroundStyle(Color.secondary)
                    }
                    TextField("", text: text, axis: .vertical)
                        // Past the cap the focused field scrolls internally,
                        // so long notes never grow the bar into the grid.
                        // The overlay shares the cap so both truncation
                        // behaviors kick in at the same height.
                        .lineLimit(1...6)
                        // A vertical-axis TextField doesn't remeasure when
                        // its text is swapped out from under it (retapping
                        // another cell), so rebuild it per target to get the
                        // full wrapped height.
                        .id(target)
                        .autocorrectionDisabled()
                        .focused($noteBarFocused)
                        // Room for the clear button, so long lines wrap
                        // before running under it.
                        .padding(.trailing, 22)
                }
                .font(isRegularWidth ? .body : .subheadline)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .overlay(alignment: .trailing) {
                    // Standard field-clearing affordance — the alternative
                    // is select-all + backspace. Emptying a note removes it
                    // (restoring any schedule template); a plan draft just
                    // goes blank until Set commits it.
                    if !text.wrappedValue.isEmpty {
                        Button {
                            text.wrappedValue = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 8)
                    } else if !isScheduleHabitsMode,
                              let template = scheduleText(for: target.date, groupID: target.groupID) {
                        // The slot's complementary state: field empty with a
                        // plan showing through, so one tap adopts the plan
                        // text for tweaking instead of retyping it. Applying
                        // stores it as a real note, which also pins this day
                        // against future plan edits or removal.
                        Button {
                            text.wrappedValue = template
                        } label: {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 8)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(.secondarySystemBackground))
                )
                Button("Done") {
                    habitNoteEditTarget = nil
                }
                .fontWeight(.semibold)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .onAppear { noteBarFocused = true }
    }

    /// One weekday's template text in the Plan sub-mode: a read-only
    /// preview like the note cells, tapping which opens the editor bar
    /// bound to the category's draft — never to any actual week's notes.
    func scheduleDraftCell(for date: Date, group: HabitGroup) -> some View {
        let key = habitNoteKey(for: date, groupID: group.id)
        let columnWidth = habitCategoryColumnWidth(for: group.name)
        // Same constant box width as the note cells.
        let boxWidth = habitCategoryColumnBaseWidth - 24
        // Same pre-broken preview wrap as the note cells.
        return Text(habitNotePreview(scheduleDrafts[group.id]?[weekdayIndex(of: date)] ?? "", lineWidth: boxWidth - 12))
            .font(isRegularWidth ? .subheadline : .caption)
            .foregroundStyle(Color.primary)
            .lineLimit(3)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(6)
            // Same column-filling width as the note cells.
            .frame(width: boxWidth, height: slotHeight)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(habitCellShading(for: group))
            )
            .overlay(
                // Marks the cell the editor bar is currently targeting.
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.blue.opacity(0.7), lineWidth: 1.5)
                    .opacity(habitNoteEditTarget == key ? 1 : 0)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                habitNoteEditTarget = key
                noteBarFocused = true
            }
            .frame(width: columnWidth, alignment: .center)
    }

    /// Collapsed-state summary for one day: a dot per subcategory, filled
    /// when that habit is checked, laid out three per row (at most twelve,
    /// matching the subcategory cap).
    func collapsedHabitSummary(for date: Date, group: HabitGroup) -> some View {
        let dotSize: CGFloat = isRegularWidth ? 10 : 8
        let spacing: CGFloat = isRegularWidth ? 6 : 5
        // An empty category tracks a single unnamed checkbox (nil column),
        // so its collapsed view is a single dot.
        let columns = visibleSubcategories(of: group)
        let shown: [UUID?] = columns.isEmpty ? [nil] : columns.map(\.id)
        let rows = stride(from: 0, to: shown.count, by: 3).map {
            Array(shown[$0..<min($0 + 3, shown.count)])
        }
        return VStack(spacing: spacing) {
            ForEach(rows.indices, id: \.self) { rowIndex in
                HStack(spacing: spacing) {
                    ForEach(rows[rowIndex], id: \.self) { columnID in
                        let isChecked = checkedHabits.contains(
                            habitKey(for: date, groupID: group.id, columnID: columnID)
                        )
                        Group {
                            if isChecked {
                                Circle()
                                    .fill(Color.blue)
                            } else {
                                Circle()
                                    .strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.5)
                            }
                        }
                        .frame(width: dotSize, height: dotSize)
                    }
                }
            }
        }
        .frame(width: habitCategoryColumnWidth(for: group.name), height: slotHeight)
    }

    /// Below-grid toggle for each collapsed category, flipping its column
    /// between the checkbox/summary face and the day-notes face. Expanded
    /// categories keep an empty slot of their full stretch width so the
    /// icons stay under their columns.
    var collapsedFaceToggleRow: some View {
        HStack(spacing: habitGroupSpacing) {
            ForEach(habitGroups) { group in
                Group {
                    if collapsedGroups.contains(group.id) {
                        Button {
                            withAnimation {
                                if collapsedNotesGroups.contains(group.id) {
                                    collapsedNotesGroups.remove(group.id)
                                } else {
                                    collapsedNotesGroups.insert(group.id)
                                }
                            }
                        } label: {
                            // Shows the current face. "checklist" (not a
                            // checkbox glyph) so it can't read as one more
                            // tickable box under the real ones.
                            Image(systemName: collapsedNotesGroups.contains(group.id) ? "note.text" : "checklist")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: habitGroupStretchWidth(for: group), height: 26)
            }
        }
        .padding(.leading, 4)
    }

    func habitCheckboxCell(for date: Date, group: HabitGroup, columnID: UUID?) -> some View {
        let key = habitKey(for: date, groupID: group.id, columnID: columnID)
        let isChecked = checkedHabits.contains(key)
        let isSelected = selectedHabitCells.contains(key)
        let isCopied = copiedHabitCells.contains(key)
        // Cells-mode taps toggle selection rather than the habit itself;
        // selection shows as the blue cell wash alone. Layout-mode taps are
        // inert so structural editing can't nudge the data.
        return Image(systemName: isChecked ? "checkmark.square.fill" : "square")
            .font(.system(size: isRegularWidth ? 26 : 22))
            .foregroundStyle(isChecked ? Color.blue : Color.secondary.opacity(0.5))
            .frame(width: slotWidth, height: slotHeight)
            .background(
                // Meals-style selected wash across the whole cell.
                RoundedRectangle(cornerRadius: 10)
                    .fill(isCellsHabitsMode && isSelected ? habitSelectionWash(for: group) : .clear)
            )
            .overlay(
                // Dashed "copied, awaiting paste" marker, as on meal slots;
                // the selected wash takes over when also selected.
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.blue.opacity(0.6))
                    .opacity(isCellsHabitsMode && isCopied && !isSelected ? 1 : 0)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if isEditingHabits {
                    guard isCellsHabitsMode else { return }
                    if isSelected {
                        selectedHabitCells.remove(key)
                    } else {
                        selectedHabitCells.insert(key)
                    }
                } else if isChecked {
                    checkedHabits.remove(key)
                } else {
                    checkedHabits.insert(key)
                }
            }
    }

    /// One category's stretch of a day row: the note cell plus checkbox
    /// columns, or the dot summary while collapsed.
    @ViewBuilder
    func habitGroupRow(for date: Date, group: HabitGroup, isLastDay: Bool = false) -> some View {
        HStack(spacing: slotSpacing) {
            if isCellsHabitsMode {
                // Selects this category's row for the day: its checkbox
                // cells plus the day's note — even on single-column
                // categories, where it grabs the note/check pair together.
                GroupSelectIndicator(state: rowSelectionState(for: date, group: group), size: 16)
                    .frame(width: habitRowSelectWidth, height: slotHeight)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        toggleRowSelection(for: date, group: group)
                    }
                    .transition(.opacity)
            }
            if isScheduleHabitsMode {
                // Schedule mode shows only the weekly template draft —
                // checkbox columns hide, and this cell edits the recurring
                // plan, never the week's own notes.
                scheduleDraftCell(for: date, group: group)
            } else if !isEditingHabits, collapsedGroups.contains(group.id) {
                if collapsedNotesGroups.contains(group.id) {
                    // Notes face: the standard note cell — its box already
                    // fits inside the title-column width, so notes stay
                    // readable (and tappable into the editor bar) without
                    // expanding the category.
                    habitNoteCell(for: date, group: group)
                } else if group.subcategories.count <= 1 {
                    // A single column — named or still unnamed — collapses
                    // to the live checkbox itself, labeled by the category
                    // title above it, rather than a read-only summary dot.
                    habitCheckboxCell(for: date, group: group, columnID: group.subcategories.first?.id)
                        .frame(width: habitCategoryColumnWidth(for: group.name))
                } else {
                    collapsedHabitSummary(for: date, group: group)
                }
            } else {
                // Every category renders the same shape: notes column plus
                // its check columns — a brand-new category's single column
                // is simply unnamed (a nil column ID) until the first add
                // names it.
                habitNoteCell(for: date, group: group)
                let columnIDs: [UUID?] = group.subcategories.isEmpty
                    ? [nil]
                    : visibleSubcategories(of: group).map(\.id)
                ForEach(columnIDs, id: \.self) { columnID in
                    habitCheckboxCell(for: date, group: group, columnID: columnID)
                }
                if isLayoutHabitsMode && !group.subcategories.isEmpty
                    && group.subcategories.count < CalendarView.maxHabitSubcategories {
                    // Mirrors the header's trailing add-column button so any
                    // group to the right keeps its columns under its
                    // headers. Unnamed columns have no trailing + — their
                    // naming + occupies the column's own header slot.
                    Color.clear
                        .frame(width: habitAddButtonWidth, height: slotHeight)
                }
            }
        }
        // The category's column band: full row height so, with the day
        // rows stacked at zero spacing, consecutive rows merge into one
        // continuous run of color under the group's whole stretch —
        // starting under the header pill and rounding off after Sunday.
        .frame(maxHeight: .infinity)
        .background(
            UnevenRoundedRectangle(
                bottomLeadingRadius: isLastDay ? 8 : 0,
                bottomTrailingRadius: isLastDay ? 8 : 0
            )
            .fill(habitBandShading(for: group))
            .padding(.trailing, -habitBandOverhang(for: group))
        )
    }

    /// Layout-mode footer below Sunday: one remove button under each
    /// subcategory column, mirroring the row segments' widths so every ✕
    /// sits beneath the column it deletes.
    var habitRemovalRow: some View {
        HStack(spacing: habitGroupSpacing) {
            ForEach(habitGroups) { group in
                HStack(spacing: slotSpacing) {
                    // Category removal, under the title column — two points
                    // larger than the column ✕s to mark the bigger action.
                    Button {
                        requestCategoryRemoval(group.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: isRegularWidth ? 20 : 18))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .frame(width: habitCategoryColumnWidth(for: group.name), height: headerRowHeight)
                    ForEach(visibleSubcategories(of: group)) { column in
                        Button {
                            requestColumnRemoval(column.id, from: group.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: isRegularWidth ? 18 : 16))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .frame(width: slotWidth)
                    }
                    if group.subcategories.isEmpty {
                        // No ✕ under an unnamed column — it's the category's
                        // structural minimum; removing the category is the
                        // only way to delete it.
                        Color.clear
                            .frame(width: slotWidth, height: 1)
                    } else if group.subcategories.count < CalendarView.maxHabitSubcategories {
                        // Matches the add-column button's footprint in the
                        // header and rows.
                        Color.clear
                            .frame(width: habitAddButtonWidth, height: 1)
                    }
                }
            }
        }
        .padding(.leading, 4)
        .frame(height: headerRowHeight, alignment: .leading)
    }

    /// Schedule-mode footer below Sunday: a Set button under each
    /// category's notes column, lit only once that category's draft
    /// differs from its saved schedule. Styled like the meals bars' Add
    /// Food/Add Time capsules: guarded action instead of `.disabled`,
    /// because the prominent style paints disabled buttons grey and
    /// ignores the dimmed-blue tint.
    var habitScheduleSetRow: some View {
        HStack(spacing: habitGroupSpacing) {
            ForEach(habitGroups) { group in
                let isDirty = scheduleDraftIsDirty(for: group.id)
                Button("Set") {
                    withAnimation { setSchedule(for: group.id) }
                }
                .font(isRegularWidth ? .body : .subheadline)
                .fontWeight(.semibold)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(isDirty ? Color.blue : Color.blue.opacity(0.35))
                .frame(width: habitCategoryColumnWidth(for: group.name), height: headerRowHeight)
            }
        }
        .padding(.leading, 4)
        .frame(height: headerRowHeight, alignment: .leading)
        // Breathing room below the band's rounded end, which the day rows
        // above (stacked at zero spacing) deliberately don't have.
        .padding(.top, 6)
    }

    /// Name lookup for the column-removal alert title, resolved at
    /// presentation time like the other alerts.
    var columnPendingRemovalName: String {
        guard let pending = columnPendingRemoval,
              let group = habits.group(pending.groupID) else { return "" }
        return group.subcategories.first { $0.id == pending.columnID }?.name ?? ""
    }

    /// The habits-edit alert chain, hung on an invisible background anchor
    /// both to keep them together and to keep the body's modifier chain
    /// small enough for the type-checker. Alert states hold IDs; titles
    /// look the names up at presentation time.
    var habitEditAlerts: some View {
        Color.clear
            .alert(
                "Rename Category",
                isPresented: Binding(
                    get: { renamingCategory != nil },
                    set: { if !$0 { renamingCategory = nil } }
                )
            ) {
                TextField("Name", text: $renameText)
                    .autocorrectionDisabled()
                Button("Save") {
                    if let groupID = renamingCategory {
                        renameCategory(groupID, to: renameText)
                    }
                    renameText = ""
                }
                Button("Cancel", role: .cancel) { renameText = "" }
            }
            .alert(
                "Rename Column",
                isPresented: Binding(
                    get: { renamingSubcategory != nil },
                    set: { if !$0 { renamingSubcategory = nil } }
                )
            ) {
                TextField("Name", text: $renameText)
                    .autocorrectionDisabled()
                Button("Save") {
                    if let target = renamingSubcategory {
                        renameSubcategory(in: target.groupID, columnID: target.columnID, to: renameText)
                    }
                    renameText = ""
                }
                Button("Cancel", role: .cancel) { renameText = "" }
            }
            .alert("New Category", isPresented: $showingAddCategory) {
                TextField("Name", text: $newCategoryName)
                    .autocorrectionDisabled()
                Button("Add") { addCategory() }
                Button("Cancel", role: .cancel) { newCategoryName = "" }
            }
            .alert(
                "Add \(addingSubcategoryToGroup.flatMap { habits.group($0)?.name } ?? "") Column",
                isPresented: Binding(
                    get: { addingSubcategoryToGroup != nil },
                    set: { if !$0 { addingSubcategoryToGroup = nil } }
                )
            ) {
                TextField("Name", text: $newSubcategoryName)
                    .autocorrectionDisabled()
                Button("Add") {
                    if let groupID = addingSubcategoryToGroup {
                        addSubcategory(to: groupID)
                    }
                }
                Button("Cancel", role: .cancel) { newSubcategoryName = "" }
            }
            .alert(
                "Remove \(categoryPendingRemoval.flatMap { habits.group($0)?.name } ?? "")?",
                isPresented: Binding(
                    get: { categoryPendingRemoval != nil },
                    set: { if !$0 { categoryPendingRemoval = nil } }
                )
            ) {
                Button("Remove", role: .destructive) {
                    if let groupID = categoryPendingRemoval {
                        removeCategory(groupID)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                if let stats = categoryRemovalStats {
                    // A confirmed-empty category gets no message: there is
                    // nothing to clear, so the title carries the question.
                    if stats.checks + stats.notes > 0 {
                        Text("This clears \(stats.checks) checked \(stats.checks == 1 ? "box" : "boxes") and \(stats.notes) \(stats.notes == 1 ? "note" : "notes") across all weeks.")
                    }
                } else {
                    Text("This clears its checkboxes and notes for all days.")
                }
            }
            // Only reached when the column has stored checks (or the
            // stats fetch failed) — empty columns skip straight to
            // removal (requestColumnRemoval).
            .alert(
                "Remove \(columnPendingRemovalName)?",
                isPresented: Binding(
                    get: { columnPendingRemoval != nil },
                    set: { if !$0 { columnPendingRemoval = nil } }
                )
            ) {
                Button("Remove", role: .destructive) {
                    if let pending = columnPendingRemoval {
                        removeSubcategory(pending.columnID, from: pending.groupID)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                if let checks = columnRemovalChecks {
                    Text("This clears \(checks) checked \(checks == 1 ? "box" : "boxes") across all weeks.")
                } else {
                    Text("This clears its checkboxes for all days.")
                }
            }
            .alert(
                "Name Already Used",
                isPresented: Binding(
                    get: { duplicateNameWarning != nil },
                    set: { if !$0 { duplicateNameWarning = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(duplicateNameWarning ?? "")
            }
    }

    /// Habits counterpart of `mealsGrid`: the same pinned day-label column
    /// and row heights, with checkbox columns under two-level headers.
    var habitsGrid: some View {
        ScrollView(.vertical, showsIndicators: false) {
            // Top alignment so the edit-mode removal row, which makes the
            // right side taller than the day-label column, grows downward
            // instead of re-centering the grid against the labels.
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    // Corner spacer matching the header row, so the day
                    // rows line up with the checkbox rows.
                    Color.clear
                        .frame(width: labelColumnWidth, height: headerRowHeight)
                    ForEach(0..<7, id: \.self) { index in
                        if isScheduleHabitsMode {
                            // The schedule is week-generic, so the labels
                            // drop their dates: this is every Monday, not
                            // a particular one.
                            Text(dayLabels[index])
                                .font(isRegularWidth ? .body : .subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(.primary)
                                .frame(width: labelColumnWidth, height: rowHeight)
                        } else {
                            DayLabel(
                                text: dayLabels[index],
                                date: weekDates[index],
                                isRegularWidth: isRegularWidth
                            )
                            .frame(width: labelColumnWidth, height: rowHeight)
                        }
                        if index < 6 { Divider() }
                    }
                }
                .padding(.leading, labelColumnLeadingPadding)
                .frame(width: labelColumnWidth + labelColumnLeadingPadding)
                .background(Color(.systemBackground))
                .zIndex(1)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            habitHeaderRow
                            ForEach(0..<7, id: \.self) { index in
                                // Row and divider share a width-hugging
                                // stack so the divider ends where the last
                                // category's shading does (plus the same
                                // trailing overhang), instead of stretching
                                // across the whole scroll area.
                                VStack(spacing: 0) {
                                    HStack(spacing: habitGroupSpacing) {
                                        ForEach(habitGroups) { group in
                                            habitGroupRow(for: weekDates[index], group: group, isLastDay: index == 6)
                                        }
                                    }
                                    // Same leading padding as habitHeaderRow, so
                                    // the cells sit exactly under their headers.
                                    .padding(.leading, 4)
                                    .frame(height: rowHeight)
                                    if index < 6 {
                                        // The divider tracks the last
                                        // group's own overhang (zero while
                                        // collapsed) so it ends flush with
                                        // that band's edge.
                                        Divider()
                                            .padding(.trailing, -(habitGroups.last.map { habitBandOverhang(for: $0) } ?? 0))
                                    }
                                }
                                .fixedSize(horizontal: true, vertical: false)
                            }
                            if isLayoutHabitsMode {
                                habitRemovalRow
                                    .transition(.opacity)
                            } else if isScheduleHabitsMode {
                                habitScheduleSetRow
                                    .transition(.opacity)
                            } else if !isEditingHabits && habitGroups.contains(where: { collapsedGroups.contains($0.id) }) {
                                collapsedFaceToggleRow
                                    .transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Scroll anchor covering the whole grid content;
                        // aiming at its trailing edge scrolls fully to the
                        // end, where a just-added category lives.
                        .id("habitsGridContent")
                    }
                    .onChange(of: pendingCategoryScroll) { _, target in
                        guard target != nil else { return }
                        // One tick, so the un-animated append has committed
                        // its layout and the trailing offset is computed
                        // against the final content width.
                        DispatchQueue.main.async {
                            withAnimation { proxy.scrollTo("habitsGridContent", anchor: .trailing) }
                            pendingCategoryScroll = nil
                        }
                    }
                }
            }
        }
    }
}
