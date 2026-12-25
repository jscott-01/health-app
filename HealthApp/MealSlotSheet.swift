import PhotosUI
import SwiftUI
import UIKit

// The sheet a meal slot opens: its totals and contents, select-and-delete
// editing, and the three ways to add (food list, photo, description).

/// Lets a slot key drive `.sheet(item:)` for the slot sheet.
extension MealSlotKey: Identifiable {
    var id: MealSlotKey { self }
}

/// One meal slot, opened by tapping it in the read-only grid: see what it
/// holds, edit or remove it, and add more — from the food list, or as a
/// one-off meal described in text or shown in a photo. Edits go straight to
/// the coordinator, whose didSet hooks save them.
struct MealSlotSheet: View {
    let slot: MealSlotKey

    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @EnvironmentObject private var viewModel: HealthViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @State private var describeText = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var showingPhotoLibrary = false
    /// The sheet's own edit session: rows become selectable and the toolbar
    /// offers Remove for whatever is selected. Removals can be undone from
    /// the calendar's Edit mode, like any other slot change.
    @State private var isSelecting = false
    @State private var selectedFoods = Set<Int>()
    @State private var selectedEntries = Set<String>()

    private var selectionCount: Int { selectedFoods.count + selectedEntries.count }

    /// A picked or taken photo waiting to be sent, alone or with a note.
    @State private var attachedPhoto: Data?
    @State private var isEstimating = false
    @State private var addError: String?
    /// A failed estimate, shown as an alert. The footer under the describe
    /// field carries `addError` too, but at the sheet's resting height that
    /// footer is below the fold, so on its own a failure went unseen.
    @State private var estimateFailure: String?

    private var canSend: Bool { attachedPhoto != nil || !trimmedDescription.isEmpty }

    private var trimmedDescription: String { describeText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var foods: [(health: HealthItem, quantity: Double)] {
        coordinator.contents(of: slot).foods
            .compactMap { id, quantity in viewModel.foodsByID[id].map { (health: $0, quantity: quantity) } }
            .sorted { $0.health.title.localizedCaseInsensitiveCompare($1.health.title) == .orderedAscending }
    }

    private var entries: [MealEntry] { coordinator.contents(of: slot).entries }

    private var nutrition: Nutrition {
        var calories = 0.0, fat = 0.0, protein = 0.0, carbs = 0.0, fiber = 0.0, sugar = 0.0
        for food in foods {
            let totals = food.health.nutritionTotals
            calories += totals.calories * food.quantity
            fat += totals.fat * food.quantity
            protein += totals.protein * food.quantity
            carbs += totals.carbs * food.quantity
            fiber += totals.fiber * food.quantity
            sugar += totals.sugar * food.quantity
        }
        for entry in entries {
            calories += entry.calories ?? 0
            fat += entry.fat ?? 0
            protein += entry.protein ?? 0
            carbs += entry.carbs ?? 0
            fiber += entry.fiber ?? 0
            sugar += entry.sugar ?? 0
        }
        return Nutrition(calories: calories, fat: fat, protein: protein, carbs: carbs, fiber: fiber, sugar: sugar)
    }

    private var title: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return "\(formatter.string(from: slot.date)) · Meal \(slot.index + 1)"
    }

    var body: some View {
        NavigationStack {
            List {
                // The meal's totals lead, above what it's made of. An empty
                // slot shows them as zeros rather than a placeholder line.
                Section("Nutrition") {
                    NutritionDisplayGrid(nutrition: nutrition, netCarbsEnabled: netCarbsEnabled, filled: false)
                }

                if !foods.isEmpty || !entries.isEmpty {
                Section {
                    ForEach(foods, id: \.health.id) { food in
                        if isSelecting {
                            selectableRow(isSelected: selectedFoods.contains(food.health.id)) {
                                toggle(food.health.id, in: &selectedFoods)
                            } content: {
                                HStack {
                                    Text(food.health.title)
                                    Spacer()
                                    Text(QuantityMath.formatAsFraction(food.quantity))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            MealSlotFoodRow(title: food.health.title, quantity: food.quantity) { quantity in
                                coordinator.updateSlot(slot) { $0.foods[food.health.id] = quantity }
                            } beforeFirstChange: {
                                coordinator.snapshotCalendarState()
                            }
                        }
                    }
                    .onDelete { offsets in
                        removeFoods(offsets.map { foods[$0].health.id })
                    }
                    ForEach(entries) { entry in
                        if isSelecting {
                            selectableRow(isSelected: selectedEntries.contains(entry.id)) {
                                toggle(entry.id, in: &selectedEntries)
                            } content: {
                                entryLabel(entry)
                            }
                        } else {
                            NavigationLink {
                                MealEntryForm(existing: entry) { saveEntry($0) }
                            } label: {
                                entryLabel(entry)
                            }
                        }
                    }
                    .onDelete { offsets in
                        removeEntries(Set(offsets.map { entries[$0].id }))
                    }
                }
                }

                Section {
                    // Hands over to the Food tab's own selection view (search,
                    // filters, per-food quantities) with this slot as the target.
                    Button {
                        dismiss()
                        coordinator.beginRecording(for: slot)
                    } label: {
                        Label("From Food List", systemImage: "fork.knife")
                            .foregroundStyle(.primary)
                    }
                } header: {
                    Text("Add")
                }
                .listSectionSpacing(.compact)
                .disabled(isEstimating)

                // The three ways to add each get their own pill. The photo
                // pill holds two buttons; borderless style keeps each half
                // its own tap target instead of the row firing both. A photo
                // attaches to the describe pill below rather than sending,
                // so a note can go with it whichever is entered first.
                Section {
                    HStack(spacing: 0) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button {
                                showingCamera = true
                            } label: {
                                Label("Take Photo", systemImage: "camera")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            Divider()
                                .padding(.trailing, 14)
                        }
                        Button {
                            showingPhotoLibrary = true
                        } label: {
                            Label("Choose Photo", systemImage: "photo")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.borderless)
                }
                .listSectionSpacing(.compact)
                .disabled(isEstimating)

                Section {
                    if let attachedPhoto {
                        HStack(spacing: 10) {
                            if let image = UIImage(data: attachedPhoto) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 36, height: 36)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            Text("Photo attached")
                            Spacer()
                            Button {
                                self.attachedPhoto = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove photo")
                        }
                    }
                    HStack {
                        Label {
                            TextField(attachedPhoto == nil ? "Describe a food" : "Description (optional)", text: $describeText)
                                .autocorrectionDisabled()
                                .submitLabel(.send)
                                .onSubmit { send() }
                        } icon: {
                            Image(systemName: "text.bubble")
                        }
                        if isEstimating {
                            ProgressView()
                        } else if canSend {
                            Button {
                                send()
                            } label: {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Estimate and add")
                        }
                    }
                } footer: {
                    if let addError {
                        Text(addError)
                            .foregroundStyle(.red)
                    } else {
                        Text(attachedPhoto == nil
                            ? "AI names the food and estimates its nutrition. Tap the result to adjust."
                            : "Tap the arrow to estimate from the photo. A description is optional, e.g. \u{201C}half the plate\u{201D}.")
                    }
                }
                .listSectionSpacing(.compact)
                .disabled(isEstimating)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Edit makes the rows selectable for Remove; swipe-to-remove
                // alone gives no visible hint that foods can be taken out.
                ToolbarItem(placement: .topBarLeading) {
                    // A hand-rolled EditButton that ends with a checkmark (the
                    // system's standard confirm look: white on a blue circle),
                    // so the sheet never shows two "Done"s side by side.
                    if isSelecting {
                        Button {
                            endSelecting()
                        } label: {
                            Image(systemName: "checkmark")
                                .accessibilityLabel("Finish editing")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                    } else if !foods.isEmpty || !entries.isEmpty {
                        Button("Edit") {
                            withAnimation { isSelecting = true }
                        }
                        .fontWeight(.regular)
                    }
                }
                // While editing, Remove takes Done's place; the checkmark
                // ends the session and brings Done back. (A plain trailing
                // item rather than .confirmationAction, which renders bold.)
                ToolbarItem(placement: .topBarTrailing) {
                    if isSelecting {
                        Button(role: .destructive) {
                            removeSelected()
                        } label: {
                            Text(selectionCount == 0 ? "Delete" : "Delete (\(selectionCount))")
                        }
                        .disabled(selectionCount == 0)
                    } else {
                        Button("Done") { dismiss() }
                            .fontWeight(.regular)
                    }
                }
            }
        }
        // A little taller than .medium so the empty state (nutrition, the
        // three add pills and the footer) fits without scrolling.
        .presentationDetents([.fraction(0.6), .large])
        .alert(
            "Couldn\u{2019}t Estimate",
            isPresented: Binding(get: { estimateFailure != nil }, set: { if !$0 { estimateFailure = nil } })
        ) {
            Button("OK", role: .cancel) { estimateFailure = nil }
        } message: {
            Text(estimateFailure ?? "")
        }
        .photosPicker(isPresented: $showingPhotoLibrary, selection: $selectedPhoto, matching: .images)
        .fullScreenCover(isPresented: $showingCamera) {
            CameraCaptureView { data in
                attach(compressedJPEG(from: data))
            }
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            selectedPhoto = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    addError = "Couldn't load that photo."
                    return
                }
                attach(compressedJPEG(from: data))
            }
        }
    }

    private func entryLabel(_ entry: MealEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.name)
            if let summary = entry.nutrition.summary(netCarbsEnabled: netCarbsEnabled) {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// A row in the edit session: a selection circle, and the whole row
    /// toggles it.
    private func selectableRow<Content: View>(
        isSelected: Bool,
        toggle: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? Color.blue : Color.secondary.opacity(0.5))
            content()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggle<ID: Hashable>(_ id: ID, in selection: inout Set<ID>) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    /// Removes everything selected as one change (one step of the
    /// calendar's undo), then ends the edit session.
    private func removeSelected() {
        guard selectionCount > 0 else { return }
        coordinator.snapshotCalendarState()
        withAnimation {
            coordinator.updateSlot(slot) { contents in
                selectedFoods.forEach { contents.foods[$0] = nil }
                contents.entries.removeAll { selectedEntries.contains($0.id) }
            }
        }
        endSelecting()
    }

    private func removeFoods(_ ids: [Int]) {
        coordinator.snapshotCalendarState()
        coordinator.updateSlot(slot) { contents in ids.forEach { contents.foods[$0] = nil } }
    }

    private func removeEntries(_ ids: Set<String>) {
        coordinator.snapshotCalendarState()
        coordinator.updateSlot(slot) { $0.entries.removeAll { ids.contains($0.id) } }
    }

    private func endSelecting() {
        withAnimation { isSelecting = false }
        selectedFoods.removeAll()
        selectedEntries.removeAll()
    }

    private func attach(_ photo: Data) {
        attachedPhoto = photo
        addError = nil
    }

    private func send() {
        guard canSend, !isEstimating else { return }
        Task { await estimateAndAdd() }
    }

    /// Estimates a one-off entry from the attached photo and/or whatever is
    /// typed in the describe field, and adds it to the slot. If the estimate
    /// fails, a text-only description is still logged by name so it isn't
    /// lost; with a photo attached everything stays put for another try.
    private func estimateAndAdd() async {
        let description = trimmedDescription
        let photo = attachedPhoto
        guard photo != nil || !description.isEmpty, !isEstimating else { return }
        isEstimating = true
        addError = nil
        defer { isEstimating = false }
        do {
            let result = try await APIService.estimateMeal(MealEstimateRequest(
                description: description,
                imageBase64: photo?.base64EncodedString(),
                imageMediaType: photo == nil ? nil : "image/jpeg"
            ))
            let name = result.name.isEmpty ? (description.isEmpty ? "Meal" : description) : result.name
            saveEntry(MealEntry(
                name: name,
                calories: Nutrition.limited(result.calories),
                fat: Nutrition.limited(result.fat),
                protein: Nutrition.limited(result.protein),
                carbs: Nutrition.limited(result.carbs),
                fiber: Nutrition.limited(result.fiber),
                sugar: Nutrition.limited(result.sugar)
            ))
            describeText = ""
            attachedPhoto = nil
        } catch {
            if photo != nil || description.isEmpty {
                addError = "\(error.localizedDescription) Tap the arrow to try again."
                estimateFailure = "\(error.localizedDescription) Nothing was added."
            } else {
                saveEntry(MealEntry(name: description))
                describeText = ""
                addError = "Added without nutrition — the estimate failed. Tap it to fill it in."
                estimateFailure = "\(error.localizedDescription) \u{201C}\(description)\u{201D} was added without nutrition. Tap it to fill it in."
            }
        }
    }

    /// Adds a new one-off entry, or replaces the one with the same id.
    private func saveEntry(_ entry: MealEntry) {
        coordinator.snapshotCalendarState()
        coordinator.updateSlot(slot) { contents in
            if let index = contents.entries.firstIndex(where: { $0.id == entry.id }) {
                contents.entries[index] = entry
            } else {
                contents.entries.append(entry)
            }
        }
    }
}

/// A food in the slot sheet with an editable quantity. Accepts the same
/// input as the Food tab's quantity field: numbers and simple fractions.
private struct MealSlotFoodRow: View {
    let title: String
    let quantity: Double
    let onChange: (Double) -> Void
    /// Called once per edit, just before its first real change, so that tapping
    /// the field and leaving it alone adds no undo step.
    let beforeFirstChange: () -> Void

    @State private var text: String
    @State private var hasChanged = false
    @FocusState private var isFocused: Bool

    init(title: String, quantity: Double, onChange: @escaping (Double) -> Void, beforeFirstChange: @escaping () -> Void) {
        self.title = title
        self.quantity = quantity
        self.onChange = onChange
        self.beforeFirstChange = beforeFirstChange
        _text = State(initialValue: Self.fieldText(quantity))
    }

    /// Text that `QuantityMath.parse` reads back to the same value: whole
    /// numbers, pure fractions ("1/3"), or a short decimal — never the
    /// mixed-number form ("1 1/2"), which it can't parse.
    private static func fieldText(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        // Only a fraction that reads back as this value: formatAsFraction
        // snaps to the nearest common fraction and otherwise rounds to one
        // decimal, which would show a stored 0.35 as "1/3" and 0.15 as "0.2".
        let fraction = QuantityMath.formatAsFraction(value)
        if !fraction.contains(" "), abs(QuantityMath.parse(fraction) - value) < 0.005 { return fraction }
        return String(format: "%g", (value * 100).rounded() / 100)
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            // A tinted pill like the food detail's Servings field, so it
            // reads as an editable amount (a bare "×" looked like a remove
            // button).
            TextField("1", text: $text)
                .fontWeight(.semibold)
                .foregroundStyle(.blue)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.center)
                .frame(width: 44)
                .padding(.vertical, 4)
                .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .focused($isFocused)
        }
        .onChange(of: text) { _, new in
            let filtered = new.filter { $0.isNumber || $0 == "." || $0 == "/" }
            if filtered != new {
                text = filtered
                return
            }
            guard isFocused, !filtered.isEmpty else { return }
            let parsed = QuantityMath.parse(filtered)
            guard parsed > 0, parsed != quantity else { return }
            if !hasChanged {
                beforeFirstChange()
                hasChanged = true
            }
            onChange(parsed)
        }
        .onChange(of: isFocused) { _, focused in
            if focused {
                hasChanged = false
            } else {
                // Settle on the stored value, clearing an empty or partial entry.
                text = Self.fieldText(quantity)
            }
        }
    }
}

/// Edits a one-off entry's name and nutrition, which live on the slot only.
/// To re-estimate with AI instead, remove the entry and add it again.
private struct MealEntryForm: View {
    let existingID: String
    let onSave: (MealEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var macros: NutritionDraft

    init(existing: MealEntry, onSave: @escaping (MealEntry) -> Void) {
        existingID = existing.id
        self.onSave = onSave
        _name = State(initialValue: existing.name)
        _macros = State(initialValue: NutritionDraft(existing.nutrition))
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $name)
                    .autocorrectionDisabled()
                    // Matches the food form's title field.
                    .textInputAutocapitalization(.never)
            }
            Section("Nutrition") {
                NutritionFieldGrid(values: $macros)
            }
        }
        .navigationTitle("Edit Food")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(trimmedName.isEmpty)
            }
        }
    }

    private func save() {
        let nutrition = macros.nutrition
        var entry = MealEntry(
            name: trimmedName,
            calories: nutrition.calories,
            fat: nutrition.fat,
            protein: nutrition.protein,
            carbs: nutrition.carbs,
            fiber: nutrition.fiber,
            sugar: nutrition.sugar
        )
        entry.id = existingID
        onSave(entry)
        dismiss()
    }
}
