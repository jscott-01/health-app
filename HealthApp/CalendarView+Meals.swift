import PhotosUI
import SwiftUI
import UIKit

// The meals grid and its edit-mode logic: slot cells, drag-and-drop,
// selection, clipboard, day totals, and the edit bars. Shared layout
// metrics and the mixed-tab chrome (weekNavigationBar, toolbar, body)
// stay in CalendarView.swift.
extension CalendarView {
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

    /// Swaps the two slots' meal content — assigned foods and one-off
    /// entries — (a swap so a mis-drop never destroys the target's contents).
    /// "Meal 2 at 12:30" is a property of the position, not of the food.
    @discardableResult
    func moveSlotFoods(from source: MealSlotKey, to target: MealSlotKey) -> Bool {
        guard source != target,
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
            } else {
                // The read-only grid shows only a count, so a tap
                // opens the slot: what it holds, and a way to add to it.
                viewingSlot = key
            }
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
        return (coordinator.assignments[key]?.count ?? 0) + (coordinator.slotEntries[key]?.count ?? 0)
    }

    /// True once at least one selected slot actually holds something. Copy
    /// and Clear only enable when the selection has something to act on.
    var selectionHasContent: Bool {
        coordinator.selectedSlots.contains {
            !(coordinator.assignments[$0]?.isEmpty ?? true) || !(coordinator.slotEntries[$0]?.isEmpty ?? true)
        }
    }

    var healthsByID: [Int: HealthItem] {
        Dictionary(uniqueKeysWithValues: viewModel.healths.map { ($0.id, $0) })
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
            Button("Clear") {
                withAnimation {
                    coordinator.clearSelectedSlots()
                }
            }
            .foregroundStyle(selectionHasContent ? Color.red : Color.red.opacity(0.35))
            .disabled(!selectionHasContent)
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

/// Lets a slot key drive `.sheet(item:)` for the slot sheet.
extension MealSlotKey: Identifiable {
    var id: MealSlotKey { self }
}

/// One meal slot, opened by tapping it in the read-only grid: see what it
/// holds, edit or remove it, and add more — from the food list, or as a
/// one-off meal described in text or shown in a photo. Edits go straight to
/// the coordinator, whose didSet hooks save them.
struct MealSlotSheet: View {
    let slot: MealSlotKey

    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @EnvironmentObject private var viewModel: HealthViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @State private var describeText = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var showingPhotoLibrary = false
    /// The sheet's own edit session: rows become selectable and the toolbar
    /// offers Remove for whatever is selected. Removals can be undone from
    /// the calendar's Edit mode, like any other slot change.
    @State private var isSelecting = false
    @State private var selectedFoods = Set<Int>()
    @State private var selectedEntries = Set<String>()

    private var selectionCount: Int { selectedFoods.count + selectedEntries.count }

    /// A picked or taken photo waiting to be sent, alone or with a note.
    @State private var attachedPhoto: Data?
    @State private var isEstimating = false
    @State private var addError: String?

    private var canSend: Bool { attachedPhoto != nil || !trimmedDescription.isEmpty }

    private var trimmedDescription: String { describeText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var foods: [(health: HealthItem, quantity: Double)] {
        let byID = Dictionary(viewModel.healths.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return (coordinator.assignments[slot] ?? [:])
            .compactMap { id, quantity in byID[id].map { (health: $0, quantity: quantity) } }
            .sorted { $0.health.title.localizedCaseInsensitiveCompare($1.health.title) == .orderedAscending }
    }

    private var entries: [MealEntry] { coordinator.slotEntries[slot] ?? [] }

    private var nutrition: Nutrition {
        var calories = 0.0, fat = 0.0, protein = 0.0, carbs = 0.0, fiber = 0.0, sugar = 0.0
        for food in foods {
            let totals = food.health.nutritionTotals
            calories += totals.calories * food.quantity
            fat += totals.fat * food.quantity
            protein += totals.protein * food.quantity
            carbs += totals.carbs * food.quantity
            fiber += totals.fiber * food.quantity
            sugar += totals.sugar * food.quantity
        }
        for entry in entries {
            calories += entry.calories ?? 0
            fat += entry.fat ?? 0
            protein += entry.protein ?? 0
            carbs += entry.carbs ?? 0
            fiber += entry.fiber ?? 0
            sugar += entry.sugar ?? 0
        }
        return Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar)
    }

    private var title: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return "\(formatter.string(from: slot.date)) · Meal \(slot.index + 1)"
    }

    var body: some View {
        NavigationStack {
            List {
                // The meal's totals lead, above what it's made of. An empty
                // slot shows them as zeros rather than a placeholder line.
                Section("Nutrition") {
                    NutritionDisplayGrid(nutrition: nutrition, netCarbsEnabled: netCarbsEnabled, filled: false)
                }

                if !foods.isEmpty || !entries.isEmpty {
                Section {
                    ForEach(foods, id: \.health.id) { food in
                        if isSelecting {
                            selectableRow(isSelected: selectedFoods.contains(food.health.id)) {
                                toggle(food.health.id, in: &selectedFoods)
                            } content: {
                                HStack {
                                    Text(food.health.title)
                                    Spacer()
                                    Text(QuantityMath.formatAsFraction(food.quantity))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            MealSlotFoodRow(title: food.health.title, quantity: food.quantity) { quantity in
                                updateFoods { $0[food.health.id] = quantity }
                            } onBeginEditing: {
                                coordinator.snapshotCalendarState()
                            }
                        }
                    }
                    .onDelete { offsets in
                        removeFoods(offsets.map { foods[$0].health.id })
                    }
                    ForEach(entries) { entry in
                        if isSelecting {
                            selectableRow(isSelected: selectedEntries.contains(entry.id)) {
                                toggle(entry.id, in: &selectedEntries)
                            } content: {
                                entryLabel(entry)
                            }
                        } else {
                            NavigationLink {
                                MealEntryForm(existing: entry) { saveEntry($0) }
                            } label: {
                                entryLabel(entry)
                            }
                        }
                    }
                    .onDelete { offsets in
                        removeEntries(Set(offsets.map { entries[$0].id }))
                    }
                }
                }

                Section {
                    // Hands over to the Food tab's own selection view (search,
                    // filters, per-food quantities) with this slot as the target.
                    Button {
                        dismiss()
                        coordinator.beginRecording(for: slot)
                    } label: {
                        Label("From Food List", systemImage: "fork.knife")
                            .foregroundStyle(.primary)
                    }
                } header: {
                    Text("Add")
                }
                .listSectionSpacing(.compact)
                .disabled(isEstimating)

                // The three ways to add each get their own pill. The photo
                // pill holds two buttons; borderless style keeps each half
                // its own tap target instead of the row firing both. A photo
                // attaches to the describe pill below rather than sending,
                // so a note can go with it whichever is entered first.
                Section {
                    HStack(spacing: 0) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button {
                                showingCamera = true
                            } label: {
                                Label("Take Photo", systemImage: "camera")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            Divider()
                                .padding(.trailing, 14)
                        }
                        Button {
                            showingPhotoLibrary = true
                        } label: {
                            Label("Choose Photo", systemImage: "photo")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.borderless)
                }
                .listSectionSpacing(.compact)
                .disabled(isEstimating)

                Section {
                    if let attachedPhoto {
                        HStack(spacing: 10) {
                            if let image = UIImage(data: attachedPhoto) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 36, height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            Text("Photo attached")
                            Spacer()
                            Button {
                                self.attachedPhoto = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove photo")
                        }
                    }
                    HStack {
                        Label {
                            TextField(attachedPhoto == nil ? "Describe a food" : "Description (optional)", text: $describeText)
                                .autocorrectionDisabled()
                                .submitLabel(.send)
                                .onSubmit { send() }
                        } icon: {
                            Image(systemName: "text.cursor")
                        }
                        if isEstimating {
                            ProgressView()
                        } else if canSend {
                            Button {
                                send()
                            } label: {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Estimate and add")
                        }
                    }
                } footer: {
                    if let addError {
                        Text(addError)
                            .foregroundStyle(.red)
                    } else {
                        Text(attachedPhoto == nil
                            ? "A photo, a description, or both are named and their nutrition estimated by AI. Tap the result afterwards to adjust it."
                            : "Tap the arrow to estimate from the photo. A description is optional, e.g. \u{201C}half the plate\u{201D}.")
                    }
                }
                .listSectionSpacing(.compact)
                .disabled(isEstimating)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Edit makes the rows selectable for Remove; swipe-to-remove
                // alone gives no visible hint that foods can be taken out.
                ToolbarItem(placement: .topBarLeading) {
                    // A hand-rolled EditButton that ends with a checkmark (the
                    // system's standard confirm look: white on a blue circle),
                    // so the sheet never shows two "Done"s side by side.
                    if isSelecting {
                        Button {
                            endSelecting()
                        } label: {
                            Image(systemName: "checkmark")
                                .accessibilityLabel("Finish editing")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                    } else if !foods.isEmpty || !entries.isEmpty {
                        Button("Edit") {
                            withAnimation { isSelecting = true }
                        }
                        .fontWeight(.regular)
                    }
                }
                // While editing, Remove takes Done's place; the checkmark
                // ends the session and brings Done back. (A plain trailing
                // item rather than .confirmationAction, which renders bold.)
                ToolbarItem(placement: .topBarTrailing) {
                    if isSelecting {
                        Button(role: .destructive) {
                            removeSelected()
                        } label: {
                            Text(selectionCount == 0 ? "Delete" : "Delete (\(selectionCount))")
                        }
                        .disabled(selectionCount == 0)
                    } else {
                        Button("Done") { dismiss() }
                            .fontWeight(.regular)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .photosPicker(isPresented: $showingPhotoLibrary, selection: $selectedPhoto, matching: .images)
        .fullScreenCover(isPresented: $showingCamera) {
            CameraCaptureView { data in
                attach(compressedJPEG(from: data))
            }
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            selectedPhoto = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    addError = "Couldn't load that photo."
                    return
                }
                attach(compressedJPEG(from: data))
            }
        }
    }

    private func entryLabel(_ entry: MealEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.name)
            if let summary = entry.nutrition.summary(netCarbsEnabled: netCarbsEnabled) {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// A row in the edit session: a selection circle, and the whole row
    /// toggles it.
    private func selectableRow<Content: View>(
        isSelected: Bool,
        toggle: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? Color.blue : Color.secondary.opacity(0.5))
            content()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggle<ID: Hashable>(_ id: ID, in selection: inout Set<ID>) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    /// Removes everything selected as one change (one step of the
    /// calendar's undo), then ends the edit session.
    private func removeSelected() {
        guard selectionCount > 0 else { return }
        coordinator.snapshotCalendarState()
        withAnimation {
            updateFoods { assigned in selectedFoods.forEach { assigned[$0] = nil } }
            updateEntries { $0.removeAll { selectedEntries.contains($0.id) } }
        }
        endSelecting()
    }

    private func removeFoods(_ ids: [Int]) {
        coordinator.snapshotCalendarState()
        updateFoods { assigned in ids.forEach { assigned[$0] = nil } }
    }

    private func removeEntries(_ ids: Set<String>) {
        coordinator.snapshotCalendarState()
        updateEntries { $0.removeAll { ids.contains($0.id) } }
    }

    private func endSelecting() {
        withAnimation { isSelecting = false }
        selectedFoods.removeAll()
        selectedEntries.removeAll()
    }

    private func attach(_ photo: Data) {
        attachedPhoto = photo
        addError = nil
    }

    private func send() {
        guard canSend, !isEstimating else { return }
        Task { await estimateAndAdd() }
    }

    /// Estimates a one-off entry from the attached photo and/or whatever is
    /// typed in the describe field, and adds it to the slot. If the estimate
    /// fails, a text-only description is still logged by name so it isn't
    /// lost; with a photo attached everything stays put for another try.
    private func estimateAndAdd() async {
        let description = trimmedDescription
        let photo = attachedPhoto
        guard photo != nil || !description.isEmpty, !isEstimating else { return }
        isEstimating = true
        addError = nil
        defer { isEstimating = false }
        do {
            let result = try await APIService.estimateMeal(MealEstimateRequest(
                description: description,
                imageBase64: photo?.base64EncodedString(),
                imageMediaType: photo == nil ? nil : "image/jpeg"
            ))
            let name = result.name.isEmpty ? (description.isEmpty ? "Meal" : description) : result.name
            saveEntry(MealEntry(
                name: name, calories: result.calories, fat: result.fat, protein: result.protein,
                carbs: result.carbs, fiber: result.fiber, sugar: result.sugar
            ))
            describeText = ""
            attachedPhoto = nil
        } catch {
            if photo != nil || description.isEmpty {
                addError = "\(error.localizedDescription) Tap the arrow to try again."
            } else {
                saveEntry(MealEntry(name: description))
                describeText = ""
                addError = "Added without nutrition — the estimate failed. Tap it to fill it in."
            }
        }
    }

    /// Applies a change to this slot's foods. An emptied slot is removed
    /// outright, matching how the grid and the server treat empty slots.
    private func updateFoods(_ change: (inout [Int: Double]) -> Void) {
        var assigned = coordinator.assignments[slot] ?? [:]
        change(&assigned)
        coordinator.assignments[slot] = assigned.isEmpty ? nil : assigned
    }

    private func updateEntries(_ change: (inout [MealEntry]) -> Void) {
        var list = coordinator.slotEntries[slot] ?? []
        change(&list)
        coordinator.slotEntries[slot] = list.isEmpty ? nil : list
    }

    /// Adds a new one-off entry, or replaces the one with the same id.
    private func saveEntry(_ entry: MealEntry) {
        coordinator.snapshotCalendarState()
        updateEntries { list in
            if let index = list.firstIndex(where: { $0.id == entry.id }) {
                list[index] = entry
            } else {
                list.append(entry)
            }
        }
    }
}

/// A food in the slot sheet with an editable quantity. Accepts the same
/// input as the Food tab's quantity field: numbers and simple fractions.
private struct MealSlotFoodRow: View {
    let title: String
    let quantity: Double
    let onChange: (Double) -> Void
    let onBeginEditing: () -> Void

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(title: String, quantity: Double, onChange: @escaping (Double) -> Void, onBeginEditing: @escaping () -> Void) {
        self.title = title
        self.quantity = quantity
        self.onChange = onChange
        self.onBeginEditing = onBeginEditing
        _text = State(initialValue: Self.fieldText(quantity))
    }

    /// Text that `QuantityMath.parse` reads back to the same value: whole
    /// numbers, pure fractions ("1/3"), or a short decimal — never the
    /// mixed-number form ("1 1/2"), which it can't parse.
    private static func fieldText(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        let fraction = QuantityMath.formatAsFraction(value)
        if !fraction.contains(" ") { return fraction }
        return String(format: "%g", (value * 100).rounded() / 100)
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            // A tinted pill like the food detail's Servings field, so it
            // reads as an editable amount (a bare "×" looked like a remove
            // button).
            TextField("1", text: $text)
                .fontWeight(.semibold)
                .foregroundStyle(.blue)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.center)
                .frame(width: 44)
                .padding(.vertical, 4)
                .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .focused($isFocused)
        }
        .onChange(of: text) { _, new in
            let filtered = new.filter { $0.isNumber || $0 == "." || $0 == "/" }
            if filtered != new {
                text = filtered
                return
            }
            guard isFocused, !filtered.isEmpty else { return }
            let parsed = QuantityMath.parse(filtered)
            if parsed > 0 { onChange(parsed) }
        }
        .onChange(of: isFocused) { _, focused in
            if focused {
                onBeginEditing()
            } else {
                // Settle on the stored value, clearing an empty or partial entry.
                text = Self.fieldText(quantity)
            }
        }
    }
}

/// Edits a one-off entry's name and nutrition, which live on the slot only.
/// To re-estimate with AI instead, remove the entry and add it again.
private struct MealEntryForm: View {
    let existingID: String
    let onSave: (MealEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var macros: NutritionDraft

    init(existing: MealEntry, onSave: @escaping (MealEntry) -> Void) {
        existingID = existing.id
        self.onSave = onSave
        _name = State(initialValue: existing.name)
        _macros = State(initialValue: NutritionDraft(existing.nutrition))
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
            }
            Section("Nutrition") {
                NutritionFieldGrid(values: $macros)
            }
        }
        .navigationTitle("Edit Food")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(trimmedName.isEmpty)
            }
        }
    }

    private func save() {
        let nutrition = macros.nutrition
        var entry = MealEntry(
            name: trimmedName,
            calories: nutrition.calories,
            fat: nutrition.fat,
            protein: nutrition.protein,
            carbs: nutrition.carbs,
            fiber: nutrition.fiber,
            sugar: nutrition.sugar
        )
        entry.id = existingID
        onSave(entry)
        dismiss()
    }
}
