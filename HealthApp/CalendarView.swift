import SwiftUI
import UniformTypeIdentifiers

/// Drag payload for moving a slot's assigned foods within the week grid.
struct DraggedMealSlot: Codable, Transferable {
    let key: MealSlotKey

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// Top-level calendar content switch: the meal-planning grid, or the
/// habits grid.
private enum CalendarTab {
    case meals, habits
}

struct CalendarView: View {
    @EnvironmentObject var coordinator: MealPlanningCoordinator
    @EnvironmentObject var viewModel: HealthViewModel
    @AppStorage("netCarbsEnabled") var netCarbsEnabled = true
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// Measured width of the calendar tab, used to stretch the grid to fill
    /// wide screens (iPad). Zero until the first layout pass, during which
    /// the phone-tuned base sizes apply.
    @State var availableWidth: CGFloat = 0
    @State var currentWeekStart = CalendarView.startOfWeek(for: Date())
    @State var showingMonthPicker = false
    /// The week-at-a-glance foods sheet (unique names, no quantities).
    @State var showingWeekFoods = false
    /// Week-foods display: false = items and combos in separate sections
    /// (combos show their ingredients), true = one flat combined list.
    @State var weekFoodsCombined = false
    @State private var calendarTab: CalendarTab = .meals
    /// Collapsed categories showing their day-notes face instead of the
    /// checkbox/summary one, toggled by the icon below each collapsed
    /// column. View state only — not persisted, unlike collapse itself.
    @State var collapsedNotesGroups: Set<UUID> = []
    /// All persistent habit data plus edit-session selection/clipboard/undo
    /// state, with didSet-driven backend sync — see HabitsCoordinator. The
    /// view keeps only UI state below.
    @StateObject var habits = HabitsCoordinator()
    /// The note the bottom editor bar is editing (normal view only); the
    /// grid cells themselves are read-only previews.
    @State var habitNoteEditTarget: HabitNoteKey?
    @FocusState var noteBarFocused: Bool
    /// Drop-target highlights for the normal-view reorder drags, the habits
    /// counterpart of `dragTargetSlot`.
    @State var dragTargetHabitCategory: UUID?
    @State var dragTargetHabitColumn: DraggedHabitColumn?
    /// True while the Habits tab's edit session (adding/removing categories
    /// and subcategory columns) is active.
    @State var isEditingHabits = false
    /// Which sub-mode the edit session is in; every session opens in Layout.
    @State var habitsEditMode: HabitsEditMode = .layout
    /// Working copies edited in the Schedule sub-mode (7 texts per
    /// category), seeded from the saved schedules on entry and committed
    /// per category via its Set button.
    @State var scheduleDrafts: [UUID: [String]] = [:]
    /// The category awaiting a new column name via the add-column alert.
    @State var addingSubcategoryToGroup: UUID?
    @State var newSubcategoryName = ""
    @State var showingAddCategory = false
    @State var newCategoryName = ""
    /// The category queued behind the remove-confirmation alert, and the
    /// all-time row counts its deletion would affect (fetched just before
    /// the alert shows; nil when the fetch failed, falling back to the
    /// generic warning).
    @State var categoryPendingRemoval: UUID?
    @State var categoryRemovalStats: HabitCategoryStatsDTO?
    /// Column counterpart — set only when the column has stored checks (or
    /// the stats fetch failed); empty columns delete without asking. nil
    /// count means the fetch failed, falling back to the generic warning.
    @State var columnPendingRemoval: (groupID: UUID, columnID: UUID)?
    @State var columnRemovalChecks: Int?
    /// A just-added category the horizontal scroll should slide over to —
    /// otherwise a new category can land offscreen with no visible effect.
    @State var pendingCategoryScroll: String?
    /// The category whose color-swatch popover is open (Layout mode's
    /// header dot).
    @State var colorPickingCategory: UUID?
    /// Rename-in-place: tapping a title while editing opens an alert
    /// prefilled with the current name.
    @State var renamingCategory: UUID?
    @State var renamingSubcategory: (groupID: UUID, columnID: UUID)?
    @State var renameText = ""
    /// Message for the duplicate-name warning alert, shown when an add or
    /// rename collides with an existing category/column name.
    @State var duplicateNameWarning: String?
    /// True while edit mode was entered automatically for a Food-tab
    /// recording flow rather than by the user, so it can exit automatically
    /// when the recording completes (and cancel the recording if dismissed).
    @State var autoEnteredEditForRecording = false
    @State var editHour = 12
    @State var editIsPM = false
    @State var editMinuteIsHalfPast = false
    /// The slot currently hovered by a drag, highlighted as the drop target.
    @State var dragTargetSlot: MealSlotKey?

    let dayLabels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let maxMealColumns = 10
    let headerRowHeight: CGFloat = 32
    let labelColumnLeadingPadding: CGFloat = 4
    let slotSpacing: CGFloat = 7
    let addRemoveColumnWidth: CGFloat = 30
    private let baseSlotWidth: CGFloat = 63
    private let baseSlotHeight: CGFloat = 59

    /// Regular width (iPad, and landscape on the largest phones) gets larger
    /// fonts to match the stretched grid cells.
    var isRegularWidth: Bool { horizontalSizeClass == .regular }

    var labelColumnWidth: CGFloat { isRegularWidth ? 46 : 38 }

    var summaryColumnWidth: CGFloat { isRegularWidth ? 96 : 72 }

    /// Wide screens keep a raised floor so added columns only shrink so far
    /// before the grid starts scrolling, rather than compressing all the way
    /// down to phone-sized slots.
    var minSlotWidth: CGFloat { isRegularWidth ? 96 : baseSlotWidth }

    /// Slots stretch so the grid fills the measured width on wide screens,
    /// flooring at `minSlotWidth` — past that the grid scrolls horizontally.
    /// The divisor never drops below four: removing columns leaves open space
    /// rather than over-widening the remainder. Beyond four, slots shrink to
    /// keep fitting until they hit the floor.
    var slotWidth: CGFloat {
        let inset = labelColumnWidth + labelColumnLeadingPadding + 12
        let available = availableWidth - inset - summaryColumnWidth
        guard available > 0 else { return baseSlotWidth }
        let columns = CGFloat(max(mealColumnCount, 4))
        return max(minSlotWidth, ((available - columns * slotSpacing) / columns).rounded(.down))
    }

    /// Height keys off the floor width rather than the live slot width, so
    /// adding columns (which narrows the slots) never changes the day-row
    /// height: a constant ~74pt on wide screens, the 59pt base on phones.
    var slotHeight: CGFloat {
        let scale = 1 + (minSlotWidth / baseSlotWidth - 1) * 0.5
        return (baseSlotHeight * scale).rounded()
    }

    var rowHeight: CGFloat { slotHeight + 17 }

    var weekDates: [Date] {
        (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: currentWeekStart)! }
    }

    var mealColumnCount: Int {
        weekDates.map(slotCount(for:)).max() ?? 4
    }

    static func startOfWeek(for date: Date) -> Date {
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
            return "\(monthOnly.string(from: start)) – \(monthYearShort.string(from: end))"
        } else {
            return "\(monthYearShort.string(from: start)) – \(monthYearShort.string(from: end))"
        }
    }

    /// Compact sync-failure banner under the week bar. Failures used to
    /// be console-only, which made "my cleared meals came back"
    /// impossible to diagnose. Stays until the next successful save/load
    /// clears it, or the user dismisses it.
    private func syncErrorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                coordinator.syncError = nil
                habits.syncError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.1))
        .transition(.opacity)
    }

    /// While editing, undo/redo sits beside the month label and
    /// copy/paste/clear takes the right edge; outside edit mode the right
    /// edge holds the Meals/Habits toggle.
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
                if isEditingHabits {
                    habitsUndoRedoControls
                        .padding(.leading, 14)
                        .transition(.opacity)
                }
                if calendarTab == .meals {
                    // Week-at-a-glance foods list, beside the month it
                    // summarizes.
                    Button {
                        showingWeekFoods = true
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.leading, 14)
                    .transition(.opacity)
                }
                Spacer()
                // While habits editing the Meals/Habits toggle hides,
                // mirroring how the meals edit session owns the bar. The
                // right edge holds each sub-mode's primary control: Cells
                // gets the clipboard, Layout the add-category button (kept
                // out of the grid so it doesn't sit at the end of the
                // horizontal scroll).
                if isEditingHabits {
                    if habitsEditMode == .cells {
                        habitsClipboardControls
                            .transition(.opacity)
                    } else if habitsEditMode == .layout && habitGroups.count < CalendarView.maxHabitCategories {
                        Button {
                            showingAddCategory = true
                        } label: {
                            HStack(spacing: 4) {
                                Text("Category")
                                    .font(isRegularWidth ? .body : .subheadline)
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 17))
                            }
                            .foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                        .transition(.opacity)
                    }
                } else {
                    Picker("Calendar Content", selection: $calendarTab) {
                        Text("Meals").tag(CalendarTab.meals)
                        Text("Habits").tag(CalendarTab.habits)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 148)
                    .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Plan mode hides the whole month row: the template is
                // week-generic, so month/year and week navigation don't
                // apply, and the reclaimed height helps the editor bar.
                // Undo/redo moves to the top-right toolbar slot instead.
                if !isScheduleHabitsMode {
                    weekNavigationBar
                } else {
                    // Breathing room the hidden month row used to provide,
                    // so the headers don't press against the toolbar.
                    Color.clear
                        .frame(height: 16)
                }
                if let syncError = coordinator.syncError ?? habits.syncError {
                    syncErrorBanner(syncError)
                }
                switch calendarTab {
                case .meals:
                    mealsGrid
                case .habits:
                    habitsGrid
                }
                if coordinator.isEditingCalendar {
                    switch coordinator.calendarEditFocus {
                    case .meals: addFoodBar
                    case .times: editTimeBar
                    }
                }
                if calendarTab == .habits, habitNoteEditTarget != nil,
                   !isEditingHabits || isScheduleHabitsMode {
                    habitNoteEditBar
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
                    switch calendarTab {
                    case .meals:
                        // Same combined-pill arrangement as the habits case
                        // below. Branching the whole item's content (instead
                        // of collapsing a picker inside a shared HStack)
                        // avoids the lingering-oval artifact that once
                        // forced these into separate toolbar items.
                        if coordinator.isEditingCalendar {
                            HStack(spacing: 12) {
                                Button {
                                    withAnimation { coordinator.isEditingCalendar.toggle() }
                                } label: {
                                    // Nudged right so the checkmark doesn't
                                    // crowd the shared pill's leading edge.
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .semibold))
                                        .padding(.leading, 8)
                                }
                                Picker("Edit Focus", selection: $coordinator.calendarEditFocus) {
                                    Text("Meals").tag(CalendarEditFocus.meals)
                                    Text("Times").tag(CalendarEditFocus.times)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 132)
                            }
                        } else {
                            Button {
                                withAnimation { coordinator.isEditingCalendar.toggle() }
                            } label: {
                                Text("Edit")
                            }
                        }
                    case .habits:
                        // While editing, the ✓ and the sub-mode picker share
                        // one toolbar item — and so one glass pill — because
                        // separate items get a system-controlled gap that
                        // can't be tightened.
                        if isEditingHabits {
                            HStack(spacing: 12) {
                                Button {
                                    withAnimation { isEditingHabits.toggle() }
                                } label: {
                                    // Same leading nudge as the meals case.
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .semibold))
                                        .padding(.leading, 8)
                                }
                                // "Grid" over "Layout": segments size to
                                // the widest label, so the shortest honest
                                // word keeps the control narrow enough for
                                // compact bars (the SE shoves the trailing
                                // week-nav buttons into a non-functional
                                // overflow when this group runs wide).
                                Picker("Habits Edit Mode", selection: $habitsEditMode) {
                                    Text("Cells").tag(HabitsEditMode.cells)
                                    Text("Grid").tag(HabitsEditMode.layout)
                                    Text("Plan").tag(HabitsEditMode.schedule)
                                }
                                .pickerStyle(.segmented)
                                .fixedSize()
                            }
                        } else {
                            Button {
                                withAnimation { isEditingHabits.toggle() }
                            } label: {
                                Text("Edit")
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isScheduleHabitsMode {
                        // Week navigation is meaningless while editing the
                        // week-generic plan; its slot hosts the undo/redo
                        // pair displaced by the hidden month row.
                        habitsUndoRedoControls
                    } else {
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
            }
            .sheet(isPresented: $showingMonthPicker) {
                MonthWeekPickerView(initialDate: currentWeekStart) { picked in
                    currentWeekStart = CalendarView.startOfWeek(for: picked)
                }
            }
            .sheet(isPresented: $showingWeekFoods) {
                weekFoodsSheet
            }
            .background(habitEditAlerts)
            // Leaving the Habits tab ends its edit session so the controls
            // aren't left dangling when the user returns, and closes the
            // note editor bar.
            .onChange(of: calendarTab) { _, tab in
                if tab != .habits {
                    isEditingHabits = false
                    habitNoteEditTarget = nil
                }
            }
            // Undo history is an edit-session tool, matching the meal
            // grid's session-scoped clipboard behavior. Every session
            // opens in Layout.
            .onChange(of: isEditingHabits) { _, editing in
                // Crossing the edit boundary in either direction closes the
                // editor bar: its binding differs per surface, and a target
                // set in Plan must not survive into the normal view.
                habitNoteEditTarget = nil
                if editing {
                    habitsEditMode = .cells
                } else {
                    habits.endEditSession()
                    scheduleDrafts.removeAll()
                }
            }
            // Leaving Cells drops the selection and the dashed copied
            // markers — no invisible selection lingering behind Layout —
            // but keeps the clipboard, so copy → rename in Layout → paste
            // still works.
            // The debounced habits save loses its last ~1s of edits if the
            // app is killed inside the window; backgrounding is the last
            // reliable moment to land them.
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    Task { await habits.flushPendingSave() }
                    // Same backstop for meals: without it, a clear/assign
                    // made inside the debounce window is lost if iOS kills
                    // the app, and the server restores the pre-edit state
                    // on next launch.
                    Task { await coordinator.flushPendingSave() }
                }
            }
            .onChange(of: habitsEditMode) { _, mode in
                // A mode switch closes the editor bar — its target belongs
                // to the surface being left.
                habitNoteEditTarget = nil
                if mode == .layout {
                    withAnimation {
                        selectedHabitCells.removeAll()
                        selectedHabitNotes.removeAll()
                        copiedHabitCells.removeAll()
                        copiedHabitNotes.removeAll()
                    }
                }
                // Schedule drafts live only while the sub-mode is open:
                // seeded from the saved schedules on entry, discarded on
                // exit — Set is the only commit.
                if mode == .schedule {
                    reseedScheduleDrafts()
                } else {
                    scheduleDrafts.removeAll()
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
                // A (re)loaded window invalidates window-scoped UI: the
                // editor bar's target and any Plan drafts describe data
                // that was just replaced.
                if await habits.loadWindow(around: currentWeekStart) {
                    habitNoteEditTarget = nil
                    if habitsEditMode == .schedule {
                        reseedScheduleDrafts()
                    }
                }
            }
            .onChange(of: currentWeekStart) { _, _ in
                if !coordinator.selectedSlots.isEmpty {
                    coordinator.selectedSlots.removeAll()
                }
                // The bar targets a date; a different week hides its cell,
                // so editing would land invisibly.
                habitNoteEditTarget = nil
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

struct DayLabel: View {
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
enum GroupSelectionState {
    case empty, partial, full
}

/// Mirrors the slots' own circle/checkmark selection language at the group
/// level: tapping the adjacent label toggles the whole column/row/week.
struct GroupSelectIndicator: View {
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
struct DayTotalsView: View {
    let calories: Int
    let fat: Int
    let protein: Int
    let carbs: Int
    let netCarbsEnabled: Bool
    let width: CGFloat
    var height: CGFloat = 59
    var isRegularWidth: Bool = false

    var carbLabel: String { netCarbsEnabled ? "Net Carb" : "Carb" }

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

struct MealSlotView: View {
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
