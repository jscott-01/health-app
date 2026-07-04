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

        // Maps a target item's id to the id it currently has in `healths`.
        // Usually unchanged, but recreated deletes get a new id from the backend,
        // so ordering below can't just match on the target's original id.
        var targetIdToCurrentId: [Int: Int] = [:]

        // Update items present in both but with different data
        for (id, targetItem) in targetMap {
            guard let currentItem = currentMap[id] else { continue }
            targetIdToCurrentId[id] = id
            guard currentItem != targetItem else { continue }
            if let updated = try? await APIService.updateHealth(currentItem, values: NewHealthItem(targetItem)) {
                if let idx = healths.firstIndex(where: { $0.id == id }) {
                    healths[idx] = updated
                }
            }
        }

        // Create items present in target but absent from current, in target order
        for targetItem in target where currentMap[targetItem.id] == nil {
            if let created = try? await APIService.createHealth(NewHealthItem(targetItem)) {
                healths.append(created)
                targetIdToCurrentId[targetItem.id] = created.id
            }
        }

        // Restore the order from the target snapshot
        let healMap = Dictionary(uniqueKeysWithValues: healths.map { ($0.id, $0) })
        var ordered: [HealthItem] = target.compactMap { targetIdToCurrentId[$0.id].flatMap { healMap[$0] } }
        let orderedIds = Set(ordered.map(\.id))
        ordered += healths.filter { !orderedIds.contains($0.id) }
        healths = ordered
    }

    // MARK: - Load

    func loadHealth() async {
        isLoading = true
        errorMessage = nil
        do {
            healths = try await APIService.fetchHealth(source: "user")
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

    func rename(_ item: HealthItem, values: NewHealthItem) async {
        snapshot()
        do {
            let updated = try await APIService.updateHealth(item, values: values)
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

    func addTags(_ tags: Set<String>, toIDs ids: Set<Int>) async {
        guard !tags.isEmpty else { return }
        snapshot()
        for id in ids {
            guard let item = healths.first(where: { $0.id == id }) else { continue }
            let mergedTags = Array(Set(item.tags).union(tags)).sorted()
            guard Set(mergedTags) != Set(item.tags) else { continue }
            var values = NewHealthItem(item)
            values.tags = mergedTags
            do {
                let updated = try await APIService.updateHealth(item, values: values)
                if let index = healths.firstIndex(where: { $0.id == id }) {
                    healths[index] = updated
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func deleteTags(_ tags: Set<String>) async {
        guard !tags.isEmpty else { return }
        snapshot()
        for item in healths {
            let remainingTags = item.tags.filter { !tags.contains($0) }
            guard remainingTags.count != item.tags.count else { continue }
            var values = NewHealthItem(item)
            values.tags = remainingTags
            do {
                let updated = try await APIService.updateHealth(item, values: values)
                if let index = healths.firstIndex(where: { $0.id == item.id }) {
                    healths[index] = updated
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
