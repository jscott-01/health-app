import SwiftUI

// MARK: - Add

struct AddHealthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = HealthFormDraft()
    @State private var isSaving = false
    @State private var saveError: String?

    let availableTags: [String]
    /// Returns nil once the entry is saved, or why it couldn't be.
    let onAdd: (NewHealthItem) async -> String?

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
                            isSaving = true
                            Task {
                                // The form only closes once the save lands;
                                // a failure leaves everything typed in place.
                                saveError = await onAdd(item)
                                isSaving = false
                                if saveError == nil { dismiss() }
                            }
                        }
                        .disabled(!draft.hasTitle || isSaving)
                    }
                }
                .saveFailureAlert($saveError)
        }
    }
}

// MARK: - Edit

struct EditHealthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HealthFormDraft
    private let source: String
    @State private var isSaving = false
    @State private var saveError: String?

    let availableTags: [String]
    /// Returns nil once the entry is saved, or why it couldn't be.
    let onSave: (NewHealthItem) async -> String?

    init(item: HealthItem, availableTags: [String], onSave: @escaping (NewHealthItem) async -> String?) {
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
                            isSaving = true
                            Task {
                                saveError = await onSave(values)
                                isSaving = false
                                if saveError == nil { dismiss() }
                            }
                        }
                        .disabled(!draft.hasTitle || isSaving)
                    }
                }
                .saveFailureAlert($saveError)
        }
    }
}

private extension View {
    /// Shown over the entry form when a save fails. The form stays open
    /// behind it, so the entry can be saved again once the server responds.
    func saveFailureAlert(_ message: Binding<String?>) -> some View {
        alert(
            "Couldn\u{2019}t Save",
            isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(message.wrappedValue ?? "") Your entry is still here. Try again once the server is reachable.")
        }
    }
}

// MARK: - Editing buffers

/// String-backed editing buffer for the nutrition fields: the form's
/// TextFields need to hold in-progress text (like a trailing ".") that a
/// numeric model can't represent. Converted to/from `Nutrition` at the form
/// boundary. Adding a nutrition element means adding it here, to `Nutrition`,
/// and to `NutritionFieldGrid` — the rest of the form follows.
struct NutritionDraft: Hashable {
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
/// boundary. Internal rather than private so the tests can reach it.
struct ComboItemDraft: Hashable {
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

// Committing an inline edit lives on the list itself so the rows and the
// save path share it: an edit still open when the form is saved is kept,
// not dropped.
extension DraftList where Item == ComboItemDraft {
    mutating func commitEdit() {
        guard let index = editingIndex else { return }
        editingIndex = nil
        guard items.indices.contains(index) else { return }
        var draft = draftItem.trimmed()
        guard !draft.name.isEmpty else { return }
        // Only treat nutrition as freshly confirmed if the name/quantity pairing didn't
        // change in this edit — otherwise carry the old (now-stale) key so Estimate re-checks it.
        let previous = items[index]
        draft.nutritionKey = previous.pairingKey == draft.pairingKey
            ? (draft.nutrition.isEmpty ? "" : draft.pairingKey)
            : previous.nutritionKey
        items[index] = draft
    }

    /// Fills in the nutrition estimated for `targets`. The rows stay editable
    /// while the estimate is out, so by now they may have been deleted,
    /// reordered or changed. Each result goes to a row that still has the name
    /// and quantity it was estimated for and still needs nutrition, not to the
    /// position that row started at.
    mutating func applyEstimates(_ estimates: [Nutrition], for targets: [ComboItemDraft]) {
        for (target, estimate) in zip(targets, estimates) {
            guard let index = items.firstIndex(where: {
                $0.pairingKey == target.pairingKey
                    && ($0.nutrition.isEmpty || $0.nutritionKey != $0.pairingKey)
            }) else { continue }
            let previous = items[index]
            items[index].macros = NutritionDraft(estimate)
            items[index].nutritionKey = previous.pairingKey
            // A row opened during the estimate holds a copy from before it,
            // which would replace the result when the row closes. Values typed
            // there, or a new name or quantity, are left alone.
            if editingIndex == index, draftItem.macros == previous.macros,
               draftItem.trimmed().pairingKey == previous.trimmed().pairingKey {
                draftItem.macros = items[index].macros
            }
        }
    }
}

private extension DraftList where Item == String {
    mutating func commitEdit() {
        guard let index = editingIndex else { return }
        editingIndex = nil
        guard items.indices.contains(index) else { return }
        let text = draftItem.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { items[index] = text }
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
    /// A combo's source link, edited as one URL field. It stands for the
    /// first stored link; `links` holds what the record had when the form
    /// opened so anything the form doesn't show is saved back unchanged.
    var sourceURL = ""
    private var links: [ItemLink] = []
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
        links = item.links
        sourceURL = item.links.first?.url ?? ""
        tags = item.tags
    }

    var hasTitle: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Items have no link field, so their stored links pass through as-is.
    /// For combos the field replaces the first link: an unchanged URL keeps
    /// its stored title, a new one is labelled like an imported source, and
    /// clearing the field removes it. Any further links are kept.
    private var linksToSave: [ItemLink] {
        guard category == "Combo" else { return links }
        let url = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = Array(links.dropFirst())
        guard !url.isEmpty else { return rest }
        if let first = links.first, first.url == url { return links }
        return [ItemLink(title: "Recipe Source", url: url)] + rest
    }

    /// The payload to send. Fields that don't apply to the current category
    /// are blanked rather than sent stale (an Item has no combo items; a
    /// Combo's own nutrition lives on its items).
    func newHealthItem(title: String, source: String) -> NewHealthItem {
        let isItem = category == "Item"
        let isCombo = category == "Combo"
        let n = macros.nutrition
        // Include a row edit that is still open rather than saving the
        // text it had before.
        var comboList = comboList
        comboList.commitEdit()
        var instructionList = instructionList
        instructionList.commitEdit()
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
            links: linksToSave,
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
    /// Why the last nutrition estimate failed, shown as an alert. Without
    /// it a failed estimate looked the same as one still loading.
    @State private var estimateError: String?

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
                Section("Source Link") {
                    TextField("Recipe URL", text: $draft.sourceURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
            }

            if draft.category == "Item" {
                Section {
                    TextField("Description", text: $draft.itemDescription, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                itemNutritionSection
            }

            tagsSection
        }
        .sheet(isPresented: $showingGenerate) {
            ComboGenerateView { result in
                if !draft.hasTitle {
                    draft.title = result.title
                }
                draft.comboList.items = result.comboItems.map(ComboItemDraft.init)
                draft.instructionList.items = result.instructions
                if let source = result.links.first {
                    draft.sourceURL = source.url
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
        .alert(
            "Couldn\u{2019}t Estimate",
            isPresented: Binding(get: { estimateError != nil }, set: { if !$0 { estimateError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(estimateError ?? "") Nothing was changed.")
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
                if draft.category == "Combo" {
                    Button {
                        // Finish any open row first, so the AI works from
                        // (and then replaces) what is on screen.
                        draft.comboList.commitEdit()
                        draft.instructionList.commitEdit()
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
        do {
            guard let result = try await APIService.estimateNutrition(for: [item]).first else { return }
            draft.macros = NutritionDraft(result.nutrition)
            itemNutritionKey = name
        } catch {
            estimateError = error.localizedDescription
        }
    }

    private func runEstimate() async {
        // An open row would otherwise overwrite its new estimate with the
        // values it had when it was opened.
        draft.comboList.commitEdit()
        let staleIndices = draft.comboList.items.indices.filter { idx in
            let item = draft.comboList.items[idx]
            return item.nutrition.isEmpty || item.nutritionKey != item.pairingKey
        }
        guard !staleIndices.isEmpty else { return }

        isEstimating = true
        defer { isEstimating = false }
        let targets = staleIndices.map { draft.comboList.items[$0] }
        let results: [NutritionResult]
        do {
            results = try await APIService.estimateNutrition(for: targets.map(\.comboItem))
        } catch {
            estimateError = error.localizedDescription
            return
        }
        draft.comboList.applyEstimates(results.map(\.nutrition), for: targets)
    }

    /// Merges an AI edit's results back in: ingredients whose name/quantity pairing is unchanged
    /// keep their existing nutrition (skipped by Estimate); anything new or changed comes back
    /// nutrition-blank so Estimate re-queries just those — which also covers a serving-size
    /// change, since scaling invalidates every quantity's pairing at once.
    private func applyComboEdit(_ result: ComboEditResponse) {
        // The server rejects an edit that comes back without ingredients;
        // this keeps the existing list if one ever gets through anyway.
        guard !result.comboItems.isEmpty else { return }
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

/// The two-row grid of nutrition text fields, shared by the item form, the
/// combo item rows and the calendar's one-off meal form.
struct NutritionFieldGrid: View {
    @Binding var values: NutritionDraft

    private typealias Field = (label: String, keyPath: WritableKeyPath<NutritionDraft, String>)

    var body: some View {
        VStack(spacing: 10) {
            row([("Cal", \.calories), ("Fat (g)", \.fat), ("Pro (g)", \.protein)])
            row([("Carb (g)", \.carbs), ("Fiber (g)", \.fiber), ("Sugar (g)", \.sugar)])
        }
    }

    private func row(_ fields: [Field]) -> some View {
        HStack(spacing: 4) {
            ForEach(fields.indices, id: \.self) { index in
                if index > 0 {
                    Text("|").foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(fields[index].label).font(.caption).foregroundStyle(.secondary)
                    TextField("", text: $values[dynamicMember: fields[index].keyPath])
                        .keyboardType(.decimalPad)
                }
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
        // With no items yet, the title sits directly on the add row's
        // section so the gap matches every other titled section; an empty
        // list section would add a second section's worth of space. The add
        // row's section stays in place either way, so it keeps focus when
        // the first item is added.
        if !list.items.isEmpty {
            Section {
                ForEach(list.items.indices, id: \.self) { index in
                    if list.editingIndex == index {
                        editingRow(at: index)
                    } else {
                        displayRow(at: index)
                    }
                }
                .onMove {
                    // An open edit is tracked by position: finish it before
                    // the rows shift under it.
                    list.commitEdit()
                    list.items.move(fromOffsets: $0, toOffset: $1)
                }
            } header: {
                header
            }
            .environment(\.editMode, .constant(.active))
        }

        Section {
            addRow
        } header: {
            if list.items.isEmpty {
                header
            }
        }
    }

    private var header: some View {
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

    private var addRow: some View {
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
                NutritionFieldGrid(values: $list.newItem.macros)
                    .padding(.top, 4)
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
                    .onSubmit { commitEdit(at: index) }
                Spacer()
                Button { commitEdit(at: index) } label: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Done")
            }
            if showNutrition {
                NutritionFieldGrid(values: $list.draftItem.macros)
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
            }
            if showNutrition,
               let summary = item.nutrition.summary(labels: ["Cal:", "Fat:", "Pro:", "Carb:", "Fiber:", "Sugar:"], separator: "  ", netCarbsEnabled: netCarbsEnabled, exact: true) {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        // A tap anywhere on the row starts an edit.
        .contentShape(Rectangle())
        .onTapGesture { beginEdit(at: index) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Edits this item")
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                list.commitEdit()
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

    private func beginEdit(at index: Int) {
        // Keep an edit already in progress on another row rather than
        // discarding it when this one opens.
        if let current = list.editingIndex, current != index { commitEdit(at: current) }
        list.draftItem = list.items[index]
        list.editingIndex = index
        focusedIndex = index
    }

    private func commitEdit(at index: Int) {
        guard list.editingIndex == index else { return }
        list.commitEdit()
    }
}

// MARK: - Instructions

private struct InstructionsSection: View {
    @Binding var list: DraftList<String>
    @FocusState private var focusedIndex: Int?

    var body: some View {
        // Same arrangement as the combo items: the title moves onto the add
        // row's section while the list is empty.
        if !list.items.isEmpty {
            listSection
        }

        Section {
            HStack {
                TextField("Add instruction…", text: $list.newItem)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { addItem() }
                Button("Add", action: addItem)
                    .disabled(list.newItem.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            if list.items.isEmpty {
                Text("Instructions")
            }
        }
    }

    private var listSection: some View {
        Section("Instructions") {
            ForEach(list.items.indices, id: \.self) { index in
                if list.editingIndex == index {
                    HStack {
                        // Vertical axis so a long step wraps as it does
                        // when displayed, instead of scrolling sideways.
                        TextField("", text: $list.draftItem, axis: .vertical)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focusedIndex, equals: index)
                            .onSubmit { commitEdit(at: index) }
                            // A wrapping field can take Return as a line
                            // break; a step is one paragraph, so Return
                            // commits here as well.
                            .onChange(of: list.draftItem) { _, new in
                                guard list.editingIndex == index, new.contains("\n") else { return }
                                list.draftItem = new.replacingOccurrences(of: "\n", with: " ")
                                commitEdit(at: index)
                            }
                        Spacer()
                        Button { commitEdit(at: index) } label: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Done")
                    }
                } else {
                    HStack {
                        Text(list.items[index])
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { beginEdit(at: index) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Edits this instruction")
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            list.commitEdit()
                            list.items.remove(at: index)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .onMove {
                list.commitEdit()
                list.items.move(fromOffsets: $0, toOffset: $1)
            }
        }
        .environment(\.editMode, .constant(.active))
    }

    private func addItem() {
        let t = list.newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        list.items.append(t)
        list.newItem = ""
    }

    private func beginEdit(at index: Int) {
        // Keep an edit already in progress on another row rather than
        // discarding it when this one opens.
        if let current = list.editingIndex, current != index { commitEdit(at: current) }
        list.draftItem = list.items[index]
        list.editingIndex = index
        focusedIndex = index
    }

    private func commitEdit(at index: Int) {
        guard list.editingIndex == index else { return }
        list.commitEdit()
    }
}
