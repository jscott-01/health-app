import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = HealthViewModel()
    @State private var showingAdd = false
    @State private var selection = Set<Int>()
    @State private var editMode: EditMode = .inactive
    @State private var activeFilters = Set<String>()
    @State private var activeTagFilters = Set<String>()
    @State private var showingTagFilter = false
    @State private var showingBulkTag = false
    @State private var searchText = ""
    @State private var isSearching = false
    @State private var isCondensed = true
    @State private var isAlphabetical = false
    @FocusState private var searchFocused: Bool

    private var filteredHealths: [HealthItem] {
        var results = viewModel.healths
        if !activeFilters.isEmpty {
            results = results.filter {
                (activeFilters.contains("Breakfast") && $0.breakfast) ||
                (activeFilters.contains("Lunch")     && $0.lunch)     ||
                (activeFilters.contains("Dinner")    && $0.dinner)    ||
                (activeFilters.contains("Snack")     && $0.snack)     ||
                (activeFilters.contains("Staple")    && $0.staple)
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
                Image(systemName: isSearching ? "magnifyingglass.circle.fill" : "magnifyingglass")
                    .foregroundStyle(isSearching ? .blue : .secondary)
                    .font(.system(size: 20))
            }
            .buttonStyle(.plain)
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
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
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
                            if isSearching { searchBar; Divider() }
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
                        List(selection: $selection) {
                            ForEach(filteredHealths) { health in
                                HealthRow(health: health, isCondensed: isCondensed, availableTags: availableTags) { values in
                                    await viewModel.rename(health, values: values)
                                }
                            }
                            .onDelete(perform: editMode == .inactive ? { offsets in
                                let ids = Set(offsets.map { filteredHealths[$0].id })
                                Task { await viewModel.deleteByIDs(ids) }
                            } : nil)
                            .onMove(perform: (activeFilters.isEmpty && !isAlphabetical) ? { from, to in
                                viewModel.move(from: from, to: to)
                            } : nil)
                        }
                        .environment(\.editMode, $editMode)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            VStack(spacing: 0) {
                                filterBar
                                Divider()
                                if isSearching { searchBar; Divider() }
                            }
                            .background(Color(.systemBackground))
                        }
                    }
                }
            }
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode == .active ? "Done" : "Edit") {
                        withAnimation {
                            editMode = editMode == .active ? .inactive : .active
                            if editMode == .inactive { selection.removeAll() }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if editMode == .active {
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
                                    editMode = .inactive
                                }
                            } label: {
                                Text(selection.isEmpty ? "Delete" : "Delete (\(selection.count))")
                            }
                            .disabled(selection.isEmpty)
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
                            .padding(.leading, 6)
                            Button { showingAdd = true } label: {
                                Image(systemName: "plus")
                            }
                            .padding(.leading, 10)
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
                        editMode = .inactive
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
    let availableTags: [String]
    let onRename: (NewHealthItem) async -> Void

    @Environment(\.editMode) private var editMode
    @State private var showingEdit = false
    @State private var isExpanded = false
    @State private var servingsText: String = "1"
    @State private var isEditingServings = false
    @State private var disabledItems = Set<Int>()
    @State private var disabledInstructions = Set<Int>()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let itemNutrition = Nutrition(calories: health.calories, fat: health.fat, protein: health.protein, carbs: health.carbs)
            let hasItemNutrition = !itemNutrition.isEmpty

            // Line 1: title · category badge · pencil
            HStack {
                Text(health.title)
                if editMode?.wrappedValue != .active &&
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
                if editMode?.wrappedValue != .active {
                    Text(health.category.lowercased())
                        .font(.caption2)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(health.category == "Combo" ? Color.orange.opacity(0.15) : Color.blue.opacity(0.15))
                        .foregroundStyle(health.category == "Combo" ? Color.orange : Color.blue)
                        .clipShape(Capsule())
                    Button { showingEdit = true } label: {
                        Image(systemName: "pencil")
                            .foregroundStyle(.secondary)
                            .imageScale(.large)
                            .font(.title3)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Line 2: chevron + truncated items (combo) · · · B L D S ★
            let hasExpandable = (health.category == "Combo" && (!health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty)) ||
                                (health.category == "Item" && (!health.itemDescription.isEmpty || !health.links.isEmpty || hasItemNutrition)) ||
                                !health.tags.isEmpty
            if editMode?.wrappedValue != .active && (!isCondensed || (isExpanded && hasExpandable)) {
                HStack(spacing: 6) {
                    if health.category == "Item" && !isExpanded, let summary = itemNutrition.summary() {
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
                VStack(alignment: .leading, spacing: 4) {
                    if let summary = itemNutrition.summary() {
                        Text("Nutrition")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if !health.itemDescription.isEmpty {
                        if hasItemNutrition { Spacer().frame(height: 8) }
                        Text("Description")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                        Text(health.itemDescription)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if !health.links.isEmpty {
                        if hasItemNutrition || !health.itemDescription.isEmpty { Spacer().frame(height: 8) }
                        Text("Links")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(health.links, id: \.self) { link in
                        if let url = URL(string: link.url) {
                            Link(destination: url) {
                                HStack(spacing: 5) {
                                    Image(systemName: "link")
                                        .font(.subheadline)
                                    Text(link.title.isEmpty
                                         ? (URL(string: link.url)?.host ?? link.url)
                                         : link.title)
                                        .font(.body)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .foregroundStyle(.blue)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.leading, 6)
            }

            // Line 3: expanded combo detail
            if isExpanded && health.category == "Combo" && (!health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty) {
                VStack(alignment: .leading, spacing: 4) {
                    if !health.comboItems.isEmpty {
                        let servings: Double = {
                            let s = servingsText.trimmingCharacters(in: .whitespaces)
                            if let d = Double(s) { return d }
                            let parts = s.split(separator: "/", maxSplits: 1)
                            if parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den != 0 {
                                return num / den
                            }
                            return 1.0
                        }()
                        let activeItems = health.comboItems.indices
                            .filter { !disabledItems.contains($0) }
                            .map { health.comboItems[$0] }
                        let totalCal  = activeItems.compactMap { Double($0.calories) }.reduce(0, +) * servings
                        let totalFat  = activeItems.compactMap { Double($0.fat) }.reduce(0, +) * servings
                        let totalPro  = activeItems.compactMap { Double($0.protein) }.reduce(0, +) * servings
                        let totalCarb = activeItems.compactMap { Double($0.carbs) }.reduce(0, +) * servings
                        let hasNutrition = activeItems.contains {
                            !Nutrition(calories: $0.calories, fat: $0.fat, protein: $0.protein, carbs: $0.carbs).isEmpty
                        }
                        if health.showNutrition && hasNutrition {
                            let fmt: (Double) -> String = {
                                let rounded = (($0 * 10).rounded()) / 10
                                return rounded.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(rounded)) : String(format: "%.1f", rounded)
                            }
                            let totals = Nutrition(
                                calories: totalCal  > 0 ? fmt(totalCal)  : "",
                                fat:      totalFat  > 0 ? fmt(totalFat)  : "",
                                protein:  totalPro  > 0 ? fmt(totalPro)  : "",
                                carbs:    totalCarb > 0 ? fmt(totalCarb) : ""
                            )
                            if let summary = totals.summary() {
                                Text("Nutrition")
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.secondary)
                                Text(summary)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Spacer().frame(height: 8)
                            }
                        }
                        HStack(spacing: 6) {
                            Text("Servings")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            if isEditingServings {
                                TextField("1", text: $servingsText)
                                    .font(.subheadline)
                                    .keyboardType(.decimalPad)
                                    .frame(width: 48)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color(.systemGray5))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .onChange(of: servingsText) { _, new in
                                        let filtered = new.filter { $0.isNumber || $0 == "." || $0 == "/" }
                                        if filtered != new { servingsText = filtered }
                                    }
                                Button {
                                    if servingsText.isEmpty { servingsText = "1" }
                                    isEditingServings = false
                                } label: {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.blue)
                                        .font(.subheadline)
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button {
                                    isEditingServings = true
                                } label: {
                                    Text(servingsText.isEmpty ? "1" : servingsText)
                                        .font(.subheadline)
                                        .foregroundStyle(.blue)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.blue.opacity(0.1))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                                if servingsText != "1" && !servingsText.isEmpty {
                                    Spacer().frame(width: 3)
                                    Button {
                                        servingsText = "1"
                                        isEditingServings = false
                                    } label: {
                                        Image(systemName: "arrow.uturn.backward.circle")
                                            .foregroundStyle(.secondary)
                                            .font(.subheadline)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Spacer().frame(height: 8)
                        Text("Items")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(health.comboItems.indices, id: \.self) { index in
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color(uiColor: .separator))
                                        .frame(height: 1)
                                        .padding(.vertical, 6)
                                }
                                Button {
                                    if disabledItems.contains(index) {
                                        disabledItems.remove(index)
                                    } else {
                                        disabledItems.insert(index)
                                    }
                                } label: {
                                    HStack {
                                        Text(health.comboItems[index].name)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .strikethrough(disabledItems.contains(index))
                                        if !health.comboItems[index].quantity.isEmpty {
                                            Spacer()
                                            let qty = health.comboItems[index].quantity
                                            let displayQty: String = {
                                                guard let (val, unit) = parseLeadingNumber(qty) else { return qty }
                                                let scaled = formatNumber(val * servings)
                                                return unit.isEmpty ? scaled : "\(scaled) \(unit)"
                                            }()
                                            Text(displayQty)
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .strikethrough(disabledItems.contains(index))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .opacity(disabledItems.contains(index) ? 0.4 : 1.0)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !health.instructions.isEmpty {
                        if !health.comboItems.isEmpty { Spacer().frame(height: 12) }
                        HStack {
                            Text("Instructions")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !disabledInstructions.isEmpty {
                                Button("Reset") {
                                    disabledInstructions.removeAll()
                                }
                                .font(.subheadline)
                                .foregroundStyle(.blue)
                                .buttonStyle(.plain)
                            }
                        }
                        ForEach(health.instructions.indices, id: \.self) { index in
                            Button {
                                if disabledInstructions.contains(index) {
                                    disabledInstructions.remove(index)
                                } else {
                                    disabledInstructions.insert(index)
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 5) {
                                    Text("·")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .strikethrough(disabledInstructions.contains(index))
                                    Text(health.instructions[index])
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .strikethrough(disabledInstructions.contains(index))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .opacity(disabledInstructions.contains(index) ? 0.4 : 1.0)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !health.links.isEmpty {
                        if !health.comboItems.isEmpty || !health.instructions.isEmpty { Spacer().frame(height: 12) }
                        Text("Links")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                        ForEach(health.links, id: \.self) { link in
                            if let url = URL(string: link.url) {
                                Link(destination: url) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "link")
                                            .font(.subheadline)
                                        Text(link.title.isEmpty
                                             ? (URL(string: link.url)?.host ?? link.url)
                                             : link.title)
                                            .font(.body)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                    .foregroundStyle(.blue)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, 6)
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
        .onChange(of: editMode?.wrappedValue) { _, mode in
            if mode == .active { isExpanded = false }
        }
        .sheet(isPresented: $showingEdit) {
            EditHealthView(item: health, availableTags: availableTags, onSave: onRename)
        }
    }

    private func parseLeadingNumber(_ text: String) -> (Double, String)? {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let tokens = s.split(separator: " ", omittingEmptySubsequences: true)
        guard !tokens.isEmpty else { return nil }

        func parseFraction(_ t: Substring) -> Double? {
            let parts = t.split(separator: "/")
            guard parts.count == 2,
                  let num = Double(parts[0]), let den = Double(parts[1]), den != 0
            else { return nil }
            return num / den
        }

        func unitAfter(_ tokenCount: Int) -> String {
            let consumed = tokens.prefix(tokenCount).map(String.init).joined(separator: " ")
            let rest = s.dropFirst(consumed.count).trimmingCharacters(in: .whitespaces)
            return rest
        }

        // "1 1/2 cups" — mixed number
        if tokens.count >= 2, let whole = Double(tokens[0]),
           whole.truncatingRemainder(dividingBy: 1) == 0,
           let frac = parseFraction(tokens[1]) {
            return (whole + frac, unitAfter(2))
        }
        // "1 and 1/2 cups" or "1 & 1/2 cups" — mixed number with conjunction
        if tokens.count >= 3, let whole = Double(tokens[0]),
           whole.truncatingRemainder(dividingBy: 1) == 0,
           (tokens[1] == "and" || tokens[1] == "&"),
           let frac = parseFraction(tokens[2]) {
            return (whole + frac, unitAfter(3))
        }
        // "1/2 cups" — pure fraction
        if let frac = parseFraction(tokens[0]) {
            return (frac, unitAfter(1))
        }
        // "2.5 cups" or "2 cups"
        if let val = Double(tokens[0]) {
            return (val, unitAfter(1))
        }
        return nil
    }

    private func formatNumber(_ value: Double) -> String {
        let whole = Int(value)
        let frac = value - Double(whole)

        if abs(frac) < 0.001 { return String(whole) }

        let commonFractions: [(Double, String)] = [
            (1.0/8, "1/8"), (1.0/4, "1/4"), (1.0/3, "1/3"), (3.0/8, "3/8"),
            (1.0/2, "1/2"), (5.0/8, "5/8"), (2.0/3, "2/3"), (3.0/4, "3/4"),
            (7.0/8, "7/8")
        ]
        for (fracVal, fracStr) in commonFractions {
            if abs(frac - fracVal) < 0.02 {
                return whole > 0 ? "\(whole) \(fracStr)" : fracStr
            }
        }

        let rounded = ((value * 10).rounded()) / 10
        return rounded.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(rounded))
            : String(format: "%.1f", rounded)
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
                        Section {
                            ForEach(availableTags, id: \.self) { tag in
                                Button {
                                    if selectedTags.contains(tag) { selectedTags.remove(tag) }
                                    else { selectedTags.insert(tag) }
                                } label: {
                                    HStack {
                                        Text(tag)
                                        Spacer()
                                        Image(systemName: selectedTags.contains(tag) ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(selectedTags.contains(tag) ? .blue : .secondary)
                                    }
                                }
                                .foregroundStyle(.primary)
                            }
                        } header: {
                            if !selectedTags.isEmpty {
                                HStack {
                                    Spacer()
                                    Button("Clear") { selectedTags.removeAll() }
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.blue)
                                        .textCase(nil)
                                }
                            }
                        }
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
                ForEach(availableTags, id: \.self) { tag in
                    Button {
                        if tagsToDelete.contains(tag) { tagsToDelete.remove(tag) }
                        else { tagsToDelete.insert(tag) }
                    } label: {
                        HStack {
                            Text(tag)
                            Spacer()
                            Image(systemName: tagsToDelete.contains(tag) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(tagsToDelete.contains(tag) ? .red : .secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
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
    @State private var newTagText = ""

    private var tagOptions: [String] {
        Array(Set(availableTags).union(selectedTags)).sorted()
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(tagOptions, id: \.self) { tag in
                        Button {
                            if selectedTags.contains(tag) { selectedTags.remove(tag) }
                            else { selectedTags.insert(tag) }
                        } label: {
                            HStack {
                                Text(tag)
                                Spacer()
                                Image(systemName: selectedTags.contains(tag) ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(selectedTags.contains(tag) ? .blue : .secondary)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    if !selectedTags.isEmpty {
                        HStack {
                            Spacer()
                            Button("Clear") { selectedTags.removeAll() }
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(.blue)
                                .textCase(nil)
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("New tag…", text: $newTagText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit(addTag)
                        Button("Add", action: addTag)
                            .disabled(newTagText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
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

    private func addTag() {
        let t = newTagText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !selectedTags.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else {
            newTagText = ""
            return
        }
        selectedTags.insert(t)
        newTagText = ""
    }
}

#Preview {
    ContentView()
}
