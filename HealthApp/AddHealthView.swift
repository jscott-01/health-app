import SwiftUI

// MARK: - Add

struct AddHealthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var category = "Item"
    @State private var selectedMeals = Set<String>()
    @State private var staple = false
    @State private var itemDescription = ""
    @State private var calories = ""
    @State private var fat = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fiber = ""
    @State private var sugar = ""
    @State private var showNutrition = true
    @State private var comboList = DraftList(blank: ComboItemDraft())
    @FocusState private var focusedComboIndex: Int?
    @State private var instructionList = DraftList(blank: "")
    @FocusState private var focusedInstructionIndex: Int?
    @State private var linkList = DraftList(blank: ItemLink())
    @FocusState private var focusedLinkIndex: Int?
    @State private var tags: [String] = []

    let availableTags: [String]
    let onAdd: (NewHealthItem) async -> Void

    var body: some View {
        NavigationStack {
            HealthItemForm(
                title: $title,
                category: $category,
                selectedMeals: $selectedMeals,
                staple: $staple,
                itemDescription: $itemDescription,
                calories: $calories,
                fat: $fat,
                protein: $protein,
                carbs: $carbs,
                fiber: $fiber,
                sugar: $sugar,
                showNutrition: $showNutrition,
                comboList: $comboList,
                focusedComboIndex: $focusedComboIndex,
                instructionList: $instructionList,
                focusedInstructionIndex: $focusedInstructionIndex,
                linkList: $linkList,
                focusedLinkIndex: $focusedLinkIndex,
                tags: $tags,
                availableTags: availableTags
            )
            .navigationTitle("New Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let item = NewHealthItem(
                            title: title,
                            category: category,
                            breakfast: selectedMeals.contains("Breakfast"),
                            lunch: selectedMeals.contains("Lunch"),
                            dinner: selectedMeals.contains("Dinner"),
                            snack: selectedMeals.contains("Snack"),
                            staple: staple,
                            itemDescription: category == "Item" ? itemDescription : "",
                            showNutrition: category == "Combo" ? showNutrition : false,
                            calories: category == "Item" ? Nutrition.fieldValue(calories) : nil,
                            fat: category == "Item" ? Nutrition.fieldValue(fat) : nil,
                            protein: category == "Item" ? Nutrition.fieldValue(protein) : nil,
                            carbs: category == "Item" ? Nutrition.fieldValue(carbs) : nil,
                            fiber: category == "Item" ? Nutrition.fieldValue(fiber) : nil,
                            sugar: category == "Item" ? Nutrition.fieldValue(sugar) : nil,
                            comboItems: category == "Combo" ? comboList.items.map(\.comboItem) : [],
                            instructions: category == "Combo" ? instructionList.items : [],
                            links: linkList.items,
                            tags: tags,
                            source: "user"
                        )
                        Task { await onAdd(item); dismiss() }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - Edit

struct EditHealthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var category: String
    @State private var selectedMeals: Set<String>
    @State private var staple: Bool
    @State private var itemDescription: String
    @State private var calories: String
    @State private var fat: String
    @State private var protein: String
    @State private var carbs: String
    @State private var fiber: String
    @State private var sugar: String
    @State private var showNutrition: Bool
    @State private var comboList: DraftList<ComboItemDraft>
    @FocusState private var focusedComboIndex: Int?
    @State private var instructionList: DraftList<String>
    @FocusState private var focusedInstructionIndex: Int?
    @State private var linkList: DraftList<ItemLink>
    @FocusState private var focusedLinkIndex: Int?
    @State private var tags: [String]
    private let source: String

    let availableTags: [String]
    let onSave: (NewHealthItem) async -> Void

    init(item: HealthItem, availableTags: [String], onSave: @escaping (NewHealthItem) async -> Void) {
        _title    = State(initialValue: item.title)
        _category = State(initialValue: item.category)
        var m = Set<String>()
        if item.breakfast { m.insert("Breakfast") }
        if item.lunch     { m.insert("Lunch") }
        if item.dinner    { m.insert("Dinner") }
        if item.snack     { m.insert("Snack") }
        _selectedMeals  = State(initialValue: m)
        _staple         = State(initialValue: item.staple)
        _itemDescription = State(initialValue: item.itemDescription)
        _calories       = State(initialValue: Nutrition.fieldText(item.calories))
        _fat            = State(initialValue: Nutrition.fieldText(item.fat))
        _protein        = State(initialValue: Nutrition.fieldText(item.protein))
        _carbs          = State(initialValue: Nutrition.fieldText(item.carbs))
        _fiber          = State(initialValue: Nutrition.fieldText(item.fiber))
        _sugar          = State(initialValue: Nutrition.fieldText(item.sugar))
        _showNutrition  = State(initialValue: item.showNutrition)
        _comboList       = State(initialValue: DraftList(blank: ComboItemDraft(), items: item.comboItems.map(ComboItemDraft.init)))
        _instructionList = State(initialValue: DraftList(blank: "", items: item.instructions))
        _linkList        = State(initialValue: DraftList(blank: ItemLink(), items: item.links))
        _tags            = State(initialValue: item.tags)
        self.source = item.source
        self.availableTags = availableTags
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            HealthItemForm(
                title: $title,
                category: $category,
                selectedMeals: $selectedMeals,
                staple: $staple,
                itemDescription: $itemDescription,
                calories: $calories,
                fat: $fat,
                protein: $protein,
                carbs: $carbs,
                fiber: $fiber,
                sugar: $sugar,
                showNutrition: $showNutrition,
                comboList: $comboList,
                focusedComboIndex: $focusedComboIndex,
                instructionList: $instructionList,
                focusedInstructionIndex: $focusedInstructionIndex,
                linkList: $linkList,
                focusedLinkIndex: $focusedLinkIndex,
                tags: $tags,
                availableTags: availableTags
            )
            .navigationTitle("Edit Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let values = NewHealthItem(
                            title: t,
                            category: category,
                            breakfast: selectedMeals.contains("Breakfast"),
                            lunch: selectedMeals.contains("Lunch"),
                            dinner: selectedMeals.contains("Dinner"),
                            snack: selectedMeals.contains("Snack"),
                            staple: staple,
                            itemDescription: category == "Item" ? itemDescription : "",
                            showNutrition: category == "Combo" ? showNutrition : false,
                            calories: category == "Item" ? Nutrition.fieldValue(calories) : nil,
                            fat: category == "Item" ? Nutrition.fieldValue(fat) : nil,
                            protein: category == "Item" ? Nutrition.fieldValue(protein) : nil,
                            carbs: category == "Item" ? Nutrition.fieldValue(carbs) : nil,
                            fiber: category == "Item" ? Nutrition.fieldValue(fiber) : nil,
                            sugar: category == "Item" ? Nutrition.fieldValue(sugar) : nil,
                            comboItems: category == "Combo" ? comboList.items.map(\.comboItem) : [],
                            instructions: category == "Combo" ? instructionList.items : [],
                            links: linkList.items,
                            tags: tags,
                            source: source
                        )
                        Task {
                            await onSave(values)
                            dismiss()
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - Combo item editing buffer

/// String-backed editing buffer for a ComboItem: the form's nutrition
/// TextFields need to hold in-progress text (like a trailing ".") that a
/// numeric model can't represent. Converted to/from ComboItem at the form
/// boundary.
private struct ComboItemDraft: Hashable {
    var name = ""
    var quantity = ""
    var calories = ""
    var fat = ""
    var protein = ""
    var carbs = ""
    var fiber = ""
    var sugar = ""

    /// Snapshot of "name|quantity" from when nutrition was last filled in (AI
    /// estimate or manual entry). Lets the Estimate button skip items whose
    /// name/quantity haven't changed since nutrition was last set.
    var nutritionKey = ""

    init() {}

    init(_ item: ComboItem) {
        name = item.name
        quantity = item.quantity
        calories = Nutrition.fieldText(item.calories)
        fat = Nutrition.fieldText(item.fat)
        protein = Nutrition.fieldText(item.protein)
        carbs = Nutrition.fieldText(item.carbs)
        fiber = Nutrition.fieldText(item.fiber)
        sugar = Nutrition.fieldText(item.sugar)
        // Existing nutrition is already "filled in" — key it to the current
        // name/quantity so Estimate treats it as fresh until either changes.
        nutritionKey = item.nutrition.isEmpty ? "" : "\(name)|\(quantity)"
    }

    var nutrition: Nutrition {
        Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar)
    }

    var comboItem: ComboItem {
        ComboItem(
            name: name,
            quantity: quantity,
            calories: Nutrition.fieldValue(calories),
            fat: Nutrition.fieldValue(fat),
            protein: Nutrition.fieldValue(protein),
            carbs: Nutrition.fieldValue(carbs),
            fiber: Nutrition.fieldValue(fiber),
            sugar: Nutrition.fieldValue(sugar)
        )
    }

    func trimmed() -> ComboItemDraft {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.quantity = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.calories = calories.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.fat = fat.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.protein = protein.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.carbs = carbs.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.fiber = fiber.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.sugar = sugar.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }
}

// MARK: - Shared form body

private struct HealthItemForm: View {
    @Binding var title: String
    @Binding var category: String
    @Binding var selectedMeals: Set<String>
    @Binding var staple: Bool
    @Binding var itemDescription: String
    @Binding var calories: String
    @Binding var fat: String
    @Binding var protein: String
    @Binding var carbs: String
    @Binding var fiber: String
    @Binding var sugar: String
    @Binding var showNutrition: Bool
    @Binding var comboList: DraftList<ComboItemDraft>
    var focusedComboIndex: FocusState<Int?>.Binding
    @Binding var instructionList: DraftList<String>
    var focusedInstructionIndex: FocusState<Int?>.Binding
    @Binding var linkList: DraftList<ItemLink>
    var focusedLinkIndex: FocusState<Int?>.Binding
    @Binding var tags: [String]
    let availableTags: [String]

    /// Pinned so empty vs. filled fields can't change the row height (the
    /// intrinsic height differs slightly between the two states), but scaled
    /// with the field font so Dynamic Type still grows it.
    @ScaledMetric(relativeTo: .subheadline) private var nutritionFieldHeight: CGFloat = 20

    @State private var isEstimating = false
    @State private var isItemEstimating = false
    @State private var showingGenerate = false
    @State private var showingEdit = false
    @State private var showingBarcodeScan = false

    private var hasComboItems: Bool {
        comboList.items.contains(where: { !$0.name.isEmpty })
    }

    /// Snapshot of the item's title from when its nutrition was last filled in (AI estimate or
    /// manual entry). Lets the item-level Estimate button skip re-querying when the title hasn't
    /// changed since. Seeded from existing data once, on first appearance.
    @State private var itemNutritionKey = ""
    @State private var itemNutritionKeySeeded = false
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true

    private let meals = ["Breakfast", "Lunch", "Dinner", "Snack"]

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Title", text: $title)
                        .submitLabel(.done)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if category == "Item" {
                        Button {
                            showingBarcodeScan = true
                        } label: {
                            Image(systemName: "barcode.viewfinder")
                                .font(.title2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.blue)
                        // The glyph is taller than the text line and would
                        // otherwise inflate this row beyond Combo mode's height.
                        .frame(height: 20)
                    }
                    if category == "Combo" {
                        Button {
                            if hasComboItems {
                                showingEdit = true
                            } else {
                                showingGenerate = true
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "wand.and.stars")
                                Text(hasComboItems ? "Edit" : "Create")
                                    .font(.subheadline)
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.blue)
                    }
                }
                // The separator aligns to text content, so in Combo mode it
                // would start at the "Create" label instead of the row edge.
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

                Picker("Category", selection: $category) {
                    Text("Item").tag("Item")
                    Text("Combo").tag("Combo")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Section {
                HStack(spacing: 8) {
                    ForEach(meals, id: \.self) { meal in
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
                }
                .listRowInsets(EdgeInsets(top: 15, leading: 16, bottom: 15, trailing: 16))
            }

            if category == "Combo" {
                Section {
                    ForEach(comboList.items.indices, id: \.self) { index in
                        if comboList.editingIndex == index {
                            VStack(spacing: 6) {
                                HStack {
                                    TextField("", text: $comboList.draftItem.name)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .focused(focusedComboIndex, equals: index)
                                        .onSubmit { commitComboEdit(at: index) }
                                    Text("|").foregroundStyle(.secondary)
                                    TextField("Qty", text: $comboList.draftItem.quantity)
                                        .frame(width: 65)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                    Button { commitComboEdit(at: index) } label: {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                                    }
                                    .buttonStyle(.plain)
                                }
                                if showNutrition {
                                    VStack(alignment: .leading, spacing: 6) {
                                            HStack(spacing: 6) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text("Cal").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                                    TextField("", text: $comboList.draftItem.calories)
                                                        .font(.subheadline)
                                                        .frame(height: nutritionFieldHeight)
                                                        .keyboardType(.decimalPad)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                Text("|").font(.caption2).foregroundStyle(.secondary)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text("Fat (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                                    TextField("", text: $comboList.draftItem.fat)
                                                        .font(.subheadline)
                                                        .frame(height: nutritionFieldHeight)
                                                        .keyboardType(.decimalPad)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                Text("|").font(.caption2).foregroundStyle(.secondary)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text("Pro (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                                    TextField("", text: $comboList.draftItem.protein)
                                                        .font(.subheadline)
                                                        .frame(height: nutritionFieldHeight)
                                                        .keyboardType(.decimalPad)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                            HStack(spacing: 6) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text("Carb (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                                    TextField("", text: $comboList.draftItem.carbs)
                                                        .font(.subheadline)
                                                        .frame(height: nutritionFieldHeight)
                                                        .keyboardType(.decimalPad)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                Text("|").font(.caption2).foregroundStyle(.secondary)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text("Fiber (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                                    TextField("", text: $comboList.draftItem.fiber)
                                                        .font(.subheadline)
                                                        .frame(height: nutritionFieldHeight)
                                                        .keyboardType(.decimalPad)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                Text("|").font(.caption2).foregroundStyle(.secondary)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text("Sugar (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                                    TextField("", text: $comboList.draftItem.sugar)
                                                        .font(.subheadline)
                                                        .frame(height: nutritionFieldHeight)
                                                        .keyboardType(.decimalPad)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                    }
                                    // Overlaid rather than a layout sibling so the
                                    // columns keep the same widths whether or not
                                    // Clear is showing.
                                    .overlay(alignment: .trailing) {
                                        if !comboList.draftItem.nutrition.isEmpty {
                                            Button {
                                                comboList.draftItem.calories = ""
                                                comboList.draftItem.fat = ""
                                                comboList.draftItem.protein = ""
                                                comboList.draftItem.carbs = ""
                                                comboList.draftItem.fiber = ""
                                                comboList.draftItem.sugar = ""
                                            } label: {
                                                Text("Clear")
                                                    .font(.caption)
                                                    .foregroundStyle(.blue)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.top, 4)
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(comboList.items[index].name)
                                    Spacer()
                                    if !comboList.items[index].quantity.isEmpty {
                                        Text(comboList.items[index].quantity)
                                            .foregroundStyle(.secondary)
                                    }
                                    Button {
                                        comboList.draftItem = comboList.items[index]
                                        comboList.editingIndex = index
                                        focusedComboIndex.wrappedValue = index
                                    } label: {
                                        Image(systemName: "pencil")
                                            .font(.system(size: 17))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                if showNutrition {
                                    let item = comboList.items[index]
                                    let itemNutrition = item.nutrition
                                    if let summary = itemNutrition.summary(labels: ["Cal:", "Fat:", "Pro:", "Carb:", "Fiber:", "Sugar:"], separator: "  ", netCarbsEnabled: netCarbsEnabled) {
                                        Text(summary)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    comboList.items.remove(at: index)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .onMove { comboList.items.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    HStack {
                        Text("Combo Items")
                        Spacer()
                        if showNutrition && hasComboItems {
                            Button {
                                Task { await runEstimate() }
                            } label: {
                                if isEstimating {
                                    ProgressView().scaleEffect(0.7)
                                } else {
                                    Text("Estimate")
                                        .font(.caption)
                                        .textCase(nil)
                                }
                            }
                            .disabled(isEstimating)
                        }
                        HStack(spacing: 6) {
                            Text("Nutrition")
                                .font(.caption)
                                .textCase(nil)
                            Toggle("", isOn: $showNutrition)
                                .labelsHidden()
                                .scaleEffect(0.75)
                        }
                    }
                }
                .environment(\.editMode, .constant(.active))

                Section {
                    VStack(spacing: 6) {
                        HStack {
                            TextField("Add item…", text: $comboList.newItem.name)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onSubmit { addComboItem() }
                            Text("|").foregroundStyle(.secondary)
                            TextField("Qty", text: $comboList.newItem.quantity)
                                .frame(width: 65)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.leading)
                            Button("Add", action: addComboItem)
                                .disabled(comboList.newItem.name.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if showNutrition {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Cal").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                        TextField("", text: $comboList.newItem.calories)
                                            .font(.subheadline)
                                            .frame(height: nutritionFieldHeight)
                                            .keyboardType(.decimalPad)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("|").font(.caption2).foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Fat (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                        TextField("", text: $comboList.newItem.fat)
                                            .font(.subheadline)
                                            .frame(height: nutritionFieldHeight)
                                            .keyboardType(.decimalPad)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("|").font(.caption2).foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Pro (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                        TextField("", text: $comboList.newItem.protein)
                                            .font(.subheadline)
                                            .frame(height: nutritionFieldHeight)
                                            .keyboardType(.decimalPad)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                HStack(spacing: 6) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Carb (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                        TextField("", text: $comboList.newItem.carbs)
                                            .font(.subheadline)
                                            .frame(height: nutritionFieldHeight)
                                            .keyboardType(.decimalPad)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("|").font(.caption2).foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Fiber (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                        TextField("", text: $comboList.newItem.fiber)
                                            .font(.subheadline)
                                            .frame(height: nutritionFieldHeight)
                                            .keyboardType(.decimalPad)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("|").font(.caption2).foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Sugar (g)").font(.caption2).foregroundStyle(.secondary).fixedSize()
                                        TextField("", text: $comboList.newItem.sugar)
                                            .font(.subheadline)
                                            .frame(height: nutritionFieldHeight)
                                            .keyboardType(.decimalPad)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                }

                Section("Instructions") {
                    ForEach(instructionList.items.indices, id: \.self) { index in
                        if instructionList.editingIndex == index {
                            HStack {
                                TextField("", text: $instructionList.draftItem)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .focused(focusedInstructionIndex, equals: index)
                                    .onSubmit { commitInstructionEdit(at: index) }
                                Spacer()
                                Button { commitInstructionEdit(at: index) } label: {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            HStack {
                                Text(instructionList.items[index])
                                Spacer()
                                Button {
                                    instructionList.draftItem = instructionList.items[index]
                                    instructionList.editingIndex = index
                                    focusedInstructionIndex.wrappedValue = index
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 17))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    instructionList.items.remove(at: index)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .onMove { instructionList.items.move(fromOffsets: $0, toOffset: $1) }
                }
                .environment(\.editMode, .constant(.active))

                Section {
                    HStack {
                        TextField("Add instruction…", text: $instructionList.newItem)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { addInstruction() }
                        Button("Add", action: addInstruction)
                            .disabled(instructionList.newItem.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }

            if category == "Item" {
                Section {
                    TextField("Description (optional)", text: $itemDescription, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
                    VStack(spacing: 10) {
                        HStack(spacing: 4) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Cal").font(.caption).foregroundStyle(.secondary)
                                TextField("", text: $calories).keyboardType(.decimalPad)
                            }
                            Text("|").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Fat (g)").font(.caption).foregroundStyle(.secondary)
                                TextField("", text: $fat).keyboardType(.decimalPad)
                            }
                            Text("|").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Pro (g)").font(.caption).foregroundStyle(.secondary)
                                TextField("", text: $protein).keyboardType(.decimalPad)
                            }
                        }
                        HStack(spacing: 4) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Carb (g)").font(.caption).foregroundStyle(.secondary)
                                TextField("", text: $carbs).keyboardType(.decimalPad)
                            }
                            Text("|").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Fiber (g)").font(.caption).foregroundStyle(.secondary)
                                TextField("", text: $fiber).keyboardType(.decimalPad)
                            }
                            Text("|").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Sugar (g)").font(.caption).foregroundStyle(.secondary)
                                TextField("", text: $sugar).keyboardType(.decimalPad)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Nutrition")
                        Spacer().frame(width: 15)
                        let hasNutrition = !Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar).isEmpty
                        if hasNutrition {
                            Button {
                                calories = ""; fat = ""; protein = ""; carbs = ""; fiber = ""; sugar = ""
                            } label: {
                                Text("Clear")
                                    .font(.caption)
                                    .textCase(nil)
                            }
                            .disabled(isItemEstimating)
                        }
                        Spacer()
                        if !title.trimmingCharacters(in: .whitespaces).isEmpty {
                            Button {
                                Task { await runItemEstimate() }
                            } label: {
                                if isItemEstimating {
                                    ProgressView().scaleEffect(0.7)
                                } else {
                                    Text("Estimate")
                                        .font(.caption)
                                        .textCase(nil)
                                }
                            }
                            .disabled(isItemEstimating)
                        }
                    }
                }
            }

            Section("Links") {
                ForEach(linkList.items.indices, id: \.self) { index in
                    if linkList.editingIndex == index {
                        VStack(spacing: 8) {
                            TextField("URL", text: $linkList.draftItem.url)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .focused(focusedLinkIndex, equals: index)
                                .onSubmit { commitLinkEdit(at: index) }
                            TextField("Title (optional)", text: $linkList.draftItem.title)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            HStack {
                                Spacer()
                                Button { commitLinkEdit(at: index) } label: {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        HStack {
                            Image(systemName: "link")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(linkList.items[index].title.isEmpty ? linkList.items[index].url : linkList.items[index].title)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                linkList.draftItem = linkList.items[index]
                                linkList.editingIndex = index
                                focusedLinkIndex.wrappedValue = index
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 17))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                linkList.items.remove(at: index)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .onMove { linkList.items.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))

            Section {
                HStack {
                    TextField("URL", text: $linkList.newItem.url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Text("|").foregroundStyle(.secondary)
                    TextField("Title (optional)", text: $linkList.newItem.title)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Add", action: addLink)
                        .disabled(linkList.newItem.url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            tagsSection
        }
        .sheet(isPresented: $showingGenerate) {
            ComboGenerateView { result in
                if title.trimmingCharacters(in: .whitespaces).isEmpty {
                    title = result.title
                }
                comboList.items = result.comboItems.map(ComboItemDraft.init)
                instructionList.items = result.instructions
                for link in result.links where !linkList.items.contains(where: { $0.url == link.url }) {
                    linkList.items.append(link)
                }
                if !result.comboItems.isEmpty {
                    showNutrition = true
                    Task { await runEstimate() }
                }
            }
        }
        .sheet(isPresented: $showingEdit) {
            ComboEditView(comboItems: comboList.items.map(\.comboItem), instructions: instructionList.items) { result in
                applyComboEdit(result)
            }
        }
        .sheet(isPresented: $showingBarcodeScan) {
            BarcodeScanView { result in
                if !result.title.isEmpty {
                    title = result.title
                }
                let nutrition = Nutrition(calories: result.calories, fat: result.fat, protein: result.protein, carbs: result.carbs, fiber: result.fiber, sugar: result.sugar)
                if !nutrition.isEmpty {
                    calories = Nutrition.fieldText(result.calories)
                    fat = Nutrition.fieldText(result.fat)
                    protein = Nutrition.fieldText(result.protein)
                    carbs = Nutrition.fieldText(result.carbs)
                    fiber = Nutrition.fieldText(result.fiber)
                    sugar = Nutrition.fieldText(result.sugar)
                    itemNutritionKey = title.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !result.serving.isEmpty && itemDescription.trimmingCharacters(in: .whitespaces).isEmpty {
                    itemDescription = "Per \(result.serving)"
                }
            }
        }
        .onAppear {
            guard !itemNutritionKeySeeded else { return }
            itemNutritionKeySeeded = true
            let hasNutrition = !Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar).isEmpty
            itemNutritionKey = hasNutrition ? title.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        }
        .onChange(of: "\(calories)|\(fat)|\(protein)|\(carbs)|\(fiber)|\(sugar)") { _, _ in
            guard itemNutritionKeySeeded else { return }
            let hasNutrition = !Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar).isEmpty
            itemNutritionKey = hasNutrition ? title.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        }
    }

    private var tagsSection: TagSelectSection {
        let tagOptions: [String] = Array(Set(availableTags + tags)).sorted()
        return TagSelectSection(
            tags: tagOptions,
            title: "Tags",
            isSelected: { (tag: String) -> Bool in tags.contains(tag) },
            toggle: { (tag: String) in
                if tags.contains(tag) { tags.removeAll { $0 == tag } }
                else { tags.append(tag) }
            },
            onAddTag: { (tag: String) in
                guard !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return }
                tags.append(tag)
            }
        )
    }

    private func addLink() {
        let url = linkList.newItem.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        linkList.items.append(ItemLink(title: linkList.newItem.title.trimmingCharacters(in: .whitespacesAndNewlines), url: url))
        linkList.newItem = ItemLink()
    }

    private func commitLinkEdit(at index: Int) {
        let url = linkList.draftItem.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty {
            linkList.items[index] = ItemLink(title: linkList.draftItem.title.trimmingCharacters(in: .whitespacesAndNewlines), url: url)
        }
        linkList.editingIndex = nil
    }

    private func addComboItem() {
        var draft = comboList.newItem.trimmed()
        guard !draft.name.isEmpty else { return }
        draft.nutritionKey = draft.nutrition.isEmpty ? "" : "\(draft.name)|\(draft.quantity)"
        comboList.items.append(draft)
        comboList.newItem = ComboItemDraft()
    }

    private func commitComboEdit(at index: Int) {
        var draft = comboList.draftItem.trimmed()
        if !draft.name.isEmpty {
            // Only treat nutrition as freshly confirmed if the name/quantity pairing didn't
            // change in this edit — otherwise carry the old (now-stale) key so Estimate re-checks it.
            let previous = comboList.items[index]
            let pairingUnchanged = previous.name == draft.name && previous.quantity == draft.quantity
            draft.nutritionKey = pairingUnchanged
                ? (draft.nutrition.isEmpty ? "" : "\(draft.name)|\(draft.quantity)")
                : previous.nutritionKey
            comboList.items[index] = draft
        }
        comboList.editingIndex = nil
    }

    private func addInstruction() {
        let t = instructionList.newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        instructionList.items.append(t)
        instructionList.newItem = ""
    }

    private func commitInstructionEdit(at index: Int) {
        let t = instructionList.draftItem.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { instructionList.items[index] = t }
        instructionList.editingIndex = nil
    }

    private func runItemEstimate() async {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let hasNutrition = !Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar).isEmpty
        guard !hasNutrition || itemNutritionKey != name else { return }

        isItemEstimating = true
        defer { isItemEstimating = false }
        let item = ComboItem(name: name)
        guard let results = try? await APIService.estimateNutrition(for: [item]),
              let result = results.first else { return }
        calories = Nutrition.fieldText(result.calories)
        fat = Nutrition.fieldText(result.fat)
        protein = Nutrition.fieldText(result.protein)
        carbs = Nutrition.fieldText(result.carbs)
        fiber = Nutrition.fieldText(result.fiber)
        sugar = Nutrition.fieldText(result.sugar)
        itemNutritionKey = name
    }

    private func runEstimate() async {
        let staleIndices = comboList.items.indices.filter { idx in
            let item = comboList.items[idx]
            return item.nutrition.isEmpty || item.nutritionKey != "\(item.name)|\(item.quantity)"
        }
        guard !staleIndices.isEmpty else { return }

        isEstimating = true
        defer { isEstimating = false }
        let targets = staleIndices.map { comboList.items[$0].comboItem }
        guard let results = try? await APIService.estimateNutrition(for: targets) else { return }
        for (offset, result) in results.enumerated() {
            guard offset < staleIndices.count else { break }
            let idx = staleIndices[offset]
            comboList.items[idx].calories = Nutrition.fieldText(result.calories)
            comboList.items[idx].fat = Nutrition.fieldText(result.fat)
            comboList.items[idx].protein = Nutrition.fieldText(result.protein)
            comboList.items[idx].carbs = Nutrition.fieldText(result.carbs)
            comboList.items[idx].fiber = Nutrition.fieldText(result.fiber)
            comboList.items[idx].sugar = Nutrition.fieldText(result.sugar)
            comboList.items[idx].nutritionKey = "\(comboList.items[idx].name)|\(comboList.items[idx].quantity)"
        }
    }

    /// Merges an AI edit's results back in: ingredients whose name/quantity pairing is unchanged
    /// keep their existing nutrition (skipped by Estimate); anything new or changed comes back
    /// nutrition-blank so Estimate re-queries just those — which also covers a serving-size
    /// change, since scaling invalidates every quantity's pairing at once.
    private func applyComboEdit(_ result: ComboEditResponse) {
        let previousByPairing = Dictionary(
            comboList.items.map { ("\($0.name)|\($0.quantity)", $0) },
            uniquingKeysWith: { first, _ in first }
        )
        comboList.items = result.comboItems.map { item in
            let draft = ComboItemDraft(item)
            guard let previous = previousByPairing["\(draft.name)|\(draft.quantity)"] else { return draft }
            var merged = draft
            merged.calories = previous.calories
            merged.fat = previous.fat
            merged.protein = previous.protein
            merged.carbs = previous.carbs
            merged.fiber = previous.fiber
            merged.sugar = previous.sugar
            merged.nutritionKey = previous.nutritionKey
            return merged
        }
        if !result.instructions.isEmpty {
            instructionList.items = result.instructions
        }
        showNutrition = true
        Task { await runEstimate() }
    }
}
