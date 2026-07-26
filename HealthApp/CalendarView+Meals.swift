import SwiftUI

// The meals grid and its edit-mode logic: slot cells, drag-and-drop,
// selection, clipboard, day totals, and the edit bars. Shared layout
// metrics and the mixed-tab chrome (weekNavigationBar, toolbar, body)
// stay in CalendarView.swift.
extension CalendarView {
    var editTime: Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = (editHour % 12) + (editIsPM ? 12 : 0)
        components.minute = editMinuteIsHalfPast ? 30 : 0
        return calendar.date(from: components) ?? Date()
    }

    func resetEditTimeToNow() {
        let hour24 = Calendar.current.component(.hour, from: Date())
        editIsPM = hour24 >= 12
        let hour12 = hour24 % 12
        editHour = hour12 == 0 ? 12 : hour12
    }

    func slotCount(for date: Date) -> Int {
        coordinator.slotCounts[Calendar.current.startOfDay(for: date)] ?? 4
    }

    func addSlotForAllDays() {
        guard mealColumnCount < CalendarView.maxMealColumns else { return }
        coordinator.snapshotCalendarState()
        for date in weekDates {
            let key = Calendar.current.startOfDay(for: date)
            coordinator.slotCounts[key, default: 4] += 1
        }
    }

    func removeSlotForAllDays() {
        guard mealColumnCount > 1 else { return }
        coordinator.snapshotCalendarState()
        let removedIndex = mealColumnCount - 1
        for date in weekDates {
            let key = Calendar.current.startOfDay(for: date)
            coordinator.slotCounts[key, default: 4] -= 1
            coordinator.selectedSlots.remove(MealSlotKey(date: key, index: removedIndex))
            coordinator.assignments.removeValue(forKey: MealSlotKey(date: key, index: removedIndex))
        }
    }

    func toggleSlotSelection(for date: Date, index: Int) {
        coordinator.toggleSlot(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    /// Swaps the two slots' assigned foods (a swap so a mis-drop never
    /// destroys the target's contents). Slot times deliberately stay put —
    /// "Meal 2 at 12:30" is a property of the position, not of the food.
    @discardableResult
    func moveSlotFoods(from source: MealSlotKey, to target: MealSlotKey) -> Bool {
        guard source != target,
              coordinator.assignments[source] != nil || coordinator.assignments[target] != nil
        else { return false }
        coordinator.snapshotCalendarState()
        withAnimation {
            let sourceFoods = coordinator.assignments[source]
            coordinator.assignments[source] = coordinator.assignments[target]
            coordinator.assignments[target] = sourceFoods
        }
        return true
    }

    func slotDropDestination(_ view: some View, key: MealSlotKey) -> some View {
        view.dropDestination(for: DraggedMealSlot.self) { items, _ in
            guard let dragged = items.first else { return false }
            return moveSlotFoods(from: dragged.key, to: key)
        } isTargeted: { targeted in
            if targeted {
                dragTargetSlot = key
            } else if dragTargetSlot == key {
                dragTargetSlot = nil
            }
        }
    }

    /// One grid cell. While editing, every slot accepts drops and slots with
    /// assigned foods can be picked up (dragging an empty slot has nothing to
    /// say); outside edit mode the grid stays inert for drag-and-drop.
    @ViewBuilder
    func slotCell(for date: Date, index slotIndex: Int) -> some View {
        let key = MealSlotKey(date: Calendar.current.startOfDay(for: date), index: slotIndex)
        let cell = MealSlotView(
            isSelectable: isSelectionEnabled,
            isSelected: isSlotSelected(for: date, index: slotIndex),
            isCopied: isSlotCopied(for: date, index: slotIndex),
            assignedCount: assignedCount(for: date, index: slotIndex),
            assignedTime: assignedTime(for: date, index: slotIndex),
            width: slotWidth,
            height: slotHeight,
            isRegularWidth: isRegularWidth,
            isDropTargeted: dragTargetSlot == key
        )
        .onTapGesture {
            guard isSelectionEnabled else { return }
            toggleSlotSelection(for: date, index: slotIndex)
        }

        if coordinator.isEditingCalendar {
            if assignedCount(for: date, index: slotIndex) > 0 {
                slotDropDestination(cell.draggable(DraggedMealSlot(key: key)), key: key)
            } else {
                slotDropDestination(cell, key: key)
            }
        } else {
            cell
        }
    }

    /// Slots can be checkbox-selected while editing, or while a recording flow
    /// started from the Food tab is waiting for meal slots to be picked. The
    /// default view is read-only.
    var isSelectionEnabled: Bool {
        coordinator.isEditingCalendar || coordinator.isActive
    }

    // MARK: Bulk selection (edit mode only)

    /// Every slot key in a meal column, skipping days whose slot count doesn't
    /// reach that column.
    func columnSlotKeys(_ index: Int) -> [MealSlotKey] {
        weekDates.compactMap { date in
            index < slotCount(for: date)
                ? MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)
                : nil
        }
    }

    func daySlotKeys(_ date: Date) -> [MealSlotKey] {
        let key = Calendar.current.startOfDay(for: date)
        return (0..<slotCount(for: date)).map { MealSlotKey(date: key, index: $0) }
    }

    var allSlotKeys: [MealSlotKey] {
        weekDates.flatMap(daySlotKeys)
    }

    func selectionState(for keys: [MealSlotKey]) -> GroupSelectionState {
        let selectedCount = keys.filter(coordinator.selectedSlots.contains).count
        if selectedCount == 0 { return .empty }
        return selectedCount == keys.count ? .full : .partial
    }

    // MARK: Copy / paste (edit mode only)

    /// Applies the clipboard to the current selection, then deselects (the
    /// same settle-after-acting behavior as time assignment and Clear).
    /// A single copied cell fills every selected slot; a multi-cell pattern is
    /// anchored at the selection's top-left cell, keeping its relative layout.
    /// Pattern cells that would land outside the visible week or beyond a
    /// day's slot count are skipped rather than growing the grid.
    func pasteClipboard() {
        let clipboard = coordinator.slotClipboard
        guard !clipboard.isEmpty, !coordinator.selectedSlots.isEmpty else { return }
        coordinator.snapshotCalendarState()
        if clipboard.count == 1, let cell = clipboard.first {
            for key in coordinator.selectedSlots {
                apply(cell, to: key)
            }
        } else {
            let calendar = Calendar.current
            let anchor = coordinator.selectedSlots.min { ($0.date, $0.index) < ($1.date, $1.index) }!
            for cell in clipboard {
                guard let date = calendar.date(byAdding: .day, value: cell.dayOffset, to: anchor.date) else { continue }
                let index = anchor.index + cell.indexOffset
                guard weekDates.contains(where: { calendar.isDate($0, inSameDayAs: date) }),
                      index >= 0, index < slotCount(for: date) else { continue }
                apply(cell, to: MealSlotKey(date: calendar.startOfDay(for: date), index: index))
            }
        }
        coordinator.selectedSlots.removeAll()
        coordinator.copiedSlots.removeAll()
    }

    /// Paste replaces the target slot's focused payload outright: an empty
    /// copied cell clears it. The unfocused payload is untouched.
    func apply(_ cell: SlotClipboardCell, to key: MealSlotKey) {
        switch coordinator.calendarEditFocus {
        case .meals:
            if cell.foods.isEmpty {
                coordinator.assignments.removeValue(forKey: key)
            } else {
                coordinator.assignments[key] = cell.foods
            }
        case .times:
            if let time = cell.time {
                coordinator.slotTimes[key] = time
            } else {
                coordinator.slotTimes.removeValue(forKey: key)
            }
        }
    }

    func isSlotSelected(for date: Date, index: Int) -> Bool {
        coordinator.selectedSlots.contains(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    func isSlotCopied(for date: Date, index: Int) -> Bool {
        coordinator.copiedSlots.contains(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    func assignedCount(for date: Date, index: Int) -> Int {
        coordinator.assignments[MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)]?.count ?? 0
    }

    func assignedTime(for date: Date, index: Int) -> Date? {
        coordinator.slotTimes[MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)]
    }

    /// True once at least one selected slot actually has the focused payload
    /// (assigned food in Meals mode, a time in Times mode). Copy and Clear
    /// only enable when the selection holds something to act on.
    var selectionHasFocusedContent: Bool {
        switch coordinator.calendarEditFocus {
        case .meals:
            coordinator.selectedSlots.contains {
                !(coordinator.assignments[$0]?.isEmpty ?? true)
            }
        case .times:
            coordinator.selectedSlots.contains {
                coordinator.slotTimes[$0] != nil
            }
        }
    }

    var healthsByID: [Int: HealthItem] {
        Dictionary(uniqueKeysWithValues: viewModel.healths.map { ($0.id, $0) })
    }

    /// Unique food names assigned anywhere in the visible week — items by
    /// title, combos by their ingredient names (the shopping-relevant
    /// parts). Case-insensitive dedup, first spelling wins; alphabetical
    /// so variant spellings land adjacent. Deliberately no quantities:
    /// this is a week summary, not a grocery list (see roadmap note).
    var weekFoodNames: [String] {
        let calendar = Calendar.current
        let byID = healthsByID
        var namesByKey: [String: String] = [:]
        func add(_ raw: String) {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, namesByKey[name.lowercased()] == nil else { return }
            namesByKey[name.lowercased()] = name
        }
        for date in weekDates {
            let day = calendar.startOfDay(for: date)
            for index in 0..<slotCount(for: date) {
                guard let foods = coordinator.assignments[MealSlotKey(date: day, index: index)] else { continue }
                for id in foods.keys {
                    guard let item = byID[id] else { continue }
                    if item.comboItems.isEmpty {
                        add(item.title)
                    } else {
                        for ingredient in item.comboItems {
                            add(ingredient.name)
                        }
                    }
                }
            }
        }
        return namesByKey.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The grouped counterpart of `weekFoodNames`: standalone items on one
    /// side, combos (with their ingredient lists intact) on the other, so
    /// it's clear which ingredients belong to which combo. Same dedup
    /// rules — case-insensitive, first spelling wins, alphabetical.
    var weekFoodsBreakdown: (items: [String], combos: [(name: String, ingredients: [String])]) {
        let calendar = Calendar.current
        let byID = healthsByID
        var itemsByKey: [String: String] = [:]
        var combosByKey: [String: (name: String, ingredients: [String])] = [:]
        for date in weekDates {
            let day = calendar.startOfDay(for: date)
            for index in 0..<slotCount(for: date) {
                guard let foods = coordinator.assignments[MealSlotKey(date: day, index: index)] else { continue }
                for id in foods.keys {
                    guard let item = byID[id] else { continue }
                    let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { continue }
                    if item.comboItems.isEmpty {
                        if itemsByKey[title.lowercased()] == nil {
                            itemsByKey[title.lowercased()] = title
                        }
                    } else if combosByKey[title.lowercased()] == nil {
                        // Ingredients keep the combo's own order — this is
                        // about composition, not alphabetical scanning.
                        let ingredients = item.comboItems
                            .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        combosByKey[title.lowercased()] = (title, ingredients)
                    }
                }
            }
        }
        return (
            items: itemsByKey.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending },
            combos: combosByKey.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        )
    }

    /// Share text matching whichever display is active: the combined flat
    /// list one name per line, or the sectioned breakdown with combo
    /// ingredients indented under their combo.
    var weekFoodsShareText: String {
        if weekFoodsCombined {
            return weekFoodNames.joined(separator: "\n")
        }
        let breakdown = weekFoodsBreakdown
        var lines: [String] = []
        if !breakdown.items.isEmpty {
            lines.append("Items:")
            lines.append(contentsOf: breakdown.items)
        }
        if !breakdown.combos.isEmpty {
            if !lines.isEmpty { lines.append("") }
            lines.append("Combos:")
            for combo in breakdown.combos {
                lines.append(combo.name)
                lines.append(contentsOf: combo.ingredients.map { "  - \($0)" })
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The week-at-a-glance sheet: everything the visible week's meals
    /// need. Defaults to items and combos in separate sections (combos
    /// showing their ingredients), with a segmented toggle to the flat
    /// combined list. Share exports plain text for pasting into whatever
    /// list app the user already uses — the deliberate alternative to
    /// building a grocery list.
    var weekFoodsSheet: some View {
        NavigationStack {
            Group {
                if weekFoodNames.isEmpty {
                    Text("No meals assigned this week.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        Picker("Display", selection: $weekFoodsCombined) {
                            Text("Items & Combos").tag(false)
                            Text("Combined").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        .padding(.top, 8)
                        // Breathing room before the list's grouped-gray
                        // background starts.
                        .padding(.bottom, 10)
                        if weekFoodsCombined {
                            List(weekFoodNames, id: \.self) { name in
                                Text(name)
                            }
                        } else {
                            let breakdown = weekFoodsBreakdown
                            List {
                                if !breakdown.items.isEmpty {
                                    Section("Items") {
                                        ForEach(breakdown.items, id: \.self) { name in
                                            Text(name)
                                        }
                                    }
                                }
                                if !breakdown.combos.isEmpty {
                                    Section("Combos") {
                                        ForEach(breakdown.combos, id: \.name) { combo in
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(combo.name)
                                                ForEach(Array(combo.ingredients.enumerated()), id: \.offset) { _, ingredient in
                                                    Text(ingredient)
                                                        .font(.subheadline)
                                                        .foregroundStyle(.secondary)
                                                        .padding(.leading, 12)
                                                }
                                            }
                                            .padding(.vertical, 2)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("This Week's Foods")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !weekFoodNames.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(item: weekFoodsShareText)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        showingWeekFoods = false
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    /// Sums the nutrition of every food assigned to any meal slot on the given day,
    /// scaling each by its recorded quantity and applying the same net-carbs
    /// preference used throughout the rest of the app.
    func dayTotals(for date: Date) -> (calories: Int, fat: Int, protein: Int, carbs: Int) {
        let key = Calendar.current.startOfDay(for: date)
        var quantities: [Int: Double] = [:]
        for index in 0..<slotCount(for: date) {
            for (id, quantity) in coordinator.assignments[MealSlotKey(date: key, index: index)] ?? [:] {
                quantities[id, default: 0] += quantity
            }
        }
        let byID = healthsByID
        var calories = 0.0, fat = 0.0, protein = 0.0, carbs = 0.0, fiber = 0.0
        for (id, quantity) in quantities {
            guard let totals = byID[id]?.nutritionTotals else { continue }
            calories += totals.calories * quantity
            fat += totals.fat * quantity
            protein += totals.protein * quantity
            carbs += totals.carbs * quantity
            fiber += totals.fiber * quantity
        }
        let effectiveCarbs = netCarbsEnabled ? max(carbs - fiber, 0) : carbs
        return (Int(calories.rounded()), Int(fat.rounded()), Int(protein.rounded()), Int(effectiveCarbs.rounded()))
    }

    /// Copy / paste / Clear, shown beside the month label while editing.
    var editClipboardControls: some View {
        HStack(spacing: 16) {
            Button {
                withAnimation {
                    coordinator.copySelectedSlots(focus: coordinator.calendarEditFocus)
                }
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 16))
            }
            // Explicit dimming: the group's fixed blue foregroundStyle masks
            // the automatic disabled state.
            .foregroundStyle(selectionHasFocusedContent ? Color.blue : Color.blue.opacity(0.35))
            .disabled(!selectionHasFocusedContent)
            Button {
                withAnimation {
                    pasteClipboard()
                }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 16))
            }
            .foregroundStyle(
                coordinator.slotClipboard.isEmpty || coordinator.selectedSlots.isEmpty
                    ? Color.blue.opacity(0.35)
                    : Color.blue
            )
            .disabled(coordinator.slotClipboard.isEmpty || coordinator.selectedSlots.isEmpty)
            Button("Clear") {
                withAnimation {
                    coordinator.clearSelectedSlots(focus: coordinator.calendarEditFocus)
                }
            }
            .foregroundStyle(selectionHasFocusedContent ? Color.red : Color.red.opacity(0.35))
            .disabled(!selectionHasFocusedContent)
        }
        .foregroundStyle(.blue)
    }

    var undoRedoControls: some View {
        HStack(spacing: 22) {
            Button {
                withAnimation { coordinator.undoCalendar() }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 16, weight: .semibold))
            }
            // Neutral tint sets undo/redo apart from the blue action
            // buttons; explicit dimming because the fixed foregroundStyle
            // masks the automatic disabled state.
            .foregroundStyle(coordinator.canUndoCalendar ? Color.primary : Color.primary.opacity(0.3))
            .disabled(!coordinator.canUndoCalendar)
            Button {
                withAnimation { coordinator.redoCalendar() }
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(coordinator.canRedoCalendar ? Color.primary : Color.primary.opacity(0.3))
            .disabled(!coordinator.canRedoCalendar)
        }
    }

    var mealHeaderRow: some View {
        HStack(spacing: slotSpacing) {
            Text("Nutrition")
                .font(isRegularWidth ? .subheadline : .caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .frame(width: summaryColumnWidth, alignment: .center)
            ForEach(0..<mealColumnCount, id: \.self) { index in
                HStack(spacing: 3) {
                    Text("Meal \(index + 1)")
                        .font(isRegularWidth ? .subheadline : .caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.secondary)
                    if coordinator.isEditingCalendar {
                        GroupSelectIndicator(state: selectionState(for: columnSlotKeys(index)))
                            .transition(.opacity)
                    }
                }
                .frame(width: slotWidth)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.gray.opacity(0.25))
                        .frame(width: 1, height: 16)
                        .offset(x: -slotSpacing / 2 - 0.5)
                }
                .frame(height: headerRowHeight)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard coordinator.isEditingCalendar else { return }
                    coordinator.toggleGroup(columnSlotKeys(index))
                }
            }
            if coordinator.isEditingCalendar {
                HStack(spacing: 18) {
                    if mealColumnCount > 1 {
                        Button {
                            removeSlotForAllDays()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                    if mealColumnCount < CalendarView.maxMealColumns {
                        Button {
                            addSlotForAllDays()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 8)
                .padding(.trailing, 8)
                .frame(alignment: .leading)
                .transition(.opacity)
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: headerRowHeight, alignment: .leading)
    }

    var editTimeBar: some View {
        // Tighter spacing than the default 12: the capsule button's internal
        // padding widens the row, and the bar must stay narrower than the
        // screen or it shifts the whole calendar.
        HStack(spacing: 8) {
            Picker("Hour", selection: $editHour) {
                ForEach(1...12, id: \.self) { hour in
                    Text("\(hour)").tag(hour)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()

            Picker("Minute", selection: $editMinuteIsHalfPast) {
                Text(":00").tag(false)
                Text(":30").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 88)

            Picker("AM/PM", selection: $editIsPM) {
                Text("AM").tag(false)
                Text("PM").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 82)

            // minLength 0 so the fixed-size controls can't push the bar —
            // and with it the whole calendar VStack — wider than the screen.
            Spacer(minLength: 0)
            Button("Add Time") {
                guard !coordinator.selectedSlots.isEmpty else { return }
                withAnimation {
                    coordinator.assignTime(editTime, to: coordinator.selectedSlots)
                }
            }
            .fontWeight(.semibold)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            // Same pattern as addFoodBar: guarded action instead of
            // .disabled, because the prominent style paints disabled
            // buttons grey and ignores the dimmed-blue tint.
            .tint(coordinator.selectedSlots.isEmpty ? Color.blue.opacity(0.35) : Color.blue)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// Toggles the edit session. Entry/exit side effects live in the
    /// `onChange(of: coordinator.isEditingCalendar)` handler rather than
    /// here, so they run no matter who flips the session — this button, the
    /// Food tab's Cancel, or the recording auto-enter/exit.
    /// Meals-mode counterpart of `editTimeBar`: assigns the food selection
    /// (routing to the Food tab first if none is picked yet).
    var addFoodBar: some View {
        Button("Add Food") {
            guard !coordinator.selectedSlots.isEmpty else { return }
            coordinator.begin()
            coordinator.attemptAssign()
        }
        .font(.title3)
        .fontWeight(.semibold)
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        // Not .disabled: the prominent style paints disabled buttons system
        // grey, ignoring tint. Guarding the action instead keeps the
        // inactive state a faded blue (matching the clipboard buttons).
        .tint(coordinator.selectedSlots.isEmpty ? Color.blue.opacity(0.35) : Color.blue)
        .frame(maxWidth: .infinity, minHeight: 34)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// The week grid: day labels pinned on the left, meal columns scrolling
    /// horizontally beside them.
    var mealsGrid: some View {
        ScrollView(.vertical, showsIndicators: false) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    // Corner above the day labels: selects/deselects the
                    // whole week's slots while editing.
                    Group {
                        if coordinator.isEditingCalendar {
                            GroupSelectIndicator(state: selectionState(for: allSlotKeys), size: 16)
                                .transition(.opacity)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: labelColumnWidth, height: headerRowHeight)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard coordinator.isEditingCalendar else { return }
                        coordinator.toggleGroup(allSlotKeys)
                    }
                    ForEach(0..<7, id: \.self) { index in
                        DayLabel(
                            text: dayLabels[index],
                            date: weekDates[index],
                            selectionState: coordinator.isEditingCalendar
                                ? selectionState(for: daySlotKeys(weekDates[index]))
                                : nil,
                            isRegularWidth: isRegularWidth
                        )
                        .frame(width: labelColumnWidth, height: rowHeight)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            // Tap is reserved for a future day view
                            // outside of edit mode.
                            guard coordinator.isEditingCalendar else { return }
                            coordinator.toggleGroup(daySlotKeys(weekDates[index]))
                        }
                        if index < 6 { Divider() }
                    }
                }
                .padding(.leading, labelColumnLeadingPadding)
                .frame(width: labelColumnWidth + labelColumnLeadingPadding)
                .background(Color(.systemBackground))
                .zIndex(1)

                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        mealHeaderRow
                        ForEach(0..<7, id: \.self) { index in
                            HStack(spacing: slotSpacing) {
                                let totals = dayTotals(for: weekDates[index])
                                DayTotalsView(
                                    calories: totals.calories,
                                    fat: totals.fat,
                                    protein: totals.protein,
                                    carbs: totals.carbs,
                                    netCarbsEnabled: netCarbsEnabled,
                                    width: summaryColumnWidth,
                                    height: slotHeight,
                                    isRegularWidth: isRegularWidth
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    guard coordinator.isEditingCalendar else { return }
                                    coordinator.toggleGroup(daySlotKeys(weekDates[index]))
                                }
                                ForEach(0..<slotCount(for: weekDates[index]), id: \.self) { slotIndex in
                                    slotCell(for: weekDates[index], index: slotIndex)
                                }
                            }
                            .padding(.leading, 0)
                            .padding(.trailing, 0)
                            .frame(height: rowHeight)
                            if index < 6 { Divider() }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
