import SwiftUI

struct CalendarView: View {
    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @State private var slotCounts: [Date: Int] = [:]
    @State private var currentWeekStart = CalendarView.startOfWeek(for: Date())
    @State private var showingMonthPicker = false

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

    private let dayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private let rowHeight: CGFloat = 76
    private let headerRowHeight: CGFloat = 32
    private let labelColumnWidth: CGFloat = 56
    private let slotWidth: CGFloat = 63
    private let slotSpacing: CGFloat = 7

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
            if !coordinator.isActive {
                Button {
                    addSlotForAllDays()
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
                .frame(width: slotWidth, alignment: .leading)
            } else if mealColumnCount > 1 {
                Button {
                    removeSlotForAllDays()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .frame(width: slotWidth, alignment: .leading)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: headerRowHeight, alignment: .leading)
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
                        .frame(width: labelColumnWidth)
                        .background(Color(.systemBackground))
                        .zIndex(1)

                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 0) {
                                mealHeaderRow
                                ForEach(0..<7, id: \.self) { index in
                                    HStack(spacing: slotSpacing) {
                                        ForEach(0..<slotCount(for: weekDates[index]), id: \.self) { slotIndex in
                                            MealSlotView(
                                                isSelectable: coordinator.isActive,
                                                isSelected: isSlotSelected(for: weekDates[index], index: slotIndex),
                                                assignedCount: assignedCount(for: weekDates[index], index: slotIndex)
                                            )
                                            .onTapGesture {
                                                if coordinator.isActive {
                                                    toggleSlotSelection(for: weekDates[index], index: slotIndex)
                                                }
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: rowHeight)
                                    if index < 6 { Divider() }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(coordinator.isActive ? "Cancel" : "Edit") {
                        withAnimation {
                            if coordinator.isActive {
                                coordinator.cancel()
                            } else {
                                coordinator.begin()
                            }
                        }
                    }
                }
                if coordinator.isActive {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add Food") {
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

private struct MealSlotView: View {
    var isSelectable: Bool = false
    var isSelected: Bool = false
    var assignedCount: Int = 0

    private var isAssigned: Bool { assignedCount > 0 }

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(isAssigned ? Color.blue.opacity(0.12) : Color(.secondarySystemBackground))
            .frame(width: 63, height: 59)
            .overlay(
                Image(systemName: "fork.knife")
                    .font(.system(size: 11))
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
                } else if assignedCount > 1 {
                    Text("\(assignedCount)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Color.blue))
                        .offset(x: 4, y: -4)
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
}
