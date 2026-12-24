import SwiftUI

/// Expanded detail for an "Item" row: servings-scaled nutrition summary,
/// servings editor, description, links. Like ComboDetailView, the servings
/// text lives in the row so it survives collapse/expand.
struct ItemDetailView: View {
    let health: HealthItem
    @Binding var servingsText: String
    @Binding var isEditingServings: Bool

    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true

    var body: some View {
        let servings = QuantityMath.parse(servingsText)
        let nutrition = Nutrition(
            calories: health.calories.map { $0 * servings },
            fat: health.fat.map { $0 * servings },
            protein: health.protein.map { $0 * servings },
            carbs: health.carbs.map { $0 * servings },
            fiber: health.fiber.map { $0 * servings },
            sugar: health.sugar.map { $0 * servings }
        )
        VStack(alignment: .leading, spacing: 4) {
            if !nutrition.isEmpty {
                Text("Nutrition")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                NutritionDisplayGrid(nutrition: nutrition, netCarbsEnabled: netCarbsEnabled)
                Spacer().frame(height: 8)
            }
            ServingsRow(servingsText: $servingsText, isEditing: $isEditingServings)
            if !health.itemDescription.isEmpty {
                Spacer().frame(height: 8)
                Text("Description")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Text(health.itemDescription)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
            if !health.links.isEmpty {
                Spacer().frame(height: 8)
                LinksSection(links: health.links)
            }
        }
        .padding(.leading, 6)
    }
}

/// "Servings" label with a tappable value that flips into an inline text
/// field, plus a reset-to-1 button whenever the value differs from 1. Shared
/// by both detail views; the bound text is the food's remembered default.
struct ServingsRow: View {
    @Binding var servingsText: String
    @Binding var isEditing: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("Servings")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            if isEditing {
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
                    isEditing = false
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.blue)
                        .font(.subheadline)
                        .expandedHitArea(EdgeInsets(top: 8, leading: 3, bottom: 8, trailing: 10))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    isEditing = true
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
                        isEditing = false
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                            .expandedHitArea(EdgeInsets(top: 8, leading: 7, bottom: 8, trailing: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Expanded detail for a "Combo" row: scaled nutrition totals, servings
/// editor, strikeable ingredient/instruction lists, and links. The servings
/// text and strike-through state live in the row so they survive
/// collapse/expand.
struct ComboDetailView: View {
    let health: HealthItem
    @Binding var servingsText: String
    @Binding var isEditingServings: Bool
    @Binding var disabledItems: Set<Int>
    @Binding var disabledInstructions: Set<Int>

    @AppStorage("netCarbsEnabled") private var netCarbsEnabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !health.comboItems.isEmpty {
                let servings = QuantityMath.parse(servingsText)
                nutritionTotals(servings: servings)
                ServingsRow(servingsText: $servingsText, isEditing: $isEditingServings)
                Spacer().frame(height: 8)
                itemList(servings: servings)
            }
            if !health.instructions.isEmpty {
                if !health.comboItems.isEmpty { Spacer().frame(height: 12) }
                instructionList
            }
            if !health.links.isEmpty {
                if !health.comboItems.isEmpty || !health.instructions.isEmpty { Spacer().frame(height: 12) }
                LinksSection(links: health.links)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 6)
    }

    @ViewBuilder
    private func nutritionTotals(servings: Double) -> some View {
        let activeItems = health.comboItems.indices
            .filter { !disabledItems.contains($0) }
            .map { health.comboItems[$0] }
        let totalCal  = activeItems.compactMap(\.calories).reduce(0, +) * servings
        let totalFat  = activeItems.compactMap(\.fat).reduce(0, +) * servings
        let totalPro  = activeItems.compactMap(\.protein).reduce(0, +) * servings
        let totalCarb = activeItems.compactMap(\.carbs).reduce(0, +) * servings
        let totalFiber = activeItems.compactMap(\.fiber).reduce(0, +) * servings
        let totalSugar = activeItems.compactMap(\.sugar).reduce(0, +) * servings
        let hasNutrition = activeItems.contains { !$0.nutrition.isEmpty }
        if health.showNutrition && hasNutrition {
            let totals = Nutrition(
                calories: totalCal  > 0 ? totalCal  : nil,
                fat:      totalFat  > 0 ? totalFat  : nil,
                protein:  totalPro  > 0 ? totalPro  : nil,
                carbs:    totalCarb > 0 ? totalCarb : nil,
                fiber:    totalFiber > 0 ? totalFiber : nil,
                sugar:    totalSugar > 0 ? totalSugar : nil
            )
            if !totals.isEmpty {
                Text("Nutrition")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                NutritionDisplayGrid(nutrition: totals, netCarbsEnabled: netCarbsEnabled)
                Spacer().frame(height: 8)
            }
        }
    }

    @ViewBuilder
    private func itemList(servings: Double) -> some View {
        HStack {
            Text("Items")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            Spacer()
            if !disabledItems.isEmpty {
                Button("Reset") {
                    disabledItems.removeAll()
                }
                .font(.subheadline)
                .foregroundStyle(.blue)
                .buttonStyle(.plain)
            }
        }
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
                            .foregroundStyle(.primary)
                            .strikethrough(disabledItems.contains(index))
                        if !health.comboItems[index].quantity.isEmpty {
                            Spacer()
                            let qty = health.comboItems[index].quantity
                            let displayQty: String = {
                                guard let (val, unit) = QuantityMath.parseLeadingNumber(qty) else { return qty }
                                let scaled = QuantityMath.formatAsFraction(val * servings)
                                return unit.isEmpty ? scaled : "\(scaled) \(unit)"
                            }()
                            Text(displayQty)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .strikethrough(disabledItems.contains(index))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .opacity(disabledItems.contains(index) ? 0.4 : 1.0)
                    // Without this only the text itself is tappable, not the
                    // gap between the name and the quantity.
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var instructionList: some View {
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
                        .foregroundStyle(.primary)
                        .strikethrough(disabledInstructions.contains(index))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .opacity(disabledInstructions.contains(index) ? 0.4 : 1.0)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// "Links" header plus tappable link rows, shared by both detail views.
struct LinksSection: View {
    let links: [ItemLink]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Links")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            ForEach(links, id: \.self) { link in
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
}

/// Read-only counterpart of the form's nutrition grid: the same two rows of
/// three values with dividers, but with each label beside its value rather
/// than above it, since nothing here is typed into. Unknown values show a
/// dash so the layout stays fixed.
struct NutritionDisplayGrid: View {
    let nutrition: Nutrition
    let netCarbsEnabled: Bool
    /// False inside a List row, which already supplies the pill.
    var filled = true

    private typealias Cell = (label: String, value: Double?)

    var body: some View {
        VStack(spacing: 8) {
            row([("Cal", nutrition.calories), ("Fat", nutrition.fat), ("Pro", nutrition.protein)])
            row([
                netCarbsEnabled ? ("Net Carb", nutrition.netCarbs) : ("Carb", nutrition.carbs),
                ("Fiber", nutrition.fiber),
                ("Sugar", nutrition.sugar),
            ])
        }
        .padding(.horizontal, filled ? 14 : 0)
        .padding(.vertical, filled ? 10 : 2)
        .background(
            filled ? Color(.secondarySystemBackground) : Color.clear,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .padding(.vertical, filled ? 4 : 0)
    }

    private func row(_ cells: [Cell]) -> some View {
        HStack(spacing: 6) {
            ForEach(cells.indices, id: \.self) { index in
                if index > 0 {
                    // A hairline rather than a "|" glyph, which reads heavy
                    // next to the grey labels.
                    Rectangle()
                        .fill(Color.secondary.opacity(0.3))
                        .frame(width: 1, height: 14)
                        .padding(.trailing, 4)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // Label at the cell's left, slightly smaller; number
                    // pushed to its right edge so the numbers line up in
                    // columns across the two rows.
                    Text(cells[index].label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    Text(cells[index].value.map(QuantityMath.formatOneDecimal) ?? "–")
                        .font(.subheadline)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .padding(.trailing, index < cells.count - 1 ? 6 : 0)
            }
        }
    }
}
