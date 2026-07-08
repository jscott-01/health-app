import SwiftUI

struct CalendarView: View {
    @State private var slotCounts: [Date: Int] = [:]
    @State private var currentWeekStart = CalendarView.startOfWeek(for: Date())
    @State private var showingMonthPicker = false

    private func slotCount(for date: Date) -> Int {
        slotCounts[Calendar.current.startOfDay(for: date)] ?? 4
    }

    private func addSlot(for date: Date) {
        let key = Calendar.current.startOfDay(for: date)
        slotCounts[key, default: 4] += 1
    }

    private let dayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private let rowHeight: CGFloat = 100
    private let labelColumnWidth: CGFloat = 56

    private var weekDates: [Date] {
        (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: currentWeekStart)! }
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
        .padding(.vertical, 10)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                weekNavigationBar
                Divider()
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { index in
                            DayLabel(text: dayLabels[index], date: weekDates[index])
                                .frame(width: labelColumnWidth, height: rowHeight)
                            if index < 6 { Divider() }
                        }
                    }
                    .frame(width: labelColumnWidth)
                    .background(Color(.systemBackground))
                    .zIndex(1)

                    Divider()

                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(0..<7, id: \.self) { index in
                                HStack(spacing: 7) {
                                    ForEach(0..<slotCount(for: weekDates[index]), id: \.self) { slotIndex in
                                        MealSlotView()
                                    }
                                    AddSlotButton {
                                        addSlot(for: weekDates[index])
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
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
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
    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color(.secondarySystemBackground))
            .frame(width: 63, height: 59)
            .overlay(
                Image(systemName: "fork.knife")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary.opacity(0.4))
            )
    }
}

private struct AddSlotButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.blue.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                .frame(width: 42, height: 59)
                .overlay(
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.blue.opacity(0.7))
                )
        }
        .buttonStyle(.plain)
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
}
