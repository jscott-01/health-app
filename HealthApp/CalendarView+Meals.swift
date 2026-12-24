import SwiftUI

// The meals grid and its edit-mode logic: slot cells, drag-and-drop,
// selection, clipboard, day totals, and the edit bars. Shared layout
// metrics and the mixed-tab chrome (weekNavigationBar, toolbar, body)
// stay in CalendarView.swift.
extension CalendarView {
    func slotCount(for date: Date) -> Int {
        coordinator.slotCounts[Calendar.current.startOfDay(for: date)] ?? 4
    }

    /// False until the visible week's stored meals have been fetched. The
    /// grid is dimmed and inert until then.
    var isWeekLoaded: Bool { weekDates.allSatisfy(coordinator.isLoaded) }

    func addSlotForAllDays() {
        guard isWeekLoaded, mealColumnCount < CalendarView.maxMealColumns else { return }
        coordinator.snapshotCalendarState()
        for date in weekDates {
            let key = Calendar.current.startOfDay(for: date)
            coordinator.slotCounts[key, default: 4] += 1
        }
    }

    /// Foods and one-off entries held by the last meal column across the
    /// visible week: what removing that column would clear.
    var lastColumnMealCount: Int {
        let index = mealColumnCount - 1
        return weekDates.reduce(0) { $0 + assignedCount(for: $1, index: index) }
    }

    func removeSlotForAllDays() {
        guard isWeekLoaded, mealColumnCount > 1 else { return }
        coordinator.snapshotCalendarState()
        let removedIndex = mealColumnCount - 1
        for date in weekDates {
            let key = Calendar.current.startOfDay(for: date)
            coordinator.slotCounts[key, default: 4] -= 1
            coordinator.selectedSlots.remove(MealSlotKey(date: key, index: removedIndex))
            coordinator.assignments.removeValue(forKey: MealSlotKey(date: key, index: removedIndex))
            // One-off entries too, or they stay saved out of sight and
            // come back when the column is re-added.
            coordinator.slotEntries.removeValue(forKey: MealSlotKey(date: key, index: removedIndex))
        }
    }

    func toggleSlotSelection(for date: Date, index: Int) {
        coordinator.toggleSlot(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    /// Swaps the two slots' meal content — assigned foods and one-off
    /// entries — (a swap so a mis-drop never destroys the target's contents).
    /// "Meal 2 at 12:30" is a property of the position, not of the food.
    @discardableResult
    func moveSlotFoods(from source: MealSlotKey, to target: MealSlotKey) -> Bool {
        guard source != target,
              coordinator.isLoaded(source.date), coordinator.isLoaded(target.date),
              coordinator.assignments[source] != nil || coordinator.assignments[target] != nil ||
              coordinator.slotEntries[source] != nil || coordinator.slotEntries[target] != nil
        else { return false }
        coordinator.snapshotCalendarState()
        withAnimation {
            let sourceFoods = coordinator.assignments[source]
            coordinator.assignments[source] = coordinator.assignments[target]
            coordinator.assignments[target] = sourceFoods
            let sourceEntries = coordinator.slotEntries[source]
            coordinator.slotEntries[source] = coordinator.slotEntries[target]
            coordinator.slotEntries[target] = sourceEntries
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
            width: slotWidth,
            height: slotHeight,
            isRegularWidth: isRegularWidth,
            isDropTargeted: dragTargetSlot == key
        )
        .onTapGesture {
            if isSelectionEnabled {
                toggleSlotSelection(for: date, index: slotIndex)
            } else if isWeekLoaded {
                // The read-only grid shows only a count, so a tap
                // opens the slot: what it holds, and a way to add to it.
                viewingSlot = key
            }
        }
        // The cell is drawn shapes and a count badge, which VoiceOver would
        // otherwise skip or read as a bare number.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide).month(.wide).day())), Meal \(slotIndex + 1)")
        .accessibilityValue(slotAccessibilityValue(count: assignedCount(for: date, index: slotIndex)))
        .accessibilityAddTraits(
            isSlotSelected(for: date, index: slotIndex) ? [.isButton, .isSelected] : .isButton
        )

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

    func slotAccessibilityValue(count: Int) -> String {
        switch count {
        case 0: "Empty"
        case 1: "1 food"
        default: "\(count) foods"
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
    /// same settle-after-acting behavior as Clear).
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

    /// Paste replaces the target slot's contents outright: an empty copied
    /// cell clears it.
    func apply(_ cell: SlotClipboardCell, to key: MealSlotKey) {
        coordinator.assignments[key] = cell.foods.isEmpty ? nil : cell.foods
        // Pasted one-off entries get fresh ids so each copy is its own entry.
        let entries = cell.entries.map { entry -> MealEntry in
            var copy = entry
            copy.id = UUID().uuidString
            return copy
        }
        coordinator.slotEntries[key] = entries.isEmpty ? nil : entries
    }

    func isSlotSelected(for date: Date, index: Int) -> Bool {
        coordinator.selectedSlots.contains(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    func isSlotCopied(for date: Date, index: Int) -> Bool {
        coordinator.copiedSlots.contains(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    /// Foods from the list plus one-off entries.
    func assignedCount(for date: Date, index: Int) -> Int {
        let key = MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)
        let foods = coordinator.assignments[key] ?? [:]
        // Counts what the slot sheet can show. An id with no food behind it
        // (one deleted outright before in-use foods were archived) would
        // otherwise leave a slot claiming a meal the sheet can't list. Until
        // the food list has loaded there is nothing to check against.
        let foodCount = viewModel.hasLoaded
            ? foods.keys.filter(viewModel.knownFoodIDs.contains).count
            : foods.count
        return foodCount + (coordinator.slotEntries[key]?.count ?? 0)
    }

    /// True once at least one selected slot actually holds something. Copy
    /// and Clear only enable when the selection has something to act on.
    var selectionHasContent: Bool {
        coordinator.selectedSlots.contains {
            !(coordinator.assignments[$0]?.isEmpty ?? true) || !(coordinator.slotEntries[$0]?.isEmpty ?? true)
        }
    }

    var healthsByID: [Int: HealthItem] {
        Dictionary(uniqueKeysWithValues: viewModel.allHealths.map { ($0.id, $0) })
    }

    /// Unique foods assigned anywhere in the visible week: standalone items
    /// (and one-off entries) on one side, combos with their ingredient
    /// lists on the other. Case-insensitive dedup, first spelling wins,
    /// alphabetical. Deliberately no quantities: this is a week summary,
    /// not a grocery list.
    var weekFoodsBreakdown: (items: [String], combos: [(name: String, ingredients: [String])]) {
        let calendar = Calendar.current
        let byID = healthsByID
        var itemsByKey: [String: String] = [:]
        var combosByKey: [String: (name: String, ingredients: [String])] = [:]
        for date in weekDates {
            let day = calendar.startOfDay(for: date)
            for index in 0..<slotCount(for: date) {
                let key = MealSlotKey(date: day, index: index)
                // One-off entries list alongside the standalone items.
                for entry in coordinator.slotEntries[key] ?? [] {
                    let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty, itemsByKey[name.lowercased()] == nil {
                        itemsByKey[name.lowercased()] = name
                    }
                }
                guard let foods = coordinator.assignments[key] else { continue }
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

    /// The week-at-a-glance sheet: everything the visible week's meals
    /// need, as items and combos in separate sections. A combo's
    /// ingredients sit behind a disclosure arrow, closed by default.
    var weekFoodsSheet: some View {
        let breakdown = weekFoodsBreakdown
        let isEmpty = breakdown.items.isEmpty && breakdown.combos.isEmpty
        return NavigationStack {
            Group {
                if isEmpty {
                    Text("No meals assigned this week.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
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
                                    if combo.ingredients.isEmpty {
                                        Text(combo.name)
                                    } else {
                                        DisclosureGroup(isExpanded: weekComboExpansion(combo.name)) {
                                            ForEach(Array(combo.ingredients.enumerated()), id: \.offset) { _, ingredient in
                                                Text(ingredient)
                                                    .font(.subheadline)
                                                    .foregroundStyle(.secondary)
                                            }
                                        } label: {
                                            Text(combo.name)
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        showingWeekFoods = false
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    func weekComboExpansion(_ name: String) -> Binding<Bool> {
        let key = name.lowercased()
        return Binding(
            get: { expandedWeekCombos.contains(key) },
            set: { open in
                if open { expandedWeekCombos.insert(key) } else { expandedWeekCombos.remove(key) }
            }
        )
    }

    /// Sums the nutrition of every food assigned to any meal slot on the given day,
    /// scaling each by its recorded quantity and applying the same net-carbs
    /// preference used throughout the rest of the app.
    func dayTotals(for date: Date) -> (calories: Int, fat: Int, protein: Int, carbs: Int) {
        let key = Calendar.current.startOfDay(for: date)
        var quantities: [Int: Double] = [:]
        var calories = 0.0, fat = 0.0, protein = 0.0, carbs = 0.0, fiber = 0.0
        for index in 0..<slotCount(for: date) {
            let slot = MealSlotKey(date: key, index: index)
            for (id, quantity) in coordinator.assignments[slot] ?? [:] {
                quantities[id, default: 0] += quantity
            }
            for entry in coordinator.slotEntries[slot] ?? [] {
                calories += entry.calories ?? 0
                fat += entry.fat ?? 0
                protein += entry.protein ?? 0
                carbs += entry.carbs ?? 0
                fiber += entry.fiber ?? 0
            }
        }
        let byID = healthsByID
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
                    coordinator.copySelectedSlots()
                }
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 16))
            }
            // Explicit dimming: the group's fixed blue foregroundStyle masks
            // the automatic disabled state.
            .foregroundStyle(selectionHasContent ? Color.blue : Color.blue.opacity(0.35))
            .disabled(!selectionHasContent)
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
            Button {
                withAnimation {
                    coordinator.clearSelectedSlots()
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 16))
            }
            .accessibilityLabel("Clear")
            .foregroundStyle(selectionHasContent ? Color.red : Color.red.opacity(0.35))
            .disabled(!selectionHasContent)
        }
        .foregroundStyle(.blue)
    }

    var undoRedoControls: some View {
        // The history belongs to the loaded window, so on a week that isn't
        // loaded an undo would change meals that are off screen.
        let canUndo = coordinator.canUndoCalendar && isWeekLoaded
        let canRedo = coordinator.canRedoCalendar && isWeekLoaded
        return HStack(spacing: 22) {
            Button {
                withAnimation { coordinator.undoCalendar() }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 16, weight: .semibold))
            }
            // Neutral tint sets undo/redo apart from the blue action
            // buttons; explicit dimming because the fixed foregroundStyle
            // masks the automatic disabled state.
            .foregroundStyle(canUndo ? Color.primary : Color.primary.opacity(0.3))
            .disabled(!canUndo)
            Button {
                withAnimation { coordinator.redoCalendar() }
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(canRedo ? Color.primary : Color.primary.opacity(0.3))
            .disabled(!canRedo)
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
                // The two icons sit close together and do opposite things,
                // so each gets a hit area wider than its glyph; the areas
                // touch, which keeps the icons where plain spacing put them.
                HStack(spacing: 0) {
                    if mealColumnCount > 1 {
                        Button {
                            // An empty column goes at once; one holding
                            // meals asks first.
                            if lastColumnMealCount > 0 {
                                confirmingColumnRemoval = true
                            } else {
                                removeSlotForAllDays()
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.red)
                                .frame(width: 38, height: headerRowHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove meal column")
                        .confirmationDialog(
                            "Remove Meal \(mealColumnCount)?",
                            isPresented: $confirmingColumnRemoval,
                            titleVisibility: .visible
                        ) {
                            Button("Remove Column", role: .destructive) {
                                removeSlotForAllDays()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            let count = lastColumnMealCount
                            Text("\(count) \(count == 1 ? "meal" : "meals") this week will be cleared.")
                        }
                    }
                    if mealColumnCount < CalendarView.maxMealColumns {
                        Button {
                            addSlotForAllDays()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(.blue)
                                .frame(width: 38, height: headerRowHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add meal column")
                    }
                }
                .frame(alignment: .leading)
                .transition(.opacity)
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: headerRowHeight, alignment: .leading)
    }

    /// Toggles the edit session. Entry/exit side effects live in the
    /// `onChange(of: coordinator.isEditingCalendar)` handler rather than
    /// here, so they run no matter who flips the session — this button, the
    /// Food tab's Cancel, or the recording auto-enter/exit.
    /// Assigns the food selection to the selected slots (routing to the Food
    /// tab first if none is picked yet).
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

    /// Basic instructions for the current mode: one line per edit-session
    /// control (each led by that control's icon), or the two ways into a
    /// week outside it.
    var calendarHelpPopover: some View {
        HelpPopover(rows: coordinator.isEditingCalendar
            ? [
                ("hand.tap", "Tap to select meal slots, \u{201C}Add Food\u{201D} to assign from food list"),
                ("hand.draw", "Hold and drag a meal to move or swap it"),
                ("doc.on.doc", "Copy"),
                ("doc.on.clipboard", "Paste"),
                ("trash", "Clear selected meals"),
            ]
            : [
                ("hand.tap", "Tap a meal slot to add or change food"),
                ("hand.tap", "Tap Edit to select multiple slots"),
            ])
    }

    /// Covers the grid while the visible week isn't loaded: a spinner during
    /// the fetch, or a way to try again once it has failed. The sync banner
    /// above gives the reason.
    @ViewBuilder
    var weekLoadingOverlay: some View {
        if !isWeekLoaded {
            if coordinator.isLoadingWindow {
                ProgressView("Loading…")
            } else {
                VStack(spacing: 12) {
                    Text("This week hasn\u{2019}t loaded")
                        .font(.headline)
                    Button("Try Again") {
                        Task { await coordinator.loadCalendarWindow(around: currentWeekStart) }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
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
