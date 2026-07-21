import SwiftUI
import UniformTypeIdentifiers

/// Drag payload for moving a slot's assigned foods within the week grid.
private struct DraggedMealSlot: Codable, Transferable {
    let key: MealSlotKey

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

struct CalendarView: View {
    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @EnvironmentObject private var viewModel: HealthViewModel
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// Measured width of the calendar tab, used to stretch the grid to fill
    /// wide screens (iPad). Zero until the first layout pass, during which
    /// the phone-tuned base sizes apply.
    @State private var availableWidth: CGFloat = 0
    @State private var currentWeekStart = CalendarView.startOfWeek(for: Date())
    @State private var showingMonthPicker = false
    /// True while edit mode was entered automatically for a Food-tab
    /// recording flow rather than by the user, so it can exit automatically
    /// when the recording completes (and cancel the recording if dismissed).
    @State private var autoEnteredEditForRecording = false
    @State private var editHour = 12
    @State private var editIsPM = false
    @State private var editMinuteIsHalfPast = false
    /// The slot currently hovered by a drag, highlighted as the drop target.
    @State private var dragTargetSlot: MealSlotKey?

    private var editTime: Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = (editHour % 12) + (editIsPM ? 12 : 0)
        components.minute = editMinuteIsHalfPast ? 30 : 0
        return calendar.date(from: components) ?? Date()
    }

    private func resetEditTimeToNow() {
        let hour24 = Calendar.current.component(.hour, from: Date())
        editIsPM = hour24 >= 12
        let hour12 = hour24 % 12
        editHour = hour12 == 0 ? 12 : hour12
    }

    private func slotCount(for date: Date) -> Int {
        coordinator.slotCounts[Calendar.current.startOfDay(for: date)] ?? 4
    }

    private func addSlotForAllDays() {
        guard mealColumnCount < CalendarView.maxMealColumns else { return }
        coordinator.snapshotCalendarState()
        for date in weekDates {
            let key = Calendar.current.startOfDay(for: date)
            coordinator.slotCounts[key, default: 4] += 1
        }
    }

    private func removeSlotForAllDays() {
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

    private func toggleSlotSelection(for date: Date, index: Int) {
        coordinator.toggleSlot(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    /// Swaps the two slots' assigned foods (a swap so a mis-drop never
    /// destroys the target's contents). Slot times deliberately stay put —
    /// "Meal 2 at 12:30" is a property of the position, not of the food.
    @discardableResult
    private func moveSlotFoods(from source: MealSlotKey, to target: MealSlotKey) -> Bool {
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

    private func slotDropDestination(_ view: some View, key: MealSlotKey) -> some View {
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
    private func slotCell(for date: Date, index slotIndex: Int) -> some View {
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
    private var isSelectionEnabled: Bool {
        coordinator.isEditingCalendar || coordinator.isActive
    }

    // MARK: Bulk selection (edit mode only)

    /// Every slot key in a meal column, skipping days whose slot count doesn't
    /// reach that column.
    private func columnSlotKeys(_ index: Int) -> [MealSlotKey] {
        weekDates.compactMap { date in
            index < slotCount(for: date)
                ? MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)
                : nil
        }
    }

    private func daySlotKeys(_ date: Date) -> [MealSlotKey] {
        let key = Calendar.current.startOfDay(for: date)
        return (0..<slotCount(for: date)).map { MealSlotKey(date: key, index: $0) }
    }

    private var allSlotKeys: [MealSlotKey] {
        weekDates.flatMap(daySlotKeys)
    }

    private func selectionState(for keys: [MealSlotKey]) -> GroupSelectionState {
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
    private func pasteClipboard() {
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
    private func apply(_ cell: SlotClipboardCell, to key: MealSlotKey) {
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

    private func isSlotSelected(for date: Date, index: Int) -> Bool {
        coordinator.selectedSlots.contains(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    private func isSlotCopied(for date: Date, index: Int) -> Bool {
        coordinator.copiedSlots.contains(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    private func assignedCount(for date: Date, index: Int) -> Int {
        coordinator.assignments[MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)]?.count ?? 0
    }

    private func assignedTime(for date: Date, index: Int) -> Date? {
        coordinator.slotTimes[MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)]
    }

    /// True once at least one selected slot actually has the focused payload
    /// (assigned food in Meals mode, a time in Times mode). Copy and Clear
    /// only enable when the selection holds something to act on.
    private var selectionHasFocusedContent: Bool {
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

    private var healthsByID: [Int: HealthItem] {
        Dictionary(uniqueKeysWithValues: viewModel.healths.map { ($0.id, $0) })
    }

    /// Sums the nutrition of every food assigned to any meal slot on the given day,
    /// scaling each by its recorded quantity and applying the same net-carbs
    /// preference used throughout the rest of the app.
    private func dayTotals(for date: Date) -> (calories: Int, fat: Int, protein: Int, carbs: Int) {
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

    private let dayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private static let maxMealColumns = 10
    private let headerRowHeight: CGFloat = 32
    private let labelColumnLeadingPadding: CGFloat = 4
    private let slotSpacing: CGFloat = 7
    private let addRemoveColumnWidth: CGFloat = 30
    private let baseSlotWidth: CGFloat = 63
    private let baseSlotHeight: CGFloat = 59

    /// Regular width (iPad, and landscape on the largest phones) gets larger
    /// fonts to match the stretched grid cells.
    private var isRegularWidth: Bool { horizontalSizeClass == .regular }

    private var labelColumnWidth: CGFloat { isRegularWidth ? 46 : 38 }

    private var summaryColumnWidth: CGFloat { isRegularWidth ? 96 : 72 }

    /// Wide screens keep a raised floor so added columns only shrink so far
    /// before the grid starts scrolling, rather than compressing all the way
    /// down to phone-sized slots.
    private var minSlotWidth: CGFloat { isRegularWidth ? 96 : baseSlotWidth }

    /// Slots stretch so the grid fills the measured width on wide screens,
    /// flooring at `minSlotWidth` — past that the grid scrolls horizontally.
    /// The divisor never drops below four: removing columns leaves open space
    /// rather than over-widening the remainder. Beyond four, slots shrink to
    /// keep fitting until they hit the floor.
    private var slotWidth: CGFloat {
        let inset = labelColumnWidth + labelColumnLeadingPadding + 12
        let available = availableWidth - inset - summaryColumnWidth
        guard available > 0 else { return baseSlotWidth }
        let columns = CGFloat(max(mealColumnCount, 4))
        return max(minSlotWidth, ((available - columns * slotSpacing) / columns).rounded(.down))
    }

    /// Height keys off the floor width rather than the live slot width, so
    /// adding columns (which narrows the slots) never changes the day-row
    /// height: a constant ~74pt on wide screens, the 59pt base on phones.
    private var slotHeight: CGFloat {
        let scale = 1 + (minSlotWidth / baseSlotWidth - 1) * 0.5
        return (baseSlotHeight * scale).rounded()
    }

    private var rowHeight: CGFloat { slotHeight + 17 }

    private var weekDates: [Date] {
        (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: currentWeekStart)! }
    }

    private var mealColumnCount: Int {
        weekDates.map(slotCount(for:)).max() ?? 4
    }

    private static func startOfWeek(for date: Date) -> Date {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day) // 1 = Sunday ... 7 = Saturday
        let daysSinceMonday = (weekday + 5) % 7
        return calendar.date(byAdding: .day, value: -daysSinceMonday, to: day)!
    }

    private func changeWeek(by weeks: Int) {
        currentWeekStart = Calendar.current.date(byAdding: .day, value: weeks * 7, to: currentWeekStart)!
    }

    private var monthLabel: String {
        let calendar = Calendar.current
        let start = currentWeekStart
        let end = calendar.date(byAdding: .day, value: 6, to: start)!
        let startMonth = calendar.component(.month, from: start)
        let endMonth = calendar.component(.month, from: end)
        let startYear = calendar.component(.year, from: start)
        let endYear = calendar.component(.year, from: end)

        let monthYear = DateFormatter()
        monthYear.dateFormat = "MMMM yyyy"
        let monthOnly = DateFormatter()
        monthOnly.dateFormat = "MMM"
        let monthYearShort = DateFormatter()
        monthYearShort.dateFormat = "MMM yyyy"

        if startMonth == endMonth && startYear == endYear {
            return monthYear.string(from: start)
        } else if startYear == endYear {
            return "\(monthOnly.string(from: start)) – \(monthYear.string(from: end))"
        } else {
            return "\(monthYearShort.string(from: start)) – \(monthYearShort.string(from: end))"
        }
    }

    /// Copy / paste / Clear, shown beside the month label while editing.
    private var editClipboardControls: some View {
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

    private var undoRedoControls: some View {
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

    /// While editing, undo/redo sits beside the month label and
    /// copy/paste/clear takes the right edge; outside edit mode the bar is
    /// just the month label.
    private var weekNavigationBar: some View {
        HStack {
            Text(monthLabel)
                .font(.headline)
            if coordinator.isEditingCalendar {
                undoRedoControls
                    .padding(.leading, 14)
                    .transition(.opacity)
                Spacer()
                editClipboardControls
                    .transition(.opacity)
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var mealHeaderRow: some View {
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

    private var editTimeBar: some View {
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
    private var editModeButton: some View {
        Button {
            withAnimation {
                coordinator.isEditingCalendar.toggle()
            }
        } label: {
            if coordinator.isEditingCalendar {
                // Nudged right so the checkmark sits centered in the white
                // space the grouped toolbar pill gives it before the
                // Meals/Times segments.
                Image(systemName: "checkmark")
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.leading, 8)
            } else {
                Text("Edit")
            }
        }
    }

    /// Meals-mode counterpart of `editTimeBar`: assigns the food selection
    /// (routing to the Food tab first if none is picked yet).
    private var addFoodBar: some View {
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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                weekNavigationBar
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
                if coordinator.isEditingCalendar {
                    switch coordinator.calendarEditFocus {
                    case .meals: addFoodBar
                    case .times: editTimeBar
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                availableWidth = width
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    editModeButton
                }
                // A separate, conditionally present toolbar item: sharing an
                // HStack with editModeButton made the system's pill
                // background reserve space for the picker around the Edit
                // button (even collapsed to zero width), and the in-HStack
                // structural removal is what animated the lingering oval.
                if coordinator.isEditingCalendar {
                    ToolbarItem(placement: .topBarLeading) {
                        Picker("Edit Focus", selection: $coordinator.calendarEditFocus) {
                            Text("Meals").tag(CalendarEditFocus.meals)
                            Text("Times").tag(CalendarEditFocus.times)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 132)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 16) {
                        Button {
                            changeWeek(by: -1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                        }
                        Button {
                            showingMonthPicker = true
                        } label: {
                            Image(systemName: "calendar")
                                .font(.system(size: 18, weight: .semibold))
                        }
                        Button {
                            changeWeek(by: 1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 17, weight: .semibold))
                        }
                    }
                }
            }
            .sheet(isPresented: $showingMonthPicker) {
                MonthWeekPickerView(initialDate: currentWeekStart) { picked in
                    currentWeekStart = CalendarView.startOfWeek(for: picked)
                }
            }
            .task {
                if viewModel.healths.isEmpty {
                    await viewModel.loadHealth()
                }
            }
            // Runs on first appear and again on every week change: fetches
            // the stored window around the visible week (a no-op while the
            // already-loaded buffer still covers it).
            .task(id: currentWeekStart) {
                await coordinator.loadCalendarWindow(around: currentWeekStart)
            }
            .onChange(of: currentWeekStart) { _, _ in
                if !coordinator.selectedSlots.isEmpty {
                    coordinator.selectedSlots.removeAll()
                }
            }
            // Entry/exit side effects for the edit session, centralized so
            // they run regardless of who toggles it (the ✓/Edit button, the
            // Food tab's Cancel, or the recording auto-enter/exit below).
            .onChange(of: coordinator.isEditingCalendar) { _, editing in
                withAnimation {
                    // A selection made in one mode shouldn't carry into the
                    // other: the two modes use it for different actions.
                    if !coordinator.selectedSlots.isEmpty {
                        coordinator.selectedSlots.removeAll()
                    }
                    // The clipboard is an edit-session tool: leaving Edit
                    // discards it along with the dashed copied markers.
                    if !editing {
                        coordinator.slotClipboard.removeAll()
                        coordinator.copiedSlots.removeAll()
                    }
                }
                if editing {
                    coordinator.calendarEditFocus = .meals
                    resetEditTimeToNow()
                } else if autoEnteredEditForRecording {
                    // Dismissing an auto-entered recording session ends the
                    // recording too — otherwise the flow would linger with
                    // no visible way to complete it.
                    autoEnteredEditForRecording = false
                    coordinator.cancel()
                }
            }
            // A recording flow arriving from the Food tab presents the same
            // Edit/Meals UI as manual editing (bottom Add Food pill instead
            // of the legacy top-bar button), and leaves it again once the
            // recording assigns or is cancelled. Manual edit sessions are
            // untouched: the flag only ever covers auto-entered ones.
            .onChange(of: coordinator.isActive) { _, isActive in
                if isActive {
                    if !coordinator.isEditingCalendar {
                        autoEnteredEditForRecording = true
                        withAnimation { coordinator.isEditingCalendar = true }
                    }
                } else if autoEnteredEditForRecording {
                    autoEnteredEditForRecording = false
                    withAnimation { coordinator.isEditingCalendar = false }
                }
            }
            // The clipboard doesn't carry across a focus switch — a meals
            // copy must never paste as times (or vice versa) — but the
            // selection does: the same slots are often the target of both a
            // meal and a time edit.
            .onChange(of: coordinator.calendarEditFocus) { _, _ in
                withAnimation {
                    coordinator.slotClipboard.removeAll()
                    coordinator.copiedSlots.removeAll()
                }
            }
        }
    }
}

private struct DayLabel: View {
    let text: String
    let date: Date
    /// Non-nil while editing: shows the row's group-selection circle beneath
    /// the day number.
    var selectionState: GroupSelectionState? = nil
    var isRegularWidth: Bool = false

    private var isToday: Bool { Calendar.current.isDateInToday(date) }

    private var dayNumber: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "d"
        return formatter.string(from: date)
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(text)
                .font(isRegularWidth ? .subheadline : .caption)
                .fontWeight(.semibold)
                .foregroundStyle(isToday ? Color.blue : .secondary)
            Text(dayNumber)
                .font(isRegularWidth ? .body : .subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(isToday ? .white : .primary)
                .frame(width: isRegularWidth ? 30 : 26, height: isRegularWidth ? 30 : 26)
                .background(isToday ? Color.blue : Color.clear)
                .clipShape(Circle())
            if let selectionState {
                GroupSelectIndicator(state: selectionState)
                    .transition(.opacity)
            }
        }
    }
}

/// The tri-state group-selection state for a column, row, or the whole week.
private enum GroupSelectionState {
    case empty, partial, full
}

/// Mirrors the slots' own circle/checkmark selection language at the group
/// level: tapping the adjacent label toggles the whole column/row/week.
private struct GroupSelectIndicator: View {
    let state: GroupSelectionState
    var size: CGFloat = 12

    /// A partial selection looks identical to no selection — the group
    /// indicator only distinguishes "everything in this group is selected"
    /// from "not everything is," not the in-between state.
    private var symbol: String {
        state == .full ? "checkmark.circle.fill" : "circle"
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size))
            .foregroundStyle(state == .full ? Color.blue : Color.secondary.opacity(0.5))
    }
}

/// Per-day macro summary shown to the left of a day's meal slots, sized to
/// fill the same vertical space as a single meal slot.
private struct DayTotalsView: View {
    let calories: Int
    let fat: Int
    let protein: Int
    let carbs: Int
    let netCarbsEnabled: Bool
    let width: CGFloat
    var height: CGFloat = 59
    var isRegularWidth: Bool = false

    private var carbLabel: String { netCarbsEnabled ? "Net Carb" : "Carb" }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(String(value))
                .font(.system(size: isRegularWidth ? 13 : 10, weight: .semibold))
            Text(label)
                .font(.system(size: isRegularWidth ? 10 : 8))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .minimumScaleFactor(0.75)
        .lineLimit(1)
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                stat(calories, "Cal")
                stat(fat, "Fat")
            }
            HStack(spacing: 2) {
                stat(protein, "Pro")
                stat(carbs, carbLabel)
            }
        }
        .frame(width: width, height: height, alignment: .center)
    }
}

private struct MealSlotView: View {
    var isSelectable: Bool = false
    var isSelected: Bool = false
    var isCopied: Bool = false
    var assignedCount: Int = 0
    var assignedTime: Date? = nil
    var width: CGFloat = 63
    var height: CGFloat = 59
    /// Larger fonts on iPad-width screens, where the cells themselves grow.
    var isRegularWidth: Bool = false
    /// True while a dragged slot hovers here, ready to drop.
    var isDropTargeted: Bool = false

    private var isAssigned: Bool { assignedCount > 0 }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(isAssigned ? Color.blue.opacity(0.12) : Color(.secondarySystemBackground))
            .frame(width: width, height: height)
            .overlay(alignment: .bottom) {
                Group {
                    if let assignedTime {
                        Text(Self.timeFormatter.string(from: assignedTime))
                            .font(.system(size: isRegularWidth ? 13 : 11, weight: .semibold))
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                            .padding(.bottom, 5)
                    }
                }
                .foregroundStyle(isAssigned ? Color.blue.opacity(0.8) : Color.secondary.opacity(0.4))
            }
            .overlay(
                // Dashed "copied, awaiting paste" marker; the solid selection
                // border takes over when the slot is also selected.
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.blue.opacity(0.6))
                    .opacity(isCopied && !isSelected ? 1 : 0)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.blue, lineWidth: 2)
                    .opacity(isSelected ? 1 : 0)
            )
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.blue, lineWidth: 2)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.blue.opacity(0.08)))
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSelectable {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: isRegularWidth ? 16 : 14))
                        .foregroundStyle(isSelected ? Color.blue : Color.secondary.opacity(0.5))
                        .background(Circle().fill(Color(.systemBackground)))
                        .offset(x: 4, y: -4)
                }
            }
            .overlay {
                if assignedCount > 1 {
                    Text("\(assignedCount)")
                        .font(.system(size: isRegularWidth ? 12 : 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Color.blue))
                }
            }
    }
}

private struct MonthWeekPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pickedDate: Date
    let onSelectWeek: (Date) -> Void

    init(initialDate: Date, onSelectWeek: @escaping (Date) -> Void) {
        _pickedDate = State(initialValue: initialDate)
        self.onSelectWeek = onSelectWeek
    }

    var body: some View {
        NavigationStack {
            VStack {
                DatePicker("", selection: $pickedDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                Spacer()
            }
            .navigationTitle("Select Week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: pickedDate) { _, newValue in
                onSelectWeek(newValue)
                dismiss()
            }
        }
    }
}

#Preview {
    CalendarView()
        .environmentObject(MealPlanningCoordinator())
        .environmentObject(HealthViewModel())
}
