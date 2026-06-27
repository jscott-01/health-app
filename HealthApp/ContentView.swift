import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = HealthViewModel()
    @State private var showingAdd = false
    @State private var selection = Set<Int>()
    @State private var editMode: EditMode = .inactive
    @State private var activeFilters = Set<String>()
    @State private var searchText = ""
    @State private var isSearching = false
    @State private var isCondensed = true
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
        if !searchText.isEmpty {
            results = results.filter {
                $0.title.localizedCaseInsensitiveContains(searchText)
            }
        }
        return results
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Text("Filter")
                .font(.caption)
                .foregroundStyle(.secondary)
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
            }
            if !activeFilters.isEmpty {
                Button("Clear") { activeFilters.removeAll() }
                    .font(.caption)
                    .foregroundStyle(.blue)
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
            .padding(.trailing, 6)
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
                .font(.footnote)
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
                                HealthRow(health: health, isCondensed: isCondensed) { title, category, meals, staple, showQuantity, comboItems, instructions, links in
                                    await viewModel.rename(health, title: title, category: category,
                                                           meals: meals, staple: staple,
                                                           showQuantity: showQuantity,
                                                           comboItems: comboItems, instructions: instructions,
                                                           links: links)
                                }
                            }
                            .onDelete(perform: editMode == .inactive ? { offsets in
                                let ids = Set(offsets.map { filteredHealths[$0].id })
                                Task { await viewModel.deleteByIDs(ids) }
                            } : nil)
                            .onMove(perform: activeFilters.isEmpty ? { from, to in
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
                AddHealthView { item in await viewModel.addHealth(item) }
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
    let onRename: (String, String, Set<String>, Bool, Bool, [ComboItem], [String], [ItemLink]) async -> Void

    @Environment(\.editMode) private var editMode
    @State private var showingEdit = false
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Line 1: title · category badge · pencil
            HStack {
                Text(health.title)
                if editMode?.wrappedValue != .active &&
                   ((health.category == "Combo" && (!health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty)) ||
                    (health.category == "Item" && !health.links.isEmpty)) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.footnote)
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
                                (health.category == "Item" && !health.links.isEmpty)
            if editMode?.wrappedValue != .active && (!isCondensed || (isExpanded && hasExpandable)) {
                HStack(spacing: 6) {
                    if !isCondensed && health.category == "Combo" &&
                       !isExpanded && !health.comboItems.isEmpty {
                        Text(health.comboItems.map(\.name).joined(separator: ", "))
                            .font(.caption)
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

            // Links (items only, expanded)
            if isExpanded && health.category == "Item" && !health.links.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(health.links, id: \.self) { link in
                        if let url = URL(string: link.url) {
                            Link(destination: url) {
                                HStack(spacing: 5) {
                                    Image(systemName: "link")
                                        .font(.caption)
                                    Text(link.title.isEmpty
                                         ? (URL(string: link.url)?.host ?? link.url)
                                         : link.title)
                                        .font(.footnote)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .foregroundStyle(.blue)
                            }
                        }
                    }
                }
            }

            // Line 3: expanded combo detail
            if isExpanded && health.category == "Combo" && (!health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty) {
                VStack(alignment: .leading, spacing: 4) {
                    if !health.comboItems.isEmpty {
                        Text("Items")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                        ForEach(health.comboItems.indices, id: \.self) { index in
                            if index > 0 { Divider() }
                            HStack {
                                Text(health.comboItems[index].name)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                if health.showQuantity && !health.comboItems[index].quantity.isEmpty {
                                    Spacer()
                                    Text(health.comboItems[index].quantity)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if !health.instructions.isEmpty {
                        if !health.comboItems.isEmpty { Spacer().frame(height: 12) }
                        Text("Instructions")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                        ForEach(health.instructions, id: \.self) { instruction in
                            Text("· \(instruction)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !health.links.isEmpty {
                        if !health.comboItems.isEmpty || !health.instructions.isEmpty { Spacer().frame(height: 12) }
                        Text("Links")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(.secondary)
                        ForEach(health.links, id: \.self) { link in
                            if let url = URL(string: link.url) {
                                Link(destination: url) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "link")
                                            .font(.caption)
                                        Text(link.title.isEmpty
                                             ? (URL(string: link.url)?.host ?? link.url)
                                             : link.title)
                                            .font(.footnote)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                    .foregroundStyle(.blue)
                                }
                            }
                        }
                    }
                }
                .padding(.leading, 24)
            }
        }
        .contentShape(Rectangle())
        .sheet(isPresented: $showingEdit) {
            EditHealthView(item: health) { title, category, meals, staple, showQuantity, comboItems, instructions, links in
                await onRename(title, category, meals, staple, showQuantity, comboItems, instructions, links)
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

#Preview {
    ContentView()
}
