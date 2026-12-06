import SwiftUI

/// One food in the Food tab's list: title, category, meal indicators, the
/// record-mode quantity field, and the detail sheet a tap opens.
struct HealthRow: View {
    let health: HealthItem
    let isCondensed: Bool
    let isRecording: Bool
    let isReviewingSelection: Bool
    let availableTags: [String]
    let onRename: (NewHealthItem) async -> Void

    @EnvironmentObject private var coordinator: MealPlanningCoordinator
    @Environment(\.editMode) private var editMode
    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true
    @State private var showingEdit = false
    /// The detail sheet: nutrition, servings, ingredients, instructions, tags.
    @State private var showingDetail = false
    @State private var servingsText: String = "1"
    @State private var isEditingServings = false
    @State private var recordServingsText: String = "1"
    @FocusState private var isRecordQuantityFocused: Bool
    @State private var disabledItems = Set<Int>()
    @State private var disabledInstructions = Set<Int>()

    /// Remembered Servings default per food, items and combos alike (ids are
    /// unique across both categories). The "combo_" prefix is legacy from
    /// when only combos had the setting, kept so existing defaults survive.
    static func servingsDefaultsKey(for id: Int) -> String { "combo_servings_\(id)" }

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
            //
            // Outside edit mode (no recording, no delete selection) the same
            // gesture makes a tap anywhere on the row open its detail sheet.
            .gesture(
                TapGesture().onEnded {
                    if editMode?.wrappedValue != .active { showingDetail = true }
                },
                including: isReviewingSelection || editMode?.wrappedValue != .active ? .all : .subviews
            )
        .sheet(isPresented: $showingDetail) {
            detailSheet
        }
        // Record-mode quantity is a one-time-use value for the current recording
        // session: reset it back to the saved Servings default once recording
        // ends, whether by cancelling or finishing an Add, so the next session
        // doesn't show whatever was left over from before.
        .onChange(of: isRecording) { wasRecording, recording in
            if wasRecording && !recording {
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
        // Keeps the coordinator's per-food quantity in sync with the
        // record-mode servings field, so `attemptAssign` scales this food's
        // nutrition contribution by it.
        .onChange(of: recordServingsText) { _, new in
            guard isRecording else { return }
            coordinator.selectedFoodQuantities[health.id] = QuantityMath.parse(new)
        }
        // Also captures the quantity the moment this row is selected, since the
        // field may already show its saved servings default (e.g. "1/8") without
        // the user ever editing it, so the text-change handler wouldn't fire.
        .onChange(of: coordinator.selectedFoodIDs) { _, ids in
            guard isRecording, ids.contains(health.id) else { return }
            coordinator.selectedFoodQuantities[health.id] = QuantityMath.parse(recordServingsText)
        }
        .sheet(isPresented: $showingEdit) {
            EditHealthView(item: health, availableTags: availableTags, onSave: onRename)
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            let itemNutrition = health.nutrition

            // Line 1: title · category badge · pencil (or record quantity)
            HStack {
                Text(health.title)
                // While recording, a row tap selects the food, so the detail
                // sheet gets its own button.
                if isRecording {
                    Button {
                        showingDetail = true
                    } label: {
                        Image(systemName: "info.circle")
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
                        recordValueEditor(text: $recordServingsText)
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

            // Line 2: nutrition (item) or ingredients (combo) · · · B L D S ★
            if !isDeleteMode && !isCondensed {
                HStack(spacing: 6) {
                    if health.category == "Item", let summary = itemNutrition.summary(netCarbsEnabled: netCarbsEnabled) {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    if health.category == "Combo" && !health.comboItems.isEmpty {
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
        }
        .contentShape(Rectangle())
    }

    /// The food's full detail, shown as a sheet like a calendar meal slot's.
    /// Servings and strike-through state stay in the row, so they survive
    /// closing and reopening the sheet.
    private var detailSheet: some View {
        let hasComboDetail = !health.comboItems.isEmpty || !health.instructions.isEmpty || !health.links.isEmpty
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if health.category == "Item" {
                        ItemDetailView(
                            health: health,
                            servingsText: $servingsText,
                            isEditingServings: $isEditingServings
                        )
                    } else if hasComboDetail {
                        ComboDetailView(
                            health: health,
                            servingsText: $servingsText,
                            isEditingServings: $isEditingServings,
                            disabledItems: $disabledItems,
                            disabledInstructions: $disabledInstructions
                        )
                    } else if health.tags.isEmpty {
                        Text("No details yet.")
                            .foregroundStyle(.secondary)
                    }
                    if !health.tags.isEmpty {
                        if health.category == "Item" || hasComboDetail { Spacer().frame(height: 8) }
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
                        .padding(.horizontal, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle(health.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // A plain trailing item: .confirmationAction renders bold,
                // and Done here only closes the sheet.
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showingDetail = false }
                        .fontWeight(.regular)
                }
            }
        }
        .presentationDetents([.medium, .large])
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
