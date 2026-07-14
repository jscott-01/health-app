import SwiftUI

struct CalendarView: View {
    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @EnvironmentObject private var viewModel: HealthViewModel
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @State private var slotCounts: [Date: Int] = [:]
    @State private var currentWeekStart = CalendarView.startOfWeek(for: Date())
    @State private var showingMonthPicker = false
    @State private var isEditingColumns = false
    @State private var editHour = 12
    @State private var editIsPM = false
    @State private var editMinuteIsHalfPast = false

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
        slotCounts[Calendar.current.startOfDay(for: date)] ?? 4
    }

    private func addSlotForAllDays() {
        for date in weekDates {
            let key = Calendar.current.startOfDay(for: date)
            slotCounts[key, default: 4] += 1
        }
    }

    private func removeSlotForAllDays() {
        guard mealColumnCount > 1 else { return }
        let removedIndex = mealColumnCount - 1
        for date in weekDates {
            let key = Calendar.current.startOfDay(for: date)
            slotCounts[key, default: 4] -= 1
            coordinator.selectedSlots.remove(MealSlotKey(date: key, index: removedIndex))
            coordinator.assignments.removeValue(forKey: MealSlotKey(date: key, index: removedIndex))
        }
    }

    private func toggleSlotSelection(for date: Date, index: Int) {
        coordinator.toggleSlot(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    private func isSlotSelected(for date: Date, index: Int) -> Bool {
        coordinator.selectedSlots.contains(MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index))
    }

    private func assignedCount(for date: Date, index: Int) -> Int {
        coordinator.assignments[MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)]?.count ?? 0
    }

    private func assignedTime(for date: Date, index: Int) -> Date? {
        coordinator.slotTimes[MealSlotKey(date: Calendar.current.startOfDay(for: date), index: index)]
    }

    /// True once at least one selected slot actually has food or a time assigned to it,
    /// so the Clear button only enables when there's something to clear.
    private var hasClearableSelection: Bool {
        coordinator.selectedSlots.contains {
            !(coordinator.assignments[$0]?.isEmpty ?? true) || coordinator.slotTimes[$0] != nil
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
    private let rowHeight: CGFloat = 76
    private let headerRowHeight: CGFloat = 32
    private let labelColumnWidth: CGFloat = 38
    private let labelColumnLeadingPadding: CGFloat = 4
    private let slotWidth: CGFloat = 63
    private let slotSpacing: CGFloat = 7
    private let summaryColumnWidth: CGFloat = 72
    private let addRemoveColumnWidth: CGFloat = 30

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

    private var weekNavigationBar: some View {
        HStack {
            Text(monthLabel)
                .font(.headline)
            Spacer()
            HStack(spacing: 22) {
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
            .foregroundStyle(.blue)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var mealHeaderRow: some View {
        HStack(spacing: slotSpacing) {
            Text("Nutrition")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
                .frame(width: summaryColumnWidth, alignment: .center)
            ForEach(0..<mealColumnCount, id: \.self) { index in
                Text("Meal \(index + 1)")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                    .frame(width: slotWidth)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color.gray.opacity(0.25))
                            .frame(width: 1, height: 16)
                            .offset(x: -slotSpacing / 2 - 0.5)
                    }
            }
            if !isEditingColumns {
                Button {
                    addSlotForAllDays()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
                .frame(width: addRemoveColumnWidth, alignment: .leading)
            } else if mealColumnCount > 1 {
                Button {
                    removeSlotForAllDays()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .frame(width: addRemoveColumnWidth, alignment: .leading)
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: headerRowHeight, alignment: .leading)
    }

    private var editTimeBar: some View {
        HStack(spacing: 12) {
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
            .frame(width: 100)

            Picker("AM/PM", selection: $editIsPM) {
                Text("AM").tag(false)
                Text("PM").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 90)

            Spacer()
            Button("Add") {
                withAnimation {
                    coordinator.assignTime(editTime, to: coordinator.selectedSlots)
                }
            }
            .fontWeight(.semibold)
            .disabled(coordinator.selectedSlots.isEmpty)
        }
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
                            Color.clear.frame(width: labelColumnWidth, height: headerRowHeight)
                            ForEach(0..<7, id: \.self) { index in
                                DayLabel(text: dayLabels[index], date: weekDates[index])
                                    .frame(width: labelColumnWidth, height: rowHeight)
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
                                            width: summaryColumnWidth
                                        )
                                        ForEach(0..<slotCount(for: weekDates[index]), id: \.self) { slotIndex in
                                            MealSlotView(
                                                isSelectable: true,
                                                isSelected: isSlotSelected(for: weekDates[index], index: slotIndex),
                                                assignedCount: assignedCount(for: weekDates[index], index: slotIndex),
                                                assignedTime: assignedTime(for: weekDates[index], index: slotIndex)
                                            )
                                            .onTapGesture {
                                                toggleSlotSelection(for: weekDates[index], index: slotIndex)
                                            }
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
                if isEditingColumns {
                    editTimeBar
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isEditingColumns ? "Done" : "Edit") {
                        let turningOn = !isEditingColumns
                        withAnimation {
                            isEditingColumns.toggle()
                        }
                        if turningOn {
                            resetEditTimeToNow()
                        }
                    }
                }
                if isEditingColumns {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear") {
                            withAnimation {
                                coordinator.clearSelectedSlots()
                            }
                        }
                        .foregroundStyle(hasClearableSelection ? Color.red : Color.red.opacity(0.35))
                        .disabled(!hasClearableSelection)
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add Food") {
                            coordinator.begin()
                            coordinator.attemptAssign()
                        }
                        .disabled(coordinator.selectedSlots.isEmpty)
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
            .onChange(of: currentWeekStart) { _, _ in
                if !coordinator.selectedSlots.isEmpty {
                    coordinator.selectedSlots.removeAll()
                }
            }
        }
    }
}

private struct DayLabel: View {
    let text: String
    let date: Date

    private var isToday: Bool { Calendar.current.isDateInToday(date) }

    private var dayNumber: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "d"
        return formatter.string(from: date)
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(text)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(isToday ? Color.blue : .secondary)
            Text(dayNumber)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(isToday ? .white : .primary)
                .frame(width: 26, height: 26)
                .background(isToday ? Color.blue : Color.clear)
                .clipShape(Circle())
        }
    }
}

/// Per-day macro summary shown to the left of a day's meal slots, sized to fit
/// the same vertical space as a single meal slot (MealSlotView's 59pt height).
private struct DayTotalsView: View {
    let calories: Int
    let fat: Int
    let protein: Int
    let carbs: Int
    let netCarbsEnabled: Bool
    let width: CGFloat

    private var carbLabel: String { netCarbsEnabled ? "Net Carb" : "Carb" }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(String(value))
                .font(.system(size: 10, weight: .semibold))
            Text(label)
                .font(.system(size: 8))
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
        .frame(width: width, height: 59, alignment: .center)
    }
}

private struct MealSlotView: View {
    var isSelectable: Bool = false
    var isSelected: Bool = false
    var assignedCount: Int = 0
    var assignedTime: Date? = nil

    private var isAssigned: Bool { assignedCount > 0 }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(isAssigned ? Color.blue.opacity(0.12) : Color(.secondarySystemBackground))
            .frame(width: 63, height: 59)
            .overlay(
                Group {
                    if let assignedTime {
                        Text(Self.timeFormatter.string(from: assignedTime))
                            .font(.system(size: 11, weight: .semibold))
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(isAssigned ? Color.blue.opacity(0.8) : Color.secondary.opacity(0.4))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.blue, lineWidth: 2)
                    .opacity(isSelected ? 1 : 0)
            )
            .overlay(alignment: .topTrailing) {
                if isSelectable {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? Color.blue : Color.secondary.opacity(0.5))
                        .background(Circle().fill(Color(.systemBackground)))
                        .offset(x: 4, y: -4)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if assignedCount > 1 {
                    Text("\(assignedCount)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Color.blue))
                        .offset(x: 4, y: 4)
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
