import Foundation

@MainActor
final class HealthViewModel: ObservableObject {
    @Published var healths: [HealthItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private var undoStack: [[HealthItem]] = []
    private var redoStack: [[HealthItem]] = []

    // MARK: - Snapshot helpers

    private func snapshot() {
        undoStack.append(healths)
        redoStack.removeAll()
        refreshUndoState()
    }

    private func refreshUndoState() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: - Undo / Redo

    func undo() async {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(healths)
        await reconcile(to: previous)
        refreshUndoState()
    }

    func redo() async {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(healths)
        await reconcile(to: next)
        refreshUndoState()
    }

    /// Diffs the current `healths` array against `target` and makes the minimum
    /// set of API calls to reach the target state, then updates `healths`.
    private func reconcile(to target: [HealthItem]) async {
        let currentMap = Dictionary(uniqueKeysWithValues: healths.map { ($0.id, $0) })
        let targetMap  = Dictionary(uniqueKeysWithValues: target.map  { ($0.id, $0) })

        // Delete items present in current but absent from target
        for (id, item) in currentMap where targetMap[id] == nil {
            try? await APIService.deleteHealth(item)
            healths.removeAll { $0.id == id }
        }

        // Update items present in both but with different data
        for (id, targetItem) in targetMap {
            guard let currentItem = currentMap[id], currentItem != targetItem else { continue }
            if let updated = try? await APIService.updateHealth(
                currentItem,
                title: targetItem.title,
                category: targetItem.category,
                breakfast: targetItem.breakfast,
                lunch: targetItem.lunch,
                dinner: targetItem.dinner,
                snack: targetItem.snack,
                staple: targetItem.staple,
                itemDescription: targetItem.itemDescription,
                showNutrition: targetItem.showNutrition,
                calories: targetItem.calories,
                fat: targetItem.fat,
                protein: targetItem.protein,
                carbs: targetItem.carbs,
                comboItems: targetItem.comboItems,
                instructions: targetItem.instructions,
                links: targetItem.links
            ) {
                if let idx = healths.firstIndex(where: { $0.id == id }) {
                    healths[idx] = updated
                }
            }
        }

        // Create items present in target but absent from current
        for (id, targetItem) in targetMap where currentMap[id] == nil {
            let newItem = NewHealthItem(
                title: targetItem.title,
                category: targetItem.category,
                breakfast: targetItem.breakfast,
                lunch: targetItem.lunch,
                dinner: targetItem.dinner,
                snack: targetItem.snack,
                staple: targetItem.staple,
                itemDescription: targetItem.itemDescription,
                showNutrition: targetItem.showNutrition,
                calories: targetItem.calories,
                fat: targetItem.fat,
                protein: targetItem.protein,
                carbs: targetItem.carbs,
                comboItems: targetItem.comboItems,
                instructions: targetItem.instructions,
                links: targetItem.links
            )
            if let created = try? await APIService.createHealth(newItem) {
                healths.append(created)
            }
        }

        // Restore the order from the target snapshot
        let healMap = Dictionary(uniqueKeysWithValues: healths.map { ($0.id, $0) })
        var ordered: [HealthItem] = target.compactMap { healMap[$0.id] }
        let targetIds = Set(target.map(\.id))
        ordered += healths.filter { !targetIds.contains($0.id) }
        healths = ordered
    }

    // MARK: - Load

    func loadHealth() async {
        isLoading = true
        errorMessage = nil
        do {
            healths = try await APIService.fetchHealth()
            undoStack.removeAll()
            redoStack.removeAll()
            refreshUndoState()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Mutations

    func addHealth(_ item: NewHealthItem) async {
        let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var newItem = item
        newItem.title = trimmed
        snapshot()
        do {
            let created = try await APIService.createHealth(newItem)
            healths.append(created)
        } catch {
            undoStack.removeLast()
            refreshUndoState()
            errorMessage = error.localizedDescription
        }
    }

    func delete(at offsets: IndexSet) async {
        snapshot()
        let targets = offsets.map { healths[$0] }
        for item in targets {
            do {
                try await APIService.deleteHealth(item)
                healths.removeAll { $0.id == item.id }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func rename(_ item: HealthItem, title: String, category: String, meals: Set<String>, staple: Bool, itemDescription: String, showNutrition: Bool, calories: String, fat: String, protein: String, carbs: String, comboItems: [ComboItem], instructions: [String], links: [ItemLink]) async {
        snapshot()
        do {
            let updated = try await APIService.updateHealth(
                item, title: title, category: category,
                breakfast: meals.contains("Breakfast"),
                lunch: meals.contains("Lunch"),
                dinner: meals.contains("Dinner"),
                snack: meals.contains("Snack"),
                staple: staple, itemDescription: itemDescription, showNutrition: showNutrition,
                calories: calories, fat: fat, protein: protein, carbs: carbs,
                comboItems: comboItems, instructions: instructions,
                links: links
            )
            if let index = healths.firstIndex(where: { $0.id == item.id }) {
                healths[index] = updated
            }
        } catch {
            undoStack.removeLast()
            refreshUndoState()
            errorMessage = error.localizedDescription
        }
    }

    func move(from source: IndexSet, to destination: Int) {
        snapshot()
        healths.move(fromOffsets: source, toOffset: destination)
    }

    func deleteByIDs(_ ids: Set<Int>) async {
        snapshot()
        for id in ids {
            guard let item = healths.first(where: { $0.id == id }) else { continue }
            do {
                try await APIService.deleteHealth(item)
                healths.removeAll { $0.id == id }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
