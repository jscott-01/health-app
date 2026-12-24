import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @EnvironmentObject private var viewModel: HealthViewModel
    @State private var showingAdd = false
    @State private var selection = Set<Int>()
    @State private var manualEditMode: EditMode = .inactive
    @State private var activeFilters = Set<String>()
    @State private var activeTagFilters = Set<String>()
    @State private var showingTagFilter = false
    @State private var showingBulkTag = false
    @State private var showingHelp = false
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
    /// recording flow is running, or the calendar's edit session is open
    /// (so switching to this tab mid-edit lands directly in the
    /// record-meals view).
    private var isRecordingSession: Bool {
        coordinator.isActive || coordinator.isEditingCalendar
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

    /// Mirrors HealthRow.isDeleteMode: manual Edit (delete) mode, not the
    /// recording session's edit mode. Rows hide all expandable content in
    /// delete mode, so the condense toggle would be a visual no-op there.
    private var isDeleteMode: Bool {
        effectiveEditMode == .active && !isRecordingHere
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

    /// Shortcut for adding a single item/combo: skips this tab's own
    /// multi-select recording view entirely and jumps straight to Calendar
    /// with the swiped item already selected, ready to pick meal slots.
    /// This tab's List only enters edit mode while `isRecordingHere` is
    /// true (i.e. once Calendar is no longer the active tab), so it never
    /// renders an edit-mode frame here regardless of assignment order.
    /// Seeds the quantity from the saved Servings default rather than
    /// leaving it at 1, since there's no record-mode row to set it from.
    private func quickAddToCalendar(preselecting health: HealthItem) {
        coordinator.begin()
        coordinator.selectedFoodIDs = [health.id]
        let saved = UserDefaults.standard.string(forKey: HealthRow.servingsDefaultsKey(for: health.id)) ?? "1"
        coordinator.selectedFoodQuantities[health.id] = QuantityMath.parse(saved)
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
                // Leads the row so Clear, which appears after the star, has
                // nothing to push aside.
                Button {
                    showingTagFilter = true
                } label: {
                    Image(systemName: activeTagFilters.isEmpty ? "tag" : "tag.fill")
                        .foregroundStyle(activeTagFilters.isEmpty ? Color.secondary : Color.blue)
                        .font(.system(size: 16))
                        .expandedHitArea(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 5))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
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
                    .expandedHitArea(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 5))
            }
            .buttonStyle(.plain)
            // Without a label VoiceOver reads the symbol's own name.
            .accessibilityLabel("Condense list")
            .accessibilityAddTraits(isCondensed ? .isSelected : [])
            .disabled(isDeleteMode)
            .opacity(isDeleteMode ? 0.4 : 1.0)
            .animation(.default, value: isDeleteMode)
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
                        .expandedHitArea(EdgeInsets(top: 10, leading: 5, bottom: 10, trailing: 5))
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
                } else if !viewModel.hasLoaded {
                    // A failed load, not an empty library: saying "No
                    // Entries" here would invite re-adding foods that are
                    // still on the server.
                    ContentUnavailableView {
                        Label("Couldn\u{2019}t Load Foods", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text("Check that the server is running, then try again.")
                    } actions: {
                        Button("Try Again") {
                            Task { await viewModel.loadHealth() }
                        }
                    }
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
                            // Off for the whole recording session, not just while
                            // this tab is in edit mode: a row that is still
                            // deletable at the moment the list enters edit mode
                            // (Add Food from the calendar) keeps a red delete
                            // button beside its selection circle.
                            .onDelete(perform: (effectiveEditMode == .inactive && !isRecordingSession) ? { offsets in
                                let ids = Set(offsets.map { filteredHealths[$0].id })
                                Task { await viewModel.deleteByIDs(ids) }
                            } : nil)
                            // Only while the list shows every food in stored
                            // order: positions in a filtered, searched or
                            // sorted list don't map onto the full one.
                            .onMove(perform: (activeFilters.isEmpty && activeTagFilters.isEmpty && searchText.isEmpty && !isAlphabetical && !isRecordingSession) ? { from, to in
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
            // A tag disappears when its last food loses it or is deleted. Left
            // in the filter it would hide every food while the filter sheet,
            // which lists only tags in use, offered no way to untick it.
            .onChange(of: availableTags) { _, tags in
                activeTagFilters.formIntersection(tags)
                savedActiveTagFilters.formIntersection(tags)
                preRecordingTagFilters.formIntersection(tags)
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
                // Basic instructions beside Edit/Cancel, for the plain list
                // and for picking foods for meal slots.
                if isRecordingSession || effectiveEditMode == .inactive {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showingHelp = true
                        } label: {
                            Image(systemName: "info.circle")
                        }
                        .accessibilityLabel(isRecordingSession ? "How adding food works" : "How the food list works")
                        .popover(isPresented: $showingHelp) {
                            HelpPopover(rows: isRecordingSession
                                ? [
                                    ("hand.tap", "Tap foods to select, then Add"),
                                    ("number", "Tap the number to change servings"),
                                    ("info.circle", "See a food\u{2019}s details"),
                                    ("line.3.horizontal.decrease.circle", "Show only selected foods"),
                                ]
                                : [
                                    ("plus", "Add an item or combo"),
                                    ("line.3.horizontal.decrease", "Filter by tag, meal, or favorite (\u{2605})"),
                                    ("fork.knife", "B L D S filters: Breakfast, Lunch, Dinner, Snack"),
                                    ("hand.tap", "Tap a food for details, pencil to edit"),
                                    ("hand.draw", "Swipe right to add to calendar, left to delete"),
                                ])
                            .presentationCompactAdaptation(.popover)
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
                                // A word, not the tag symbol: that symbol is
                                // the filter bar's "filter by tag" button.
                                Button("Tag") {
                                    showingBulkTag = true
                                }
                                .disabled(selection.isEmpty)
                                // Red sets it apart from Tag (the destructive
                                // role alone doesn't colour a toolbar button).
                                // Not .disabled, which would grey it: the
                                // guard keeps the inactive state a faded red,
                                // like the calendar's inactive buttons.
                                Button(role: .destructive) {
                                    guard !selection.isEmpty else { return }
                                    Task {
                                        await viewModel.deleteByIDs(selection)
                                        selection.removeAll()
                                        manualEditMode = .inactive
                                    }
                                } label: {
                                    Text(selection.isEmpty ? "Delete" : "Delete (\(selection.count))")
                                        .foregroundStyle(selection.isEmpty ? Color.red.opacity(0.35) : Color.red)
                                }
                            }
                        }
                    } else {
                        HStack(spacing: 2) {
                            Button { Task { await viewModel.undo() } } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .disabled(!viewModel.canUndo)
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
            .task { await viewModel.loadHealthIfNeeded() }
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

/// The instructions popover behind a screen's info button: short lines, each
/// led by an icon.
struct HelpPopover: View {
    let rows: [(icon: String, text: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    // Centred on the first line's capital letters rather than
                    // sat on its baseline, where tall symbols (the tapping
                    // hand) ride high.
                    Image(systemName: rows[index].icon)
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                        .alignmentGuide(.firstTextBaseline) { dimensions in
                            dimensions[VerticalAlignment.center]
                                + UIFont.preferredFont(forTextStyle: .subheadline).capHeight / 2
                        }
                    Text(rows[index].text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.subheadline)
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }
}

extension View {
    /// Makes a small glyph easier to hit without moving anything: the tap
    /// area grows by `insets` while the layout size stays the glyph's own.
    /// Keep the insets under half the gap to a neighbouring control so the
    /// two areas don't overlap.
    func expandedHitArea(_ insets: EdgeInsets) -> some View {
        self
            .padding(insets)
            .contentShape(Rectangle())
            .padding(EdgeInsets(top: -insets.top, leading: -insets.leading, bottom: -insets.bottom, trailing: -insets.trailing))
    }
}
