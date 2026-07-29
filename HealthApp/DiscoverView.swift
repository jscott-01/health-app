import SwiftUI

@MainActor
final class DiscoverViewModel: ObservableObject {
    private static let savedIDsKey = "discover.savedRecipeIDs"

    @Published var recipes: [HealthItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    /// Recipe IDs the user has ever tapped "Save to My List" for. Persisted so the checkmark
    /// reflects that past action, independent of whether the item still exists in the user's list.
    @Published private(set) var savedRecipeIDs: Set<Int>

    init() {
        let stored = UserDefaults.standard.array(forKey: Self.savedIDsKey) as? [Int] ?? []
        savedRecipeIDs = Set(stored)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        do {
            recipes = try await APIService.fetchHealth(source: "library")
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func saveToMyList(_ item: HealthItem, tags: [String]? = nil) async {
        var values = NewHealthItem(item)
        values.source = "user"
        if let tags {
            values.tags = tags
        }
        do {
            _ = try await APIService.createHealth(values)
            savedRecipeIDs.insert(item.id)
            UserDefaults.standard.set(Array(savedRecipeIDs), forKey: Self.savedIDsKey)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Saves a recipe with user-edited tags/meals/staple (from the detail view's editable
    /// fields) rather than the recipe's own defaults.
    func saveCustomized(_ item: HealthItem, options: DiscoverSaveOptions) async {
        var values = NewHealthItem(item)
        values.source = "user"
        values.tags = options.tags
        values.breakfast = options.breakfast
        values.lunch = options.lunch
        values.dinner = options.dinner
        values.snack = options.snack
        values.staple = options.staple
        do {
            _ = try await APIService.createHealth(values)
            savedRecipeIDs.insert(item.id)
            UserDefaults.standard.set(Array(savedRecipeIDs), forKey: Self.savedIDsKey)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Clears the "saved" mark for a recipe so the user can save another copy of the
    /// base recipe (e.g. after editing their previous copy in My List).
    func resetSaved(_ item: HealthItem) {
        savedRecipeIDs.remove(item.id)
        UserDefaults.standard.set(Array(savedRecipeIDs), forKey: Self.savedIDsKey)
    }
}

/// User-edited fields from the Discover detail view, applied on top of a library
/// recipe's defaults when saving a copy to My List.
struct DiscoverSaveOptions {
    var tags: [String]
    var breakfast: Bool
    var lunch: Bool
    var dinner: Bool
    var snack: Bool
    var staple: Bool
}

private func totalNutrition(for item: HealthItem) -> Nutrition {
    let totals = item.nutritionTotals
    // Rounded to whole numbers: Discover cards are compact summaries.
    let fmt: (Double) -> Double? = { $0 > 0 ? $0.rounded() : nil }
    return Nutrition(calories: fmt(totals.calories), fat: fmt(totals.fat), protein: fmt(totals.protein), carbs: fmt(totals.carbs), fiber: fmt(totals.fiber), sugar: fmt(totals.sugar))
}

struct DiscoverView: View {
    private static let mealFilterOptions = ["Breakfast", "Lunch", "Dinner", "Snack"]

    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = DiscoverViewModel()
    @State private var activeTagFilters = Set<String>()
    @State private var hideSaved = false
    @State private var activeMealFilters = Set<String>()
    @State private var isSelecting = false
    @State private var selectedRecipeIDs = Set<Int>()
    @State private var isSavingSelection = false

    private var availableTags: [String] {
        Array(Set(viewModel.recipes.flatMap(\.tags))).sorted()
    }

    private var filteredRecipes: [HealthItem] {
        var result = viewModel.recipes
        if !activeTagFilters.isEmpty {
            result = result.filter { !activeTagFilters.isDisjoint(with: $0.tags) }
        }
        if hideSaved {
            result = result.filter { !viewModel.savedRecipeIDs.contains($0.id) }
        }
        if !activeMealFilters.isEmpty {
            result = result.filter { recipe in
                (activeMealFilters.contains("Breakfast") && recipe.breakfast) ||
                (activeMealFilters.contains("Lunch") && recipe.lunch) ||
                (activeMealFilters.contains("Dinner") && recipe.dinner) ||
                (activeMealFilters.contains("Snack") && recipe.snack)
            }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.recipes.isEmpty {
                    ProgressView("Loading…")
                } else if viewModel.recipes.isEmpty {
                    ContentUnavailableView(
                        "No Recipes Yet",
                        systemImage: "sparkles",
                        description: Text("Check back soon for curated recipes.")
                    )
                } else {
                    List {
                        if !availableTags.isEmpty {
                            Section {
                                FlowLayout(spacing: 6) {
                                    Button {
                                        hideSaved.toggle()
                                    } label: {
                                        Text("hide saved")
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(hideSaved ? Color.orange.opacity(0.25) : Color.orange.opacity(0.12))
                                            .foregroundStyle(Color.orange)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    ForEach(Self.mealFilterOptions, id: \.self) { meal in
                                        Button {
                                            if activeMealFilters.contains(meal) { activeMealFilters.remove(meal) }
                                            else { activeMealFilters.insert(meal) }
                                        } label: {
                                            Text(meal.prefix(1).lowercased() + meal.dropFirst())
                                                .font(.caption)
                                                .fontWeight(.semibold)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(activeMealFilters.contains(meal) ? Color.blue.opacity(0.15) : Color.gray.opacity(0.1))
                                                .foregroundStyle(activeMealFilters.contains(meal) ? Color.blue : Color.secondary)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    ForEach(availableTags, id: \.self) { tag in
                                        Button {
                                            if activeTagFilters.contains(tag) { activeTagFilters.remove(tag) }
                                            else { activeTagFilters.insert(tag) }
                                        } label: {
                                            Text(tag)
                                                .font(.caption)
                                                .fontWeight(.semibold)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(activeTagFilters.contains(tag) ? Color.blue.opacity(0.15) : Color.gray.opacity(0.1))
                                                .foregroundStyle(activeTagFilters.contains(tag) ? Color.blue : Color.secondary)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .listRowInsets(EdgeInsets())
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, 10)
                        }
                        Section {
                            ForEach(filteredRecipes) { recipe in
                                if isSelecting {
                                    Button {
                                        if selectedRecipeIDs.contains(recipe.id) {
                                            selectedRecipeIDs.remove(recipe.id)
                                        } else {
                                            selectedRecipeIDs.insert(recipe.id)
                                        }
                                    } label: {
                                        DiscoverRow(
                                            recipe: recipe,
                                            isSaved: viewModel.savedRecipeIDs.contains(recipe.id),
                                            isSelecting: true,
                                            isSelected: selectedRecipeIDs.contains(recipe.id)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    NavigationLink {
                                        DiscoverDetailView(
                                            recipe: recipe,
                                            isSaved: viewModel.savedRecipeIDs.contains(recipe.id),
                                            onSave: { options in await viewModel.saveCustomized(recipe, options: options) },
                                            onReset: { viewModel.resetSaved(recipe) }
                                        )
                                    } label: {
                                        DiscoverRow(recipe: recipe, isSaved: viewModel.savedRecipeIDs.contains(recipe.id))
                                    }
                                }
                            }
                        }
                    }
                    .contentMargins(.top, 4, for: .scrollContent)
                    .listSectionSpacing(20)
                }
            }
            .refreshable { await viewModel.load() }
            .task { await viewModel.load() }
            .navigationTitle("Add Combos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelecting ? "Cancel" : "Select") {
                        isSelecting.toggle()
                        selectedRecipeIDs.removeAll()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting && !selectedRecipeIDs.isEmpty {
                    Button {
                        Task { await saveSelected() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSavingSelection {
                                ProgressView()
                            } else {
                                Text("Add \(selectedRecipeIDs.count) to My List")
                            }
                            Spacer()
                        }
                        .padding()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSavingSelection)
                    .padding()
                    .background(.bar)
                }
            }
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

    private func saveSelected() async {
        isSavingSelection = true
        let recipesToSave = viewModel.recipes.filter { selectedRecipeIDs.contains($0.id) }
        for recipe in recipesToSave {
            await viewModel.saveToMyList(recipe)
        }
        selectedRecipeIDs.removeAll()
        isSelecting = false
        isSavingSelection = false
    }
}

private struct DiscoverRow: View {
    let recipe: HealthItem
    let isSaved: Bool
    var isSelecting: Bool = false
    var isSelected: Bool = false

    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @AppStorage("displayFiberEnabled") private var displayFiberEnabled = false
    @AppStorage("displaySugarEnabled") private var displaySugarEnabled = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if isSelecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.blue : Color.secondary)
                    .font(.title3)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(recipe.title)
                    .font(.body)
                if let summary = totalNutrition(for: recipe).summary(netCarbsEnabled: netCarbsEnabled, displayFiberEnabled: displayFiberEnabled, displaySugarEnabled: displaySugarEnabled) {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !recipe.tags.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(recipe.tags, id: \.self) { tag in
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
                }
            }
            if isSaved {
                Spacer()
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title2)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct DiscoverDetailView: View {
    private static let meals = ["Breakfast", "Lunch", "Dinner", "Snack"]

    let recipe: HealthItem
    @State var isSaved: Bool
    let onSave: (DiscoverSaveOptions) async -> Void
    let onReset: () -> Void
    @State private var isSaving = false
    @State private var selectedTags: Set<String>
    @State private var selectedMeals: Set<String>
    @State private var staple: Bool
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @AppStorage("displayFiberEnabled") private var displayFiberEnabled = false
    @AppStorage("displaySugarEnabled") private var displaySugarEnabled = false

    init(recipe: HealthItem, isSaved: Bool, onSave: @escaping (DiscoverSaveOptions) async -> Void, onReset: @escaping () -> Void) {
        self.recipe = recipe
        self._isSaved = State(initialValue: isSaved)
        self.onSave = onSave
        self.onReset = onReset
        self._selectedTags = State(initialValue: Set(recipe.tags))
        var meals = Set<String>()
        if recipe.breakfast { meals.insert("Breakfast") }
        if recipe.lunch { meals.insert("Lunch") }
        if recipe.dinner { meals.insert("Dinner") }
        if recipe.snack { meals.insert("Snack") }
        self._selectedMeals = State(initialValue: meals)
        self._staple = State(initialValue: recipe.staple)
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    ForEach(Self.meals, id: \.self) { meal in
                        Button {
                            if selectedMeals.contains(meal) { selectedMeals.remove(meal) }
                            else { selectedMeals.insert(meal) }
                        } label: {
                            Text(meal)
                                .font(.subheadline)
                                .frame(width: meal == "Breakfast" ? 82 : 64)
                                .padding(.vertical, 8)
                                .background(selectedMeals.contains(meal) ? Color.blue.opacity(0.15) : Color.gray.opacity(0.1))
                                .foregroundStyle(selectedMeals.contains(meal) ? Color.blue : Color.secondary)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .disabled(isSaved)
                    }
                    Button {
                        staple.toggle()
                    } label: {
                        Image(systemName: staple ? "star.fill" : "star")
                            .font(.subheadline)
                            .frame(width: 40)
                            .padding(.vertical, 8)
                            .background(staple ? Color.yellow.opacity(0.2) : Color.gray.opacity(0.1))
                            .foregroundStyle(staple ? Color.yellow : Color.secondary)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaved)
                }
                .opacity(isSaved ? 0.5 : 1)
                .listRowInsets(EdgeInsets(top: 15, leading: 16, bottom: 15, trailing: 16))
            }
            if !recipe.tags.isEmpty {
                Section("Include Tags") {
                    FlowLayout(spacing: 6) {
                        ForEach(recipe.tags, id: \.self) { tag in
                            Button {
                                if selectedTags.contains(tag) { selectedTags.remove(tag) }
                                else { selectedTags.insert(tag) }
                            } label: {
                                Text(tag)
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(selectedTags.contains(tag) ? Color.blue.opacity(0.15) : Color.gray.opacity(0.1))
                                    .foregroundStyle(selectedTags.contains(tag) ? Color.blue : Color.secondary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(isSaved)
                        }
                    }
                    .opacity(isSaved ? 0.5 : 1)
                }
            }
            if let summary = totalNutrition(for: recipe).summary(netCarbsEnabled: netCarbsEnabled, displayFiberEnabled: displayFiberEnabled, displaySugarEnabled: displaySugarEnabled) {
                Section("Nutrition") {
                    Text(summary)
                }
            }
            if !recipe.comboItems.isEmpty {
                Section("Ingredients") {
                    ForEach(recipe.comboItems.indices, id: \.self) { index in
                        HStack {
                            Text(recipe.comboItems[index].name)
                            Spacer()
                            if !recipe.comboItems[index].quantity.isEmpty {
                                Text(recipe.comboItems[index].quantity)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if !recipe.instructions.isEmpty {
                Section("Instructions") {
                    ForEach(recipe.instructions.indices, id: \.self) { index in
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(index + 1).")
                                .foregroundStyle(.secondary)
                            Text(recipe.instructions[index])
                        }
                    }
                }
            }
        }
        .navigationTitle(recipe.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if isSaved {
                    Button("Reset", role: .destructive) {
                        onReset()
                        isSaved = false
                        selectedTags = Set(recipe.tags)
                        var meals = Set<String>()
                        if recipe.breakfast { meals.insert("Breakfast") }
                        if recipe.lunch { meals.insert("Lunch") }
                        if recipe.dinner { meals.insert("Dinner") }
                        if recipe.snack { meals.insert("Snack") }
                        selectedMeals = meals
                        staple = recipe.staple
                    }
                    .font(.footnote)
                }

                Button {
                    Task {
                        isSaving = true
                        let options = DiscoverSaveOptions(
                            tags: Array(selectedTags),
                            breakfast: selectedMeals.contains("Breakfast"),
                            lunch: selectedMeals.contains("Lunch"),
                            dinner: selectedMeals.contains("Dinner"),
                            snack: selectedMeals.contains("Snack"),
                            staple: staple
                        )
                        await onSave(options)
                        isSaving = false
                        isSaved = true
                    }
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView()
                        } else if isSaved {
                            Label("Saved to My List", systemImage: "checkmark.circle.fill")
                        } else {
                            Text("Save to My List")
                        }
                        Spacer()
                    }
                    .padding()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving || isSaved)
            }
            .padding()
            .background(.bar)
        }
    }
}

#Preview {
    DiscoverView()
}
