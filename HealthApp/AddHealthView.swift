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
    @State private var comboItems: [ComboItem] = []
    @State private var showNutrition = true
    @State private var newComboItem = ComboItem(name: "")
    @State private var editingComboIndex: Int? = nil
    @State private var draftComboItem = ComboItem(name: "")
    @FocusState private var focusedComboIndex: Int?
    @State private var instructions: [String] = []
    @State private var newInstruction = ""
    @State private var editingInstructionIndex: Int? = nil
    @State private var draftInstruction = ""
    @FocusState private var focusedInstructionIndex: Int?
    @State private var links: [ItemLink] = []
    @State private var newLink = ItemLink()
    @State private var editingLinkIndex: Int? = nil
    @State private var draftLink = ItemLink()
    @FocusState private var focusedLinkIndex: Int?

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
                comboItems: $comboItems,
                showNutrition: $showNutrition,
                newComboItem: $newComboItem,
                editingComboIndex: $editingComboIndex,
                draftComboItem: $draftComboItem,
                focusedComboIndex: $focusedComboIndex,
                instructions: $instructions,
                newInstruction: $newInstruction,
                editingInstructionIndex: $editingInstructionIndex,
                draftInstruction: $draftInstruction,
                focusedInstructionIndex: $focusedInstructionIndex,
                links: $links,
                newLink: $newLink,
                editingLinkIndex: $editingLinkIndex,
                draftLink: $draftLink,
                focusedLinkIndex: $focusedLinkIndex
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
                            calories: category == "Item" ? calories : "",
                            fat: category == "Item" ? fat : "",
                            protein: category == "Item" ? protein : "",
                            carbs: category == "Item" ? carbs : "",
                            comboItems: category == "Combo" ? comboItems : [],
                            instructions: category == "Combo" ? instructions : [],
                            links: links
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
    @State private var comboItems: [ComboItem]
    @State private var showNutrition: Bool
    @State private var newComboItem = ComboItem(name: "")
    @State private var editingComboIndex: Int? = nil
    @State private var draftComboItem = ComboItem(name: "")
    @FocusState private var focusedComboIndex: Int?
    @State private var instructions: [String]
    @State private var newInstruction = ""
    @State private var editingInstructionIndex: Int? = nil
    @State private var draftInstruction = ""
    @FocusState private var focusedInstructionIndex: Int?
    @State private var links: [ItemLink]
    @State private var newLink = ItemLink()
    @State private var editingLinkIndex: Int? = nil
    @State private var draftLink = ItemLink()
    @FocusState private var focusedLinkIndex: Int?

    let onSave: (String, String, Set<String>, Bool, String, Bool, String, String, String, String, [ComboItem], [String], [ItemLink]) async -> Void

    init(item: HealthItem, onSave: @escaping (String, String, Set<String>, Bool, String, Bool, String, String, String, String, [ComboItem], [String], [ItemLink]) async -> Void) {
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
        _calories       = State(initialValue: item.calories)
        _fat            = State(initialValue: item.fat)
        _protein        = State(initialValue: item.protein)
        _carbs       = State(initialValue: item.carbs)
        _comboItems     = State(initialValue: item.comboItems)
        _showNutrition  = State(initialValue: item.showNutrition)
        _instructions   = State(initialValue: item.instructions)
        _links          = State(initialValue: item.links)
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
                comboItems: $comboItems,
                showNutrition: $showNutrition,
                newComboItem: $newComboItem,
                editingComboIndex: $editingComboIndex,
                draftComboItem: $draftComboItem,
                focusedComboIndex: $focusedComboIndex,
                instructions: $instructions,
                newInstruction: $newInstruction,
                editingInstructionIndex: $editingInstructionIndex,
                draftInstruction: $draftInstruction,
                focusedInstructionIndex: $focusedInstructionIndex,
                links: $links,
                newLink: $newLink,
                editingLinkIndex: $editingLinkIndex,
                draftLink: $draftLink,
                focusedLinkIndex: $focusedLinkIndex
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
                        Task {
                            await onSave(
                                t, category, selectedMeals,
                                staple,
                                category == "Item" ? itemDescription : "",
                                category == "Combo" ? showNutrition : false,
                                category == "Item" ? calories : "",
                                category == "Item" ? fat : "",
                                category == "Item" ? protein : "",
                                category == "Item" ? carbs : "",
                                category == "Combo" ? comboItems : [],
                                category == "Combo" ? instructions : [],
                                links
                            )
                            dismiss()
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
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
    @Binding var comboItems: [ComboItem]
    @Binding var showNutrition: Bool
    @Binding var newComboItem: ComboItem
    @Binding var editingComboIndex: Int?
    @Binding var draftComboItem: ComboItem
    var focusedComboIndex: FocusState<Int?>.Binding
    @Binding var instructions: [String]
    @Binding var newInstruction: String
    @Binding var editingInstructionIndex: Int?
    @Binding var draftInstruction: String
    var focusedInstructionIndex: FocusState<Int?>.Binding
    @Binding var links: [ItemLink]
    @Binding var newLink: ItemLink
    @Binding var editingLinkIndex: Int?
    @Binding var draftLink: ItemLink
    var focusedLinkIndex: FocusState<Int?>.Binding

    @State private var isEstimating = false
    @State private var isItemEstimating = false
    @State private var showingGenerate = false

    private let meals = ["Breakfast", "Lunch", "Dinner", "Snack"]

    var body: some View {
        Form {
            Section {
                TextField("Title", text: $title)
                    .submitLabel(.done)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Picker("Category", selection: $category) {
                    Text("Item").tag("Item")
                    Text("Combo").tag("Combo")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Section {
                Button { staple.toggle() } label: {
                    HStack {
                        Text("Staple")
                        Spacer()
                        Image(systemName: staple ? "checkmark.square.fill" : "square")
                            .foregroundStyle(staple ? .blue : .secondary)
                    }
                }
                .foregroundStyle(.primary)
            }

            Section("Meals") {
                ForEach(meals, id: \.self) { meal in
                    Button {
                        if selectedMeals.contains(meal) { selectedMeals.remove(meal) }
                        else { selectedMeals.insert(meal) }
                    } label: {
                        HStack {
                            Text(meal)
                            Spacer()
                            Image(systemName: selectedMeals.contains(meal) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(selectedMeals.contains(meal) ? .blue : .secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }

            if category == "Combo" {
                Section {
                    Button {
                        showingGenerate = true
                    } label: {
                        Label("Generate with AI", systemImage: "wand.and.stars")
                    }
                }

                Section {
                    ForEach(comboItems.indices, id: \.self) { index in
                        if editingComboIndex == index {
                            VStack(spacing: 6) {
                                HStack {
                                    TextField("", text: $draftComboItem.name)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .focused(focusedComboIndex, equals: index)
                                        .onSubmit { commitComboEdit(at: index) }
                                    Text("|").foregroundStyle(.secondary)
                                    TextField("Qty", text: $draftComboItem.quantity)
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
                                    HStack(spacing: 4) {
                                        TextField("Cal", text: $draftComboItem.calories)
                                            .frame(width: 48)
                                            .keyboardType(.decimalPad)
                                        Text("|").foregroundStyle(.secondary)
                                        TextField("Fat (g)", text: $draftComboItem.fat)
                                            .frame(width: 48)
                                            .keyboardType(.decimalPad)
                                        Text("|").foregroundStyle(.secondary)
                                        TextField("Pro (g)", text: $draftComboItem.protein)
                                            .frame(width: 48)
                                            .keyboardType(.decimalPad)
                                        Text("|").foregroundStyle(.secondary)
                                        TextField("Carbs (g)", text: $draftComboItem.carbs)
                                            .frame(width: 56)
                                            .keyboardType(.decimalPad)
                                        Spacer()
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(comboItems[index].name)
                                    Spacer()
                                    if !comboItems[index].quantity.isEmpty {
                                        Text(comboItems[index].quantity)
                                            .foregroundStyle(.secondary)
                                    }
                                    Button {
                                        draftComboItem = comboItems[index]
                                        editingComboIndex = index
                                        focusedComboIndex.wrappedValue = index
                                    } label: {
                                        Image(systemName: "pencil")
                                            .font(.system(size: 17))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                if showNutrition {
                                    let item = comboItems[index]
                                    let parts = [
                                        item.calories.isEmpty ? nil : "Cal: \(item.calories)",
                                        item.fat.isEmpty      ? nil : "Fat: \(item.fat)",
                                        item.protein.isEmpty  ? nil : "Pro: \(item.protein)",
                                        item.carbs.isEmpty ? nil : "Carbs: \(item.carbs)"
                                    ].compactMap { $0 }
                                    if !parts.isEmpty {
                                        Text(parts.joined(separator: "  "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    comboItems.remove(at: index)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .onMove { comboItems.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    HStack {
                        Text("Combo Items")
                        Spacer()
                        if showNutrition && comboItems.contains(where: { !$0.name.isEmpty }) {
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
                            TextField("Add item…", text: $newComboItem.name)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onSubmit { addComboItem() }
                            Text("|").foregroundStyle(.secondary)
                            TextField("Qty", text: $newComboItem.quantity)
                                .frame(width: 65)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .multilineTextAlignment(.leading)
                            Button("Add", action: addComboItem)
                                .disabled(newComboItem.name.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if showNutrition {
                            HStack(spacing: 4) {
                                TextField("Cal", text: $newComboItem.calories)
                                    .frame(width: 48)
                                    .keyboardType(.decimalPad)
                                Text("|").foregroundStyle(.secondary)
                                TextField("Fat (g)", text: $newComboItem.fat)
                                    .frame(width: 48)
                                    .keyboardType(.decimalPad)
                                Text("|").foregroundStyle(.secondary)
                                TextField("Pro (g)", text: $newComboItem.protein)
                                    .frame(width: 48)
                                    .keyboardType(.decimalPad)
                                Text("|").foregroundStyle(.secondary)
                                TextField("Carbs (g)", text: $newComboItem.carbs)
                                    .frame(width: 56)
                                    .keyboardType(.decimalPad)
                                Spacer()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Instructions") {
                    ForEach(instructions.indices, id: \.self) { index in
                        if editingInstructionIndex == index {
                            HStack {
                                TextField("", text: $draftInstruction)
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
                                Text(instructions[index])
                                Spacer()
                                Button {
                                    draftInstruction = instructions[index]
                                    editingInstructionIndex = index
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
                                    instructions.remove(at: index)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .onMove { instructions.move(fromOffsets: $0, toOffset: $1) }
                }
                .environment(\.editMode, .constant(.active))

                Section {
                    HStack {
                        TextField("Add instruction…", text: $newInstruction)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { addInstruction() }
                        Button("Add", action: addInstruction)
                            .disabled(newInstruction.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }

            if category == "Item" {
                Section {
                    TextField("Description (optional)", text: $itemDescription)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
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
                        Text("|").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Carbs (g)").font(.caption).foregroundStyle(.secondary)
                            TextField("", text: $carbs).keyboardType(.decimalPad)
                        }
                    }
                } header: {
                    HStack {
                        Text("Nutrition")
                        Spacer().frame(width: 12)
                        let hasNutrition = !calories.isEmpty || !fat.isEmpty || !protein.isEmpty || !carbs.isEmpty
                        if hasNutrition {
                            Button {
                                calories = ""; fat = ""; protein = ""; carbs = ""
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
                ForEach(links.indices, id: \.self) { index in
                    if editingLinkIndex == index {
                        VStack(spacing: 8) {
                            TextField("URL", text: $draftLink.url)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .focused(focusedLinkIndex, equals: index)
                                .onSubmit { commitLinkEdit(at: index) }
                            TextField("Title (optional)", text: $draftLink.title)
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
                            Text(links[index].title.isEmpty ? links[index].url : links[index].title)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                draftLink = links[index]
                                editingLinkIndex = index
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
                                links.remove(at: index)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .onMove { links.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))

            Section {
                HStack {
                    TextField("URL", text: $newLink.url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Text("|").foregroundStyle(.secondary)
                    TextField("Title (optional)", text: $newLink.title)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Add", action: addLink)
                        .disabled(newLink.url.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .sheet(isPresented: $showingGenerate) {
            ComboGenerateView { result in
                if title.trimmingCharacters(in: .whitespaces).isEmpty {
                    title = result.title
                }
                comboItems = result.comboItems
                instructions = result.instructions
                for link in result.links where !links.contains(where: { $0.url == link.url }) {
                    links.append(link)
                }
                if result.comboItems.contains(where: {
                    !$0.calories.isEmpty || !$0.fat.isEmpty || !$0.protein.isEmpty || !$0.carbs.isEmpty
                }) {
                    showNutrition = true
                }
            }
        }
    }

    private func addLink() {
        let url = newLink.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        links.append(ItemLink(title: newLink.title.trimmingCharacters(in: .whitespacesAndNewlines), url: url))
        newLink = ItemLink()
    }

    private func commitLinkEdit(at index: Int) {
        let url = draftLink.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty {
            links[index] = ItemLink(title: draftLink.title.trimmingCharacters(in: .whitespacesAndNewlines), url: url)
        }
        editingLinkIndex = nil
    }

    private func addComboItem() {
        let name = newComboItem.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        comboItems.append(ComboItem(
            name: name,
            quantity: newComboItem.quantity.trimmingCharacters(in: .whitespacesAndNewlines),
            calories: newComboItem.calories.trimmingCharacters(in: .whitespacesAndNewlines),
            fat: newComboItem.fat.trimmingCharacters(in: .whitespacesAndNewlines),
            protein: newComboItem.protein.trimmingCharacters(in: .whitespacesAndNewlines),
            carbs: newComboItem.carbs.trimmingCharacters(in: .whitespacesAndNewlines)
        ))
        newComboItem = ComboItem(name: "")
    }

    private func commitComboEdit(at index: Int) {
        let name = draftComboItem.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            comboItems[index] = ComboItem(
                name: name,
                quantity: draftComboItem.quantity.trimmingCharacters(in: .whitespacesAndNewlines),
                calories: draftComboItem.calories.trimmingCharacters(in: .whitespacesAndNewlines),
                fat: draftComboItem.fat.trimmingCharacters(in: .whitespacesAndNewlines),
                protein: draftComboItem.protein.trimmingCharacters(in: .whitespacesAndNewlines),
                carbs: draftComboItem.carbs.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        editingComboIndex = nil
    }

    private func addInstruction() {
        let t = newInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        instructions.append(t)
        newInstruction = ""
    }

    private func commitInstructionEdit(at index: Int) {
        let t = draftInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { instructions[index] = t }
        editingInstructionIndex = nil
    }

    private func runItemEstimate() async {
        isItemEstimating = true
        defer { isItemEstimating = false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let item = ComboItem(name: name)
        guard let results = try? await APIService.estimateNutrition(for: [item]),
              let result = results.first else { return }
        calories = result.calories
        fat = result.fat
        protein = result.protein
        carbs = result.carbs
    }

    private func runEstimate() async {
        isEstimating = true
        defer { isEstimating = false }
        guard let results = try? await APIService.estimateNutrition(for: comboItems) else { return }
        for (idx, result) in results.enumerated() {
            guard idx < comboItems.count else { break }
            comboItems[idx].calories = result.calories
            comboItems[idx].fat = result.fat
            comboItems[idx].protein = result.protein
            comboItems[idx].carbs = result.carbs
        }
    }
}
