import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @EnvironmentObject private var viewModel: HealthViewModel
    @State private var showingAdd = false
    @State private var showingDiscover = false
    @State private var selection = Set<Int>()
    @State private var manualEditMode: EditMode = .inactive
    @State private var activeFilters = Set<String>()
    @State private var activeTagFilters = Set<String>()
    @State private var showingTagFilter = false
    @State private var showingBulkTag = false
    @State private var searchText = ""
    @State private var isSearching = false
    @State private var isCondensed = true
    @State private var isAlphabetical = false
    @State private var showRecordingSelectedOnly = false
    @State private var savedActiveFilters = Set<String>()
    @State private var savedActiveTagFilters = Set<String>()
    @State private var savedSearchText = ""
    @State private var preRecordingFilters = Set<String>()
    @State private var preRecordingTagFilters = Set<String>()
    @State private var preRecordingSearchText = ""
    @FocusState private var searchFocused: Bool

    /// True while foods can be picked for meal slots: either an explicit
    /// recording flow is running, or the calendar's edit session is open in
    /// Meals focus (so switching to this tab mid-edit lands directly in the
    /// record-meals view). Times focus deliberately doesn't count — that
    /// session is about slot times, not foods.
    private var isRecordingSession: Bool {
        coordinator.isActive ||
            (coordinator.isEditingCalendar && coordinator.calendarEditFocus == .meals)
    }

    private var isReviewingSelectedOnly: Bool {
        isRecordingSession && showRecordingSelectedOnly
    }

    /// True only while a recording session is on AND this tab is the one
    /// on screen. Gating on the active tab (not just the session flag)
    /// matters for shortcuts like the swipe-to-Calendar action: that flow
    /// sets `coordinator.isActive` true but immediately switches to
    /// Calendar, and this tab's List must never enter edit mode for even
    /// one render in that case, or its native leading delete accessory
    /// briefly flashes before the tab switch completes.
    private var isRecordingHere: Bool {
        isRecordingSession && coordinator.activeTab == .food
    }

    /// Recording is driven by the shared coordinator, which may flip to
    /// active before this view has ever been created (e.g. starting the
    /// flow from the calendar tab before Food has been visited once), so
    /// edit mode is derived live rather than mirrored via a one-time
    /// onChange side effect that could be missed at creation time.
    private var effectiveEditMode: EditMode {
        isRecordingHere ? .active : manualEditMode
    }

    private var editModeBinding: Binding<EditMode> {
        Binding(get: { effectiveEditMode }, set: { manualEditMode = $0 })
    }

    private var effectiveIsSearching: Bool {
        isRecordingHere || isSearching
    }

    /// Stashes the current meal/tag/search filters and clears them so every
    /// selected item is visible, regardless of filter, while reviewing.
    private func enterReviewingSelectedOnly() {
        savedActiveFilters = activeFilters
        savedActiveTagFilters = activeTagFilters
        savedSearchText = searchText
        activeFilters.removeAll()
        activeTagFilters.removeAll()
        searchText = ""
        showRecordingSelectedOnly = true
    }

    /// Restores whatever filters were in place before reviewing began.
    private func exitReviewingSelectedOnly() {
        guard showRecordingSelectedOnly else { return }
        activeFilters = savedActiveFilters
        activeTagFilters = savedActiveTagFilters
        searchText = savedSearchText
        showRecordingSelectedOnly = false
    }

    private func enterRecordingMeal(preselecting id: Int? = nil) {
        withAnimation {
            coordinator.begin()
            coordinator.selectedFoodIDs = id.map { Set([$0]) } ?? []
            showRecordingSelectedOnly = false
        }
    }

    /// Shortcut for adding a single item/combo: skips this tab's own
    /// multi-select recording view entirely and jumps straight to Calendar
    /// with the swiped item already selected, ready to pick meal slots.
    /// This tab's List only enters edit mode while `isRecordingHere` is
    /// true (i.e. once Calendar is no longer the active tab), so it never
    /// renders an edit-mode frame here regardless of assignment order.
    /// For combos, seeds the quantity from the saved Servings default rather
    /// than leaving it at 1, since there's no record-mode row to set it from.
    private func quickAddToCalendar(preselecting health: HealthItem) {
        coordinator.begin()
        coordinator.selectedFoodIDs = [health.id]
        if health.category == "Combo" {
            let saved = UserDefaults.standard.string(forKey: HealthRow.servingsDefaultsKey(for: health.id)) ?? "1"
            coordinator.selectedFoodQuantities[health.id] = QuantityMath.parse(saved)
        } else {
            coordinator.selectedFoodQuantities.removeValue(forKey: health.id)
        }
        showRecordingSelectedOnly = false
        coordinator.activeTab = .calendar
    }

    private var filteredHealths: [HealthItem] {
        if isReviewingSelectedOnly {
            var results = viewModel.healths.filter { coordinator.selectedFoodIDs.contains($0.id) }
            if isAlphabetical {
                results = results.sorted {
                    $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
            }
            return results
        }
        var results = viewModel.healths
        if !activeFilters.isEmpty {
            // Staple narrows the other selected meal-time filters (e.g. Dinner +
            // Staple = starred dinners) rather than adding its own separate union,
            // but alone still matches every staple regardless of meal time.
            let mealFilters = activeFilters.subtracting(["Staple"])
            let wantsStaple = activeFilters.contains("Staple")
            results = results.filter { health in
                let matchesMeal = mealFilters.isEmpty || (
                    (mealFilters.contains("Breakfast") && health.breakfast) ||
                    (mealFilters.contains("Lunch")     && health.lunch)     ||
                    (mealFilters.contains("Dinner")    && health.dinner)    ||
                    (mealFilters.contains("Snack")     && health.snack)
                )
                let matchesStaple = !wantsStaple || health.staple
                return matchesMeal && matchesStaple
            }
        }
        if !activeTagFilters.isEmpty {
            results = results.filter { !activeTagFilters.isDisjoint(with: $0.tags) }
        }
        if !searchText.isEmpty {
            results = results.filter {
                $0.title.localizedCaseInsensitiveContains(searchText)
            }
        }
        if isAlphabetical {
            results = results.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
        return results
    }

    private var availableTags: [String] {
        Array(Set(viewModel.healths.flatMap(\.tags))).sorted()
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                ForEach(["Breakfast","Lunch","Dinner","Snack"], id: \.self) { meal in
                    Button {
                        if activeFilters.contains(meal) { activeFilters.remove(meal) }
                        else { activeFilters.insert(meal) }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(activeFilters.contains(meal) ? Color.green.opacity(0.75) : Color.gray.opacity(0.1))
                                .frame(width: 28, height: 28)
                            Text(String(meal.prefix(1)))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(activeFilters.contains(meal) ? .white : Color.gray.opacity(0.5))
                        }
                    }
                    .buttonStyle(.plain)
                }
                Rectangle()
                    .fill(Color.gray.opacity(0.25))
                    .frame(width: 1, height: 18)
                Button {
                    if activeFilters.contains("Staple") { activeFilters.remove("Staple") }
                    else { activeFilters.insert("Staple") }
                } label: {
                    ZStack {
                        Circle()
                            .fill(activeFilters.contains("Staple") ? Color.yellow.opacity(0.85) : Color.gray.opacity(0.1))
                            .frame(width: 28, height: 28)
                        Image(systemName: "star.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(activeFilters.contains("Staple") ? .white : Color.gray.opacity(0.5))
                    }
                }
                .buttonStyle(.plain)
                if !activeFilters.isEmpty {
                    Button("Clear") { activeFilters.removeAll() }
                        .font(.caption)
                        .foregroundStyle(.blue)
                        .padding(.leading, 4)
                }
                Button {
                    showingTagFilter = true
                } label: {
                    Image(systemName: activeTagFilters.isEmpty ? "tag" : "tag.fill")
                        .foregroundStyle(activeTagFilters.isEmpty ? Color.secondary : Color.blue)
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .padding(.leading, 10)
            }
            .disabled(isReviewingSelectedOnly)
            .opacity(isReviewingSelectedOnly ? 0.4 : 1.0)
            .animation(.default, value: isReviewingSelectedOnly)
            Spacer()
            Button {
                withAnimation { isCondensed.toggle() }
            } label: {
                Image(systemName: "rectangle.compress.vertical")
                    .foregroundStyle(isCondensed ? Color.blue : Color.secondary)
                    .font(.system(size: 16))
            }
            .buttonStyle(.plain)
            .padding(.trailing, 2)
            if isReviewingSelectedOnly {
                Button {
                    coordinator.selectedFoodIDs.removeAll()
                } label: {
                    Text("Clear")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    withAnimation { isAlphabetical.toggle() }
                } label: {
                    Image(systemName: "textformat.abc")
                        .foregroundStyle(isAlphabetical ? Color.blue : Color.secondary)
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2)
                Button {
                    withAnimation {
                        isSearching.toggle()
                        if isSearching { searchFocused = true }
                        else { searchText = ""; searchFocused = false }
                    }
                } label: {
                    Image(systemName: effectiveIsSearching ? "magnifyingglass.circle.fill" : "magnifyingglass")
                        .foregroundStyle(effectiveIsSearching ? .blue : .secondary)
                        .font(.system(size: 20))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .font(.subheadline)
            TextField("Search", text: $searchText)
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .disabled(isReviewingSelectedOnly)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(isReviewingSelectedOnly)
            }
        }
        .opacity(isReviewingSelectedOnly ? 0.4 : 1.0)
        .animation(.default, value: isReviewingSelectedOnly)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.systemGroupedBackground))
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.healths.isEmpty {
                    ProgressView("Loading…")
                } else if viewModel.healths.isEmpty {
                    ContentUnavailableView(
                        "No Entries",
                        systemImage: "checklist",
                        description: Text("Tap + to add your first entry.")
                    )
                } else {
                    if filteredHealths.isEmpty {
                        VStack(spacing: 0) {
                            filterBar
                            Divider()
                            if effectiveIsSearching { searchBar; Divider() }
                            if !searchText.isEmpty {
                                ContentUnavailableView.search(text: searchText)
                            } else {
                                ContentUnavailableView(
                                    "No Matching Entries",
                                    systemImage: "line.3.horizontal.decrease.circle",
                                    description: Text("Adjust the meal filter to see entries.")
                                )
                            }
                        }
                    } else {
                        List(selection: isRecordingHere ? $coordinator.selectedFoodIDs : $selection) {
                            ForEach(filteredHealths) { health in
                                HealthRow(
                                    health: health,
                                    isCondensed: isCondensed,
                                    isRecording: isRecordingHere,
                                    isReviewingSelection: isReviewingSelectedOnly,
                                    availableTags: availableTags,
                                    onRename: { values in await viewModel.rename(health, values: values) }
                                )
                                // An explicit listRowBackground makes List use the same
                                // background for a row regardless of selection state,
                                // which is what defeats the system's default gray
                                // selected-row tint (selection is still shown via the
                                // leading checkmark).
                                .listRowBackground(Color(.secondarySystemGroupedBackground))
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    if !isRecordingSession {
                                        Button {
                                            quickAddToCalendar(preselecting: health)
                                        } label: {
                                            Label("Add", systemImage: "fork.knife.circle")
                                        }
                                        .tint(.blue)
                                    }
                                }
                            }
                            .onDelete(perform: effectiveEditMode == .inactive ? { offsets in
                                let ids = Set(offsets.map { filteredHealths[$0].id })
                                Task { await viewModel.deleteByIDs(ids) }
                            } : nil)
                            .onMove(perform: (activeFilters.isEmpty && !isAlphabetical && !isRecordingSession) ? { from, to in
                                viewModel.move(from: from, to: to)
                            } : nil)
                        }
                        .environment(\.editMode, editModeBinding)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            VStack(spacing: 0) {
                                filterBar
                                Divider()
                                if effectiveIsSearching { searchBar; Divider() }
                            }
                            .background(Color(.systemBackground))
                        }
                    }
                }
            }
            .onChange(of: coordinator.selectedFoodIDs) { _, new in
                if new.isEmpty { exitReviewingSelectedOnly() }
            }
            .onChange(of: isRecordingSession) { _, active in
                if active {
                    // Snapshots whatever filtering was in place before recording
                    // began, regardless of which tab started it, so any filter/tag/
                    // search changes made while recording get reverted once it ends.
                    preRecordingFilters = activeFilters
                    preRecordingTagFilters = activeTagFilters
                    preRecordingSearchText = searchText
                    return
                }
                exitReviewingSelectedOnly()
                // Restored without animation: animating the resulting List diff at
                // the exact instant the tab switches away is what reintroduced a
                // brief flash of the native delete accessory next to each row.
                activeFilters = preRecordingFilters
                activeTagFilters = preRecordingTagFilters
                searchText = preRecordingSearchText
                withAnimation {
                    isSearching = false
                    searchFocused = false
                    // A manual (non-recording) bulk-edit session left active in this
                    // tab, e.g. by switching to Calendar mid-session without tapping
                    // Done, would otherwise leak through once recording ends, since
                    // effectiveEditMode falls back to manualEditMode while the
                    // coordinator is inactive.
                    manualEditMode = .inactive
                    selection.removeAll()
                }
            }
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isRecordingSession ? "Cancel" : (effectiveEditMode == .active ? "Done" : "Edit")) {
                        withAnimation {
                            if isRecordingSession {
                                // Ends the whole session: the recording flow
                                // and, if the session came from the calendar's
                                // Edit/Meals mode, that edit session too —
                                // otherwise it would immediately re-open the
                                // record view here.
                                coordinator.cancel()
                                coordinator.isEditingCalendar = false
                            } else {
                                manualEditMode = manualEditMode == .active ? .inactive : .active
                                if manualEditMode == .inactive { selection.removeAll() }
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if effectiveEditMode == .active {
                        if isRecordingSession {
                            HStack(spacing: 12) {
                                Button {
                                    // Deliberately not wrapped in withAnimation: newly
                                    // (un)filtered-in rows need a render pass before List
                                    // picks up their selection state from recordingSelection,
                                    // and animating that changes lag reads as the checkmark
                                    // flickering off and back on for those rows.
                                    if showRecordingSelectedOnly {
                                        exitReviewingSelectedOnly()
                                    } else {
                                        enterReviewingSelectedOnly()
                                    }
                                } label: {
                                    Image(systemName: showRecordingSelectedOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                                }
                                .disabled(coordinator.selectedFoodIDs.isEmpty)
                                Button {
                                    coordinator.attemptAssign()
                                } label: {
                                    Text(coordinator.selectedFoodIDs.isEmpty ? "Add" : "Add (\(coordinator.selectedFoodIDs.count))")
                                }
                                .disabled(coordinator.selectedFoodIDs.isEmpty)
                            }
                        } else {
                            HStack(spacing: 12) {
                                Button {
                                    showingBulkTag = true
                                } label: {
                                    Image(systemName: "tag")
                                }
                                .disabled(selection.isEmpty)
                                Button(role: .destructive) {
                                    Task {
                                        await viewModel.deleteByIDs(selection)
                                        selection.removeAll()
                                        manualEditMode = .inactive
                                    }
                                } label: {
                                    Text(selection.isEmpty ? "Delete" : "Delete (\(selection.count))")
                                }
                                .disabled(selection.isEmpty)
                            }
                        }
                    } else {
                        HStack(spacing: 2) {
                            Button {
                                enterRecordingMeal()
                            } label: {
                                Image(systemName: "fork.knife.circle")
                            }
                            Button {
                                showingDiscover = true
                            } label: {
                                Image(systemName: "sparkles")
                            }
                            .padding(.leading, 12)
                            Button { Task { await viewModel.undo() } } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .disabled(!viewModel.canUndo)
                            .padding(.leading, 12)
                            Button { Task { await viewModel.redo() } } label: {
                                Image(systemName: "arrow.uturn.forward")
                            }
                            .disabled(!viewModel.canRedo)
                            .padding(.leading, 12)
                            Button { showingAdd = true } label: {
                                Image(systemName: "plus")
                            }
                            .padding(.leading, 12)
                        }
                    }
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddHealthView(availableTags: availableTags) { item in await viewModel.addHealth(item) }
            }
            .sheet(isPresented: $showingDiscover) {
                DiscoverView()
            }
            .sheet(isPresented: $showingTagFilter) {
                TagFilterView(viewModel: viewModel, selectedTags: activeTagFilters) { newSelection in
                    activeTagFilters = newSelection
                }
            }
            .sheet(isPresented: $showingBulkTag) {
                BulkTagApplyView(availableTags: availableTags, selectedCount: selection.count) { tags in
                    Task {
                        await viewModel.addTags(tags, toIDs: selection)
                        selection.removeAll()
                        manualEditMode = .inactive
                    }
                }
            }
            .refreshable { await viewModel.loadHealth() }
            .task { await viewModel.loadHealth() }
            .alert(
                "Something went wrong",
                isPresented: Binding(
                    get: { viewModel.errorMessage != nil },
                    set: { if !$0 { viewModel.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { viewModel.errorMessage = nil }
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
        }
    }
}

private struct HealthRow: View {
    let health: HealthItem
    let isCondensed: Bool
    let isRecording: Bool
    let isReviewingSelection: Bool
    let availableTags: [String]
    let onRename: (NewHealthItem) async -> Void

    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @Environment(\.editMode) private var editMode
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @AppStorage("displayFiberEnabled") private var displayFiberEnabled = false
    @State private var showingEdit = false
    @State private var isExpanded = false
    @State private var servingsText: String = "1"
    @State private var isEditingServings = false
    @State private var recordServingsText: String = "1"
    @State private var itemQuantityText: String = "1"
    @FocusState private var isRecordQuantityFocused: Bool
    @State private var disabledItems = Set<Int>()
    @State private var disabledInstructions = Set<Int>()

    fileprivate static func servingsDefaultsKey(for id: Int) -> String { "combo_servings_\(id)" }

    init(health: HealthItem, isCondensed: Bool, isRecording: Bool, isReviewingSelection: Bool, availableTags: [String], onRename: @escaping (NewHealthItem) async -> Void) {
        self.health = health
        self.isCondensed = isCondensed
        self.isRecording = isRecording
        self.isReviewingSelection = isReviewingSelection
        self.availableTags = availableTags
        self.onRename = onRename
        let saved = UserDefaults.standard.string(forKey: Self.servingsDefaultsKey(for: health.id)) ?? "1"
        _servingsText = State(initialValue: saved)
        _recordServingsText = State(initialValue: saved)
    }

    private var isDeleteMode: Bool {
        editMode?.wrappedValue == .active && !isRecording
    }

    var body: some View {
        rowContent
            // Blocks List's default tap-anywhere-to-toggle-selection over our own
            // content while reviewing; List's native leading checkmark (outside this
            // content, still shown since editMode stays active) remains the only way
            // to deselect. Kept as a stable modifier (rather than an if/else branch)
            // so toggling the filter doesn't tear down and rebuild the row, which was
            // causing its selection checkmark to flicker off and back on.
            .gesture(TapGesture().onEnded {}, including: isReviewingSelection ? .all : .subviews)
        .onChange(of: editMode?.wrappedValue) { _, mode in
            if mode == .active { isExpanded = false }
        }
        // Condense back to collapsed whenever the "filter to selected" toggle
        // turns on, so switching into that filtered view doesn't carry over
        // whatever rows the user happened to have expanded beforehand.
        .onChange(of: isReviewingSelection) { wasReviewing, reviewing in
            if !wasReviewing && reviewing { isExpanded = false }
        }
        // Record-mode quantity is a one-time-use value for the current recording
        // session: reset it once recording ends, whether by cancelling or finishing
        // an Add, so the next recording session doesn't show whatever was left
        // over from before. Items reset to 1; combos reset to their saved
        // Servings default instead, since that value is meant to be remembered.
        .onChange(of: isRecording) { wasRecording, recording in
            if wasRecording && !recording {
                itemQuantityText = "1"
                recordServingsText = servingsText
            }
        }
        // One-way: editing the expanded detail's Servings value also updates the
        // record-mode quantity, but editing the record-mode quantity directly
        // should not push back into the detail Servings value.
        .onChange(of: servingsText) { _, new in
            recordServingsText = new
            UserDefaults.standard.set(new, forKey: Self.servingsDefaultsKey(for: health.id))
        }
        // Keeps the coordinator's per-food quantity in sync with whichever
        // record-mode field applies (servings for combos, count for items),
        // so `attemptAssign` scales this food's nutrition contribution by it.
        .onChange(of: recordServingsText) { _, new in
            guard isRecording else { return }
            coordinator.selectedFoodQuantities[health.id] = QuantityMath.parse(new)
        }
        .onChange(of: itemQuantityText) { _, new in
            guard isRecording else { return }
            coordinator.selectedFoodQuantities[health.id] = QuantityMath.parse(new)
        }
        // Also captures the quantity the moment this row is selected, since a
        // combo's field may already show its saved servings (e.g. "1/8") without
        // the user ever editing it, so the above text-change handlers wouldn't fire.
        .onChange(of: coordinator.selectedFoodIDs) { _, ids in
            guard isRecording, ids.contains(health.id) else { return }
            let text = health.category == "Combo" ? recordServingsText : itemQuantityText
            coordinator.selectedFoodQuantities[health.id] = QuantityMath.parse(text)
        }
        .sheet(isPresented: $showingEdit) {
            EditHealthView(item: health, availableTags: availableTags, onSave: onRename)
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            let itemNutrition = Nutrition(calories: health.calories, fat: health.fat, protein: health.protein, carbs: health.carbs, fiber: health.fiber)
            let hasItemNutrition = !itemNutrition.isEmpty

            // Line 1: title · category badge · pencil (or record quantity)
            HStack {
                Text(health.title)
                if !isDeleteMode &&
                   ((health.category == "Combo" && (!health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty)) ||
                    (health.category == "Item" && (!health.itemDescription.isEmpty || !health.links.isEmpty || hasItemNutrition)) ||
                    !health.tags.isEmpty) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if !isDeleteMode {
                    Text(health.category.lowercased())
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(health.category == "Combo" ? Color.orange.opacity(0.15) : Color.blue.opacity(0.15))
                        .foregroundStyle(health.category == "Combo" ? Color.orange : Color.blue)
                        .clipShape(Capsule())
                    if isRecording {
                        recordValueEditor(
                            text: health.category == "Combo" ? $recordServingsText : $itemQuantityText
                        )
                    } else {
                        Button { showingEdit = true } label: {
                            Image(systemName: "pencil")
                                .foregroundStyle(.secondary)
                                .imageScale(.large)
                                .font(.title3)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Line 2: chevron + truncated items (combo) · · · B L D S ★
            let hasExpandable = (health.category == "Combo" && (!health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty)) ||
                                (health.category == "Item" && (!health.itemDescription.isEmpty || !health.links.isEmpty || hasItemNutrition)) ||
                                !health.tags.isEmpty
            if !isDeleteMode && (!isCondensed || (isExpanded && hasExpandable)) {
                HStack(spacing: 6) {
                    if health.category == "Item" && !isExpanded, let summary = itemNutrition.summary(netCarbsEnabled: netCarbsEnabled, displayFiberEnabled: displayFiberEnabled) {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    if !isCondensed && health.category == "Combo" && !isExpanded && !health.comboItems.isEmpty {
                        Text(health.comboItems.map(\.name).joined(separator: ", "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        MealIndicator(label: "B", active: health.breakfast)
                        MealIndicator(label: "L", active: health.lunch)
                        MealIndicator(label: "D", active: health.dinner)
                        MealIndicator(label: "S", active: health.snack)
                    }
                    Image(systemName: health.staple ? "star.fill" : "star")
                        .font(.system(size: 10))
                        .foregroundStyle(health.staple ? Color.yellow.opacity(0.85) : Color.gray.opacity(0.35))
                        .padding(.leading, 2)
                }
            }

            // Description + links (items only, expanded)
            if isExpanded && health.category == "Item" && (!health.itemDescription.isEmpty || !health.links.isEmpty || hasItemNutrition) {
                ItemDetailView(health: health)
            }

            // Line 3: expanded combo detail
            if isExpanded && health.category == "Combo" && (!health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty) {
                ComboDetailView(
                    health: health,
                    servingsText: $servingsText,
                    isEditingServings: $isEditingServings,
                    disabledItems: $disabledItems,
                    disabledInstructions: $disabledInstructions
                )
            }

            // Tags (expanded, both categories)
            if isExpanded && !health.tags.isEmpty {
                let hasOtherExpandedContent = health.category == "Item"
                    ? (!health.itemDescription.isEmpty || !health.links.isEmpty || hasItemNutrition)
                    : (!health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty)
                if hasOtherExpandedContent { Spacer().frame(height: 8) }
                FlowLayout(spacing: 6) {
                    ForEach(health.tags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.gray.opacity(0.15))
                            .foregroundStyle(Color.gray)
                            .clipShape(Capsule())
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, 6)
            }
        }
        .contentShape(Rectangle())
    }

    private func recordValueEditor(text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(Color.gray.opacity(0.25))
                .frame(width: 1, height: 18)
            TextField("1", text: text)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.blue)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.leading)
                .frame(width: 32)
                .focused($isRecordQuantityFocused)
                .onChange(of: text.wrappedValue) { _, new in
                    let filtered = new.filter { $0.isNumber || $0 == "." || $0 == "/" }
                    if filtered != new { text.wrappedValue = filtered }
                }
                .onChange(of: isRecordQuantityFocused) { wasFocused, focused in
                    if wasFocused && !focused && text.wrappedValue.isEmpty {
                        text.wrappedValue = "1"
                    }
                }
        }
    }

}

private struct MealIndicator: View {
    let label: String
    let active: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(active ? Color.green.opacity(0.75) : Color.gray.opacity(0.08))
                .frame(width: 22, height: 22)
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(active ? .white : Color.gray.opacity(0.35))
        }
    }
}

private struct TagFilterView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: HealthViewModel
    @State private var selectedTags: Set<String>
    let onConfirm: (Set<String>) -> Void
    @State private var showingDeleteTags = false

    private var availableTags: [String] {
        Array(Set(viewModel.healths.flatMap(\.tags))).sorted()
    }

    init(viewModel: HealthViewModel, selectedTags: Set<String>, onConfirm: @escaping (Set<String>) -> Void) {
        self.viewModel = viewModel
        _selectedTags = State(initialValue: selectedTags)
        self.onConfirm = onConfirm
    }

    var body: some View {
        NavigationStack {
            Group {
                if availableTags.isEmpty {
                    ContentUnavailableView(
                        "No Tags Yet",
                        systemImage: "tag",
                        description: Text("Add tags to items or combos to filter by them.")
                    )
                } else {
                    List {
                        TagSelectSection(
                            tags: availableTags,
                            isSelected: { selectedTags.contains($0) },
                            toggle: { tag in
                                if selectedTags.contains(tag) { selectedTags.remove(tag) }
                                else { selectedTags.insert(tag) }
                            },
                            onClear: { selectedTags.removeAll() }
                        )
                        Section {
                            Button(role: .destructive) {
                                showingDeleteTags = true
                            } label: {
                                Label("Delete Tags…", systemImage: "trash")
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Filter by Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onConfirm(selectedTags)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingDeleteTags) {
                DeleteTagsView(availableTags: availableTags) { tags in
                    await viewModel.deleteTags(tags)
                    selectedTags.subtract(tags)
                }
            }
        }
    }
}

private struct DeleteTagsView: View {
    @Environment(\.dismiss) private var dismiss
    let availableTags: [String]
    let onDelete: (Set<String>) async -> Void

    @State private var tagsToDelete = Set<String>()
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            List {
                TagSelectSection(
                    tags: availableTags,
                    accent: .red,
                    isSelected: { tagsToDelete.contains($0) },
                    toggle: { tag in
                        if tagsToDelete.contains(tag) { tagsToDelete.remove(tag) }
                        else { tagsToDelete.insert(tag) }
                    }
                )
            }
            .navigationTitle("Delete Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                    .disabled(isDeleting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .destructive) {
                        Task {
                            isDeleting = true
                            await onDelete(tagsToDelete)
                            isDeleting = false
                            dismiss()
                        }
                    } label: {
                        if isDeleting {
                            ProgressView()
                        } else {
                            Text("Delete")
                        }
                    }
                    .disabled(tagsToDelete.isEmpty || isDeleting)
                }
            }
        }
    }
}

private struct BulkTagApplyView: View {
    @Environment(\.dismiss) private var dismiss
    let availableTags: [String]
    let selectedCount: Int
    let onApply: (Set<String>) -> Void

    @State private var selectedTags = Set<String>()

    private var tagOptions: [String] {
        Array(Set(availableTags).union(selectedTags)).sorted()
    }

    var body: some View {
        NavigationStack {
            List {
                TagSelectSection(
                    tags: tagOptions,
                    isSelected: { selectedTags.contains($0) },
                    toggle: { tag in
                        if selectedTags.contains(tag) { selectedTags.remove(tag) }
                        else { selectedTags.insert(tag) }
                    },
                    onClear: { selectedTags.removeAll() },
                    onAddTag: { tag in
                        guard !selectedTags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return }
                        selectedTags.insert(tag)
                    }
                )
            }
            .navigationTitle("Apply Tags (\(selectedCount))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onApply(selectedTags)
                        dismiss()
                    }
                    .disabled(selectedTags.isEmpty)
                }
            }
        }
    }

}

#Preview {
    ContentView()
        .environmentObject(MealPlanningCoordinator())
        .environmentObject(HealthViewModel())
}
