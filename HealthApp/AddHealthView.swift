import SwiftUI

// MARK: - Add

struct AddHealthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = HealthFormDraft()

    let availableTags: [String]
    let onAdd: (NewHealthItem) async -> Void

    var body: some View {
        NavigationStack {
            HealthItemForm(draft: $draft, availableTags: availableTags)
                .navigationTitle("New Entry")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") {
                            let item = draft.newHealthItem(title: draft.title, source: "user")
                            Task { await onAdd(item); dismiss() }
                        }
                        .disabled(!draft.hasTitle)
                    }
                }
        }
    }
}

// MARK: - Edit

struct EditHealthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HealthFormDraft
    private let source: String

    let availableTags: [String]
    let onSave: (NewHealthItem) async -> Void

    init(item: HealthItem, availableTags: [String], onSave: @escaping (NewHealthItem) async -> Void) {
        _draft = State(initialValue: HealthFormDraft(item: item))
        self.source = item.source
        self.availableTags = availableTags
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            HealthItemForm(draft: $draft, availableTags: availableTags)
                .navigationTitle("Edit Entry")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let values = draft.newHealthItem(title: draft.trimmedTitle, source: source)
                            Task {
                                await onSave(values)
                                dismiss()
                            }
                        }
                        .disabled(!draft.hasTitle)
                    }
                }
        }
    }
}

// MARK: - Editing buffers

/// String-backed editing buffer for the nutrition fields: the form's
/// TextFields need to hold in-progress text (like a trailing ".") that a
/// numeric model can't represent. Converted to/from `Nutrition` at the form
/// boundary. Adding a nutrition element means adding it here, to `Nutrition`,
/// and to `NutritionFieldGrid` — the rest of the form follows.
private struct NutritionDraft: Hashable {
    var calories = ""
    var fat = ""
    var protein = ""
    var carbs = ""
    var fiber = ""
    var sugar = ""

    init() {}

    init(_ nutrition: Nutrition) {
        calories = Nutrition.fieldText(nutrition.calories)
        fat = Nutrition.fieldText(nutrition.fat)
        protein = Nutrition.fieldText(nutrition.protein)
        carbs = Nutrition.fieldText(nutrition.carbs)
        fiber = Nutrition.fieldText(nutrition.fiber)
        sugar = Nutrition.fieldText(nutrition.sugar)
    }

    /// Parsed values; empty or non-numeric text means unknown.
    var nutrition: Nutrition {
        Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar)
    }

    func trimmed() -> NutritionDraft {
        var copy = self
        copy.calories = calories.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.fat = fat.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.protein = protein.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.carbs = carbs.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.fiber = fiber.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.sugar = sugar.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }
}

/// Editing buffer for a ComboItem. Converted to/from ComboItem at the form
/// boundary.
private struct ComboItemDraft: Hashable {
    var name = ""
    var quantity = ""
    var macros = NutritionDraft()

    /// Snapshot of `pairingKey` from when nutrition was last filled in (AI
    /// estimate or manual entry). Lets the Estimate button skip items whose
    /// name/quantity haven't changed since nutrition was last set.
    var nutritionKey = ""

    init() {}

    init(_ item: ComboItem) {
        name = item.name
        quantity = item.quantity
        macros = NutritionDraft(item.nutrition)
        // Existing nutrition is already "filled in" — key it to the current
        // name/quantity so Estimate treats it as fresh until either changes.
        nutritionKey = item.nutrition.isEmpty ? "" : pairingKey
    }

    var pairingKey: String { "\(name)|\(quantity)" }

    var nutrition: Nutrition { macros.nutrition }

    var comboItem: ComboItem {
        let n = nutrition
        return ComboItem(
            name: name,
            quantity: quantity,
            calories: n.calories,
            fat: n.fat,
            protein: n.protein,
            carbs: n.carbs,
            fiber: n.fiber,
            sugar: n.sugar
        )
    }

    func trimmed() -> ComboItemDraft {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.quantity = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.macros = macros.trimmed()
        return copy
    }
}

/// Everything the entry form edits, as one value: the add and edit screens
/// each hold a single draft and hand the form a single binding. A new
/// `Health` field is added here (stored property, `init(item:)`,
/// `newHealthItem`) plus its control in the form.
private struct HealthFormDraft {
    var title = ""
    var category = "Item"
    var selectedMeals = Set<String>()
    var staple = false
    var itemDescription = ""
    var macros = NutritionDraft()
    var showNutrition = true
    var comboList = DraftList(blank: ComboItemDraft())
    var instructionList = DraftList(blank: "")
    var linkList = DraftList(blank: ItemLink())
    var tags: [String] = []

    init() {}

    init(item: HealthItem) {
        title = item.title
        category = item.category
        if item.breakfast { selectedMeals.insert("Breakfast") }
        if item.lunch     { selectedMeals.insert("Lunch") }
        if item.dinner    { selectedMeals.insert("Dinner") }
        if item.snack     { selectedMeals.insert("Snack") }
        staple = item.staple
        itemDescription = item.itemDescription
        macros = NutritionDraft(Nutrition(
            calories: item.calories, fat: item.fat, protein: item.protein,
            carbs: item.carbs, fiber: item.fiber, sugar: item.sugar
        ))
        showNutrition = item.showNutrition
        comboList.items = item.comboItems.map(ComboItemDraft.init)
        instructionList.items = item.instructions
        linkList.items = item.links
        tags = item.tags
    }

    var hasTitle: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The payload to send. Fields that don't apply to the current category
    /// are blanked rather than sent stale (an Item has no combo items; a
    /// Combo's own nutrition lives on its items).
    func newHealthItem(title: String, source: String) -> NewHealthItem {
        let isItem = category == "Item"
        let isCombo = category == "Combo"
        let n = macros.nutrition
        return NewHealthItem(
            title: title,
            category: category,
            breakfast: selectedMeals.contains("Breakfast"),
            lunch: selectedMeals.contains("Lunch"),
            dinner: selectedMeals.contains("Dinner"),
            snack: selectedMeals.contains("Snack"),
            staple: staple,
            itemDescription: isItem ? itemDescription : "",
            showNutrition: isCombo ? showNutrition : false,
            calories: isItem ? n.calories : nil,
            fat: isItem ? n.fat : nil,
            protein: isItem ? n.protein : nil,
            carbs: isItem ? n.carbs : nil,
            fiber: isItem ? n.fiber : nil,
            sugar: isItem ? n.sugar : nil,
            comboItems: isCombo ? comboList.items.map(\.comboItem) : [],
            instructions: isCombo ? instructionList.items : [],
            links: linkList.items,
            tags: tags,
            source: source
        )
    }
}

// MARK: - Shared form body

private struct HealthItemForm: View {
    @Binding var draft: HealthFormDraft
    let availableTags: [String]

    @State private var isEstimating = false
    @State private var isItemEstimating = false
    @State private var showingGenerate = false
    @State private var showingEdit = false
    @State private var showingBarcodeScan = false

    private var hasComboItems: Bool {
        draft.comboList.items.contains(where: { !$0.name.isEmpty })
    }

    /// Snapshot of the item's title from when its nutrition was last filled in (AI estimate or
    /// manual entry). Lets the item-level Estimate button skip re-querying when the title hasn't
    /// changed since. Seeded from existing data once, on first appearance.
    @State private var itemNutritionKey = ""
    @State private var itemNutritionKeySeeded = false

    private let meals = ["Breakfast", "Lunch", "Dinner", "Snack"]

    var body: some View {
        Form {
            titleSection
            mealsSection

            if draft.category == "Combo" {
                ComboItemsSection(
                    list: $draft.comboList,
                    showNutrition: $draft.showNutrition,
                    isEstimating: isEstimating,
                    onEstimate: { Task { await runEstimate() } }
                )
                InstructionsSection(list: $draft.instructionList)
            }

            if draft.category == "Item" {
                Section {
                    TextField("Description (optional)", text: $draft.itemDescription, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                itemNutritionSection
            }

            EditableLinksSection(list: $draft.linkList)

            tagsSection
        }
        .sheet(isPresented: $showingGenerate) {
            ComboGenerateView { result in
                if !draft.hasTitle {
                    draft.title = result.title
                }
                draft.comboList.items = result.comboItems.map(ComboItemDraft.init)
                draft.instructionList.items = result.instructions
                for link in result.links where !draft.linkList.items.contains(where: { $0.url == link.url }) {
                    draft.linkList.items.append(link)
                }
                if !result.comboItems.isEmpty {
                    draft.showNutrition = true
                    Task { await runEstimate() }
                }
            }
        }
        .sheet(isPresented: $showingEdit) {
            ComboEditView(comboItems: draft.comboList.items.map(\.comboItem), instructions: draft.instructionList.items) { result in
                applyComboEdit(result)
            }
        }
        .sheet(isPresented: $showingBarcodeScan) {
            BarcodeScanView { result in
                if !result.title.isEmpty {
                    draft.title = result.title
                }
                if !result.nutrition.isEmpty {
                    draft.macros = NutritionDraft(result.nutrition)
                    itemNutritionKey = draft.trimmedTitle
                }
                if !result.serving.isEmpty && draft.itemDescription.trimmingCharacters(in: .whitespaces).isEmpty {
                    draft.itemDescription = "Per \(result.serving)"
                }
            }
        }
        .onAppear {
            guard !itemNutritionKeySeeded else { return }
            itemNutritionKeySeeded = true
            itemNutritionKey = draft.macros.nutrition.isEmpty ? "" : draft.trimmedTitle
        }
        .onChange(of: draft.macros) { _, _ in
            guard itemNutritionKeySeeded else { return }
            itemNutritionKey = draft.macros.nutrition.isEmpty ? "" : draft.trimmedTitle
        }
    }

    // MARK: Sections

    private var titleSection: some View {
        Section {
            HStack {
                TextField("Title", text: $draft.title)
                    .submitLabel(.done)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if draft.category == "Item" {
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
                if draft.category == "Combo" {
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

            Picker("Category", selection: $draft.category) {
                Text("Item").tag("Item")
                Text("Combo").tag("Combo")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var mealsSection: some View {
        Section {
            HStack(spacing: 8) {
                ForEach(meals, id: \.self) { meal in
                    let isSelected = draft.selectedMeals.contains(meal)
                    Button {
                        if isSelected { draft.selectedMeals.remove(meal) }
                        else { draft.selectedMeals.insert(meal) }
                    } label: {
                        Text(meal)
                            .font(.subheadline)
                            .frame(width: meal == "Breakfast" ? 82 : 64)
                            .padding(.vertical, 8)
                            .background(isSelected ? Color.blue.opacity(0.15) : Color.gray.opacity(0.1))
                            .foregroundStyle(isSelected ? Color.blue : Color.secondary)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    draft.staple.toggle()
                } label: {
                    Image(systemName: draft.staple ? "star.fill" : "star")
                        .font(.subheadline)
                        .frame(width: 40)
                        .padding(.vertical, 8)
                        .background(draft.staple ? Color.yellow.opacity(0.2) : Color.gray.opacity(0.1))
                        .foregroundStyle(draft.staple ? Color.yellow : Color.secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
            .listRowInsets(EdgeInsets(top: 15, leading: 16, bottom: 15, trailing: 16))
        }
    }

    private var itemNutritionSection: some View {
        Section {
            NutritionFieldGrid(values: $draft.macros)
        } header: {
            HStack {
                Text("Nutrition")
                Spacer().frame(width: 15)
                if !draft.macros.nutrition.isEmpty {
                    Button {
                        draft.macros = NutritionDraft()
                    } label: {
                        Text("Clear")
                            .font(.caption)
                            .textCase(nil)
                    }
                    .disabled(isItemEstimating)
                }
                Spacer()
                if draft.hasTitle {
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

    private var tagsSection: TagSelectSection {
        let tagOptions: [String] = Array(Set(availableTags + draft.tags)).sorted()
        return TagSelectSection(
            tags: tagOptions,
            title: "Tags",
            isSelected: { (tag: String) -> Bool in draft.tags.contains(tag) },
            toggle: { (tag: String) in
                if draft.tags.contains(tag) { draft.tags.removeAll { $0 == tag } }
                else { draft.tags.append(tag) }
            },
            onAddTag: { (tag: String) in
                guard !draft.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return }
                draft.tags.append(tag)
            }
        )
    }

    // MARK: AI actions

    private func runItemEstimate() async {
        let name = draft.trimmedTitle
        guard !name.isEmpty else { return }
        guard draft.macros.nutrition.isEmpty || itemNutritionKey != name else { return }

        isItemEstimating = true
        defer { isItemEstimating = false }
        let item = ComboItem(name: name)
        guard let results = try? await APIService.estimateNutrition(for: [item]),
              let result = results.first else { return }
        draft.macros = NutritionDraft(result.nutrition)
        itemNutritionKey = name
    }

    private func runEstimate() async {
        let staleIndices = draft.comboList.items.indices.filter { idx in
            let item = draft.comboList.items[idx]
            return item.nutrition.isEmpty || item.nutritionKey != item.pairingKey
        }
        guard !staleIndices.isEmpty else { return }

        isEstimating = true
        defer { isEstimating = false }
        let targets = staleIndices.map { draft.comboList.items[$0].comboItem }
        guard let results = try? await APIService.estimateNutrition(for: targets) else { return }
        for (offset, result) in results.enumerated() {
            guard offset < staleIndices.count else { break }
            let idx = staleIndices[offset]
            draft.comboList.items[idx].macros = NutritionDraft(result.nutrition)
            draft.comboList.items[idx].nutritionKey = draft.comboList.items[idx].pairingKey
        }
    }

    /// Merges an AI edit's results back in: ingredients whose name/quantity pairing is unchanged
    /// keep their existing nutrition (skipped by Estimate); anything new or changed comes back
    /// nutrition-blank so Estimate re-queries just those — which also covers a serving-size
    /// change, since scaling invalidates every quantity's pairing at once.
    private func applyComboEdit(_ result: ComboEditResponse) {
        let previousByPairing = Dictionary(
            draft.comboList.items.map { ($0.pairingKey, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        draft.comboList.items = result.comboItems.map { item in
            var merged = ComboItemDraft(item)
            guard let previous = previousByPairing[merged.pairingKey] else { return merged }
            merged.macros = previous.macros
            merged.nutritionKey = previous.nutritionKey
            return merged
        }
        if !result.instructions.isEmpty {
            draft.instructionList.items = result.instructions
        }
        draft.showNutrition = true
        Task { await runEstimate() }
    }
}

// MARK: - Nutrition fields

/// The two-row grid of nutrition text fields. `compact` is the denser
/// variant used inside combo item rows.
private struct NutritionFieldGrid: View {
    @Binding var values: NutritionDraft
    var compact = false

    /// Pinned so empty vs. filled fields can't change the row height (the
    /// intrinsic height differs slightly between the two states), but scaled
    /// with the field font so Dynamic Type still grows it.
    @ScaledMetric(relativeTo: .subheadline) private var compactFieldHeight: CGFloat = 20

    private typealias Field = (label: String, keyPath: WritableKeyPath<NutritionDraft, String>)

    var body: some View {
        VStack(alignment: compact ? .leading : .center, spacing: compact ? 6 : 10) {
            row([("Cal", \.calories), ("Fat (g)", \.fat), ("Pro (g)", \.protein)])
            row([("Carb (g)", \.carbs), ("Fiber (g)", \.fiber), ("Sugar (g)", \.sugar)])
        }
    }

    private func row(_ fields: [Field]) -> some View {
        HStack(spacing: compact ? 6 : 4) {
            ForEach(fields.indices, id: \.self) { index in
                if index > 0 {
                    if compact {
                        Text("|").font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("|").foregroundStyle(.secondary)
                    }
                }
                cell(fields[index])
            }
        }
    }

    @ViewBuilder
    private func cell(_ field: Field) -> some View {
        let text = $values[dynamicMember: field.keyPath]
        if compact {
            VStack(alignment: .leading, spacing: 2) {
                Text(field.label).font(.caption2).foregroundStyle(.secondary).fixedSize()
                TextField("", text: text)
                    .font(.subheadline)
                    .frame(height: compactFieldHeight)
                    .keyboardType(.decimalPad)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(field.label).font(.caption).foregroundStyle(.secondary)
                TextField("", text: text).keyboardType(.decimalPad)
            }
        }
    }
}

// MARK: - Combo items

private struct ComboItemsSection: View {
    @Binding var list: DraftList<ComboItemDraft>
    @Binding var showNutrition: Bool
    let isEstimating: Bool
    let onEstimate: () -> Void

    @FocusState private var focusedIndex: Int?
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true

    private var hasItems: Bool {
        list.items.contains(where: { !$0.name.isEmpty })
    }

    var body: some View {
        Section {
            ForEach(list.items.indices, id: \.self) { index in
                if list.editingIndex == index {
                    editingRow(at: index)
                } else {
                    displayRow(at: index)
                }
            }
            .onMove { list.items.move(fromOffsets: $0, toOffset: $1) }
        } header: {
            HStack {
                Text("Combo Items")
                Spacer()
                if showNutrition && hasItems {
                    Button(action: onEstimate) {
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
                    TextField("Add item…", text: $list.newItem.name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { addItem() }
                    Text("|").foregroundStyle(.secondary)
                    TextField("Qty", text: $list.newItem.quantity)
                        .frame(width: 65)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.leading)
                    Button("Add", action: addItem)
                        .disabled(list.newItem.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if showNutrition {
                    NutritionFieldGrid(values: $list.newItem.macros, compact: true)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func editingRow(at index: Int) -> some View {
        VStack(spacing: 6) {
            HStack {
                TextField("", text: $list.draftItem.name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedIndex, equals: index)
                    .onSubmit { commitEdit(at: index) }
                Text("|").foregroundStyle(.secondary)
                TextField("Qty", text: $list.draftItem.quantity)
                    .frame(width: 65)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.leading)
                Spacer()
                Button { commitEdit(at: index) } label: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
            }
            if showNutrition {
                NutritionFieldGrid(values: $list.draftItem.macros, compact: true)
                    // Overlaid rather than a layout sibling so the
                    // columns keep the same widths whether or not
                    // Clear is showing.
                    .overlay(alignment: .trailing) {
                        if !list.draftItem.nutrition.isEmpty {
                            Button {
                                list.draftItem.macros = NutritionDraft()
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
    }

    private func displayRow(at index: Int) -> some View {
        let item = list.items[index]
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(item.name)
                Spacer()
                if !item.quantity.isEmpty {
                    Text(item.quantity)
                        .foregroundStyle(.secondary)
                }
                Button {
                    list.draftItem = item
                    list.editingIndex = index
                    focusedIndex = index
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 17))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if showNutrition,
               let summary = item.nutrition.summary(labels: ["Cal:", "Fat:", "Pro:", "Carb:", "Fiber:", "Sugar:"], separator: "  ", netCarbsEnabled: netCarbsEnabled) {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                list.items.remove(at: index)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func addItem() {
        var draft = list.newItem.trimmed()
        guard !draft.name.isEmpty else { return }
        draft.nutritionKey = draft.nutrition.isEmpty ? "" : draft.pairingKey
        list.items.append(draft)
        list.newItem = ComboItemDraft()
    }

    private func commitEdit(at index: Int) {
        var draft = list.draftItem.trimmed()
        if !draft.name.isEmpty {
            // Only treat nutrition as freshly confirmed if the name/quantity pairing didn't
            // change in this edit — otherwise carry the old (now-stale) key so Estimate re-checks it.
            let previous = list.items[index]
            draft.nutritionKey = previous.pairingKey == draft.pairingKey
                ? (draft.nutrition.isEmpty ? "" : draft.pairingKey)
                : previous.nutritionKey
            list.items[index] = draft
        }
        list.editingIndex = nil
    }
}

// MARK: - Instructions

private struct InstructionsSection: View {
    @Binding var list: DraftList<String>
    @FocusState private var focusedIndex: Int?

    var body: some View {
        Section("Instructions") {
            ForEach(list.items.indices, id: \.self) { index in
                if list.editingIndex == index {
                    HStack {
                        TextField("", text: $list.draftItem)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focusedIndex, equals: index)
                            .onSubmit { commitEdit(at: index) }
                        Spacer()
                        Button { commitEdit(at: index) } label: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    HStack {
                        Text(list.items[index])
                        Spacer()
                        Button {
                            list.draftItem = list.items[index]
                            list.editingIndex = index
                            focusedIndex = index
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 17))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            list.items.remove(at: index)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .onMove { list.items.move(fromOffsets: $0, toOffset: $1) }
        }
        .environment(\.editMode, .constant(.active))

        Section {
            HStack {
                TextField("Add instruction…", text: $list.newItem)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { addItem() }
                Button("Add", action: addItem)
                    .disabled(list.newItem.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func addItem() {
        let t = list.newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        list.items.append(t)
        list.newItem = ""
    }

    private func commitEdit(at index: Int) {
        let t = list.draftItem.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { list.items[index] = t }
        list.editingIndex = nil
    }
}

// MARK: - Links

private struct EditableLinksSection: View {
    @Binding var list: DraftList<ItemLink>
    @FocusState private var focusedIndex: Int?

    var body: some View {
        Section("Links") {
            ForEach(list.items.indices, id: \.self) { index in
                if list.editingIndex == index {
                    VStack(spacing: 8) {
                        TextField("URL", text: $list.draftItem.url)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .focused($focusedIndex, equals: index)
                            .onSubmit { commitEdit(at: index) }
                        TextField("Title (optional)", text: $list.draftItem.title)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        HStack {
                            Spacer()
                            Button { commitEdit(at: index) } label: {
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
                        Text(list.items[index].title.isEmpty ? list.items[index].url : list.items[index].title)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button {
                            list.draftItem = list.items[index]
                            list.editingIndex = index
                            focusedIndex = index
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 17))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            list.items.remove(at: index)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .onMove { list.items.move(fromOffsets: $0, toOffset: $1) }
        }
        .environment(\.editMode, .constant(.active))

        Section {
            HStack {
                TextField("URL", text: $list.newItem.url)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Text("|").foregroundStyle(.secondary)
                TextField("Title (optional)", text: $list.newItem.title)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Add", action: addItem)
                    .disabled(list.newItem.url.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func addItem() {
        let url = list.newItem.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        list.items.append(ItemLink(title: list.newItem.title.trimmingCharacters(in: .whitespacesAndNewlines), url: url))
        list.newItem = ItemLink()
    }

    private func commitEdit(at index: Int) {
        let url = list.draftItem.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty {
            list.items[index] = ItemLink(title: list.draftItem.title.trimmingCharacters(in: .whitespacesAndNewlines), url: url)
        }
        list.editingIndex = nil
    }
}
