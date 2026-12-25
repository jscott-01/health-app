import Foundation

@MainActor
final class HealthViewModel: ObservableObject {
    /// The food list: everything that isn't archived.
    @Published var healths: [HealthItem] = [] {
        didSet { refreshFoodsByID() }
    }
    /// Deleted foods the server still has. Not shown in the food list, but
    /// meals look them up through `foodsByID`, and undo restores them.
    @Published private(set) var archivedHealths: [HealthItem] = [] {
        didSet { refreshFoodsByID() }
    }

    /// Every food a meal slot can resolve, archived ones included, by id. Kept
    /// ready because the calendar grid looks foods up on every redraw.
    private(set) var foodsByID: [Int: HealthItem] = [:]

    /// The two lists are assigned one after the other on a reload, so an id
    /// can briefly be in both; the food list's copy wins.
    private func refreshFoodsByID() {
        foodsByID = Dictionary((healths + archivedHealths).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private var undoStack: [[HealthItem]] = []
    private var redoStack: [[HealthItem]] = []

    // MARK: - Snapshot helpers

    private func snapshot() {
        recordUndoStep(from: healths)
    }

    private func recordUndoStep(from before: [HealthItem]) {
        undoStack.append(before)
        redoStack.removeAll()
        refreshUndoState()
    }

    private func refreshUndoState() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: - Undo / Redo

    /// The stacks only move once the server calls succeed. On failure the
    /// snapshot goes back where it came from, so the same undo/redo can be
    /// retried and will pick up whatever the failed attempt left undone.
    func undo() async {
        guard !isReconciling, let previous = undoStack.popLast() else { return }
        let before = healths
        if await reconcile(to: previous, action: "undo") {
            redoStack.append(before)
        } else {
            undoStack.append(previous)
        }
        refreshUndoState()
    }

    func redo() async {
        guard !isReconciling, let next = redoStack.popLast() else { return }
        let before = healths
        if await reconcile(to: next, action: "redo") {
            undoStack.append(before)
        } else {
            redoStack.append(next)
        }
        refreshUndoState()
    }

    /// True while an undo/redo is talking to the server, so a second tap
    /// can't start an overlapping reconcile against the same list.
    private var isReconciling = false

    /// Diffs the current `healths` array against `target` and makes the minimum
    /// set of API calls to reach the target state, updating `healths` after
    /// each call that succeeds. Stops at the first failure, reports it through
    /// `errorMessage`, and returns false — `healths` then still matches the
    /// server, just short of the target.
    private func reconcile(to target: [HealthItem], action: String) async -> Bool {
        isReconciling = true
        defer { isReconciling = false }
        // A reorder still being saved must land before this one's order.
        await orderSave?.value

        let currentMap = Dictionary(uniqueKeysWithValues: healths.map { ($0.id, $0) })
        let targetMap  = Dictionary(uniqueKeysWithValues: target.map  { ($0.id, $0) })

        // Maps a target item's id to the id it currently has in `healths`.
        // Usually unchanged, but recreated deletes get a new id from the backend,
        // so ordering below can't just match on the target's original id.
        var targetIdToCurrentId: [Int: Int] = [:]

        do {
            // Delete items present in current but absent from target
            for (id, item) in currentMap where targetMap[id] == nil {
                try await remove(item)
            }

            // Update items present in both but with different data
            for (id, targetItem) in targetMap {
                guard let currentItem = currentMap[id] else { continue }
                targetIdToCurrentId[id] = id
                guard currentItem != targetItem else { continue }
                let updated = try await APIService.updateHealth(currentItem, values: NewHealthItem(targetItem))
                if let idx = healths.firstIndex(where: { $0.id == id }) {
                    healths[idx] = updated
                }
            }

            // Create items present in target but absent from current, in target order
            for targetItem in target where currentMap[targetItem.id] == nil {
                var restored: HealthItem?
                if archivedHealths.contains(where: { $0.id == targetItem.id }) {
                    // Deleting only archived it: bring the same record back,
                    // so meals and older undo steps still match its id.
                    do {
                        restored = try await APIService.restoreHealth(id: targetItem.id)
                    } catch APIError.badResponse(404, _) {
                        // The server pruned it at a restart since (no meal
                        // held it any more); recreate it below instead. Known
                        // gap: older undo steps keep the old id, so undoing
                        // further can replace the food again and leave a meal
                        // on the archived copy. Fixing it means remapping ids
                        // in both stacks; left as rare for local use.
                    }
                    archivedHealths.removeAll { $0.id == targetItem.id }
                }
                let item: HealthItem
                if let restored {
                    item = restored
                } else {
                    item = try await APIService.createHealth(NewHealthItem(targetItem))
                }
                healths.append(item)
                targetIdToCurrentId[targetItem.id] = item.id
            }
        } catch {
            errorMessage = "Couldn't finish the \(action): \(error.localizedDescription)"
            return false
        }

        // Restore the order from the target snapshot
        let healMap = Dictionary(uniqueKeysWithValues: healths.map { ($0.id, $0) })
        var ordered: [HealthItem] = target.compactMap { targetIdToCurrentId[$0.id].flatMap { healMap[$0] } }
        let orderedIds = Set(ordered.map(\.id))
        ordered += healths.filter { !orderedIds.contains($0.id) }
        // The order is stored on the server too. It is saved before the list
        // changes here, so a failure leaves the list matching the server and
        // the same undo/redo can be retried.
        do {
            try await APIService.saveHealthOrder(ordered.map(\.id))
        } catch {
            errorMessage = "Couldn't finish the \(action): \(error.localizedDescription)"
            return false
        }
        healths = ordered
        savedOrder = ordered.map(\.id)
        return true
    }

    // MARK: - Load

    /// False until a fetch has succeeded, so a failed first load is retried
    /// the next time a tab appears.
    private(set) var hasLoaded = false

    /// Deletes a food on the server and mirrors the outcome here. The server
    /// archives the food rather than removing it.
    private func remove(_ item: HealthItem) async throws {
        let archived = try await APIService.deleteHealth(item)
        healths.removeAll { $0.id == item.id }
        if archived {
            var kept = item
            kept.archived = true
            archivedHealths.append(kept)
        }
    }

    /// For the tabs' `.task`: loads once, then leaves the list alone. A reload
    /// clears the undo history, so reappearing tabs must not trigger one —
    /// pull-to-refresh calls `loadHealth` directly when a reload is wanted.
    func loadHealthIfNeeded() async {
        guard !hasLoaded else { return }
        await loadHealth()
    }

    func loadHealth() async {
        isLoading = true
        errorMessage = nil
        do {
            let all = try await APIService.fetchHealth(source: "user")
            healths = all.filter { !$0.archived }
            archivedHealths = all.filter(\.archived)
            savedOrder = healths.map(\.id)
            hasLoaded = true
            undoStack.removeAll()
            redoStack.removeAll()
            refreshUndoState()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Mutations

    // Adding and editing record their undo step once the server accepts the
    // change, so a failure leaves the undo and redo history alone.

    /// Returns nil on success, or the failure message. The entry form shows
    /// that itself and stays open, so nothing typed is lost; it is not also
    /// raised through `errorMessage`.
    func addHealth(_ item: NewHealthItem) async -> String? {
        let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var newItem = item
        newItem.title = trimmed
        do {
            let created = try await APIService.createHealth(newItem)
            snapshot()
            healths.append(created)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Returns nil on success, or the failure message for the entry form
    /// to show (see `addHealth`).
    func rename(_ item: HealthItem, values: NewHealthItem) async -> String? {
        do {
            let updated = try await APIService.updateHealth(item, values: values)
            snapshot()
            if let index = healths.firstIndex(where: { $0.id == item.id }) {
                healths[index] = updated
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The list order the server last accepted, to return to when saving a
    /// new one fails.
    private var savedOrder: [Int] = []
    /// The reorder save in flight, if any. Saves are chained through it so
    /// two quick drags reach the server in the order they were made.
    private var orderSave: Task<Void, Never>?

    func move(from source: IndexSet, to destination: Int) {
        snapshot()
        healths.move(fromOffsets: source, toOffset: destination)
        let previous = orderSave
        orderSave = Task { [weak self] in
            await previous?.value
            await self?.saveMovedOrder()
        }
    }

    /// Sends the current order. On failure the list goes back to the order
    /// the server has and the drag's undo step is dropped, so the screen
    /// never shows an order that was not stored.
    private func saveMovedOrder() async {
        let ids = healths.map(\.id)
        do {
            try await APIService.saveHealthOrder(ids)
            savedOrder = ids
        } catch {
            let rank = Dictionary(uniqueKeysWithValues: savedOrder.enumerated().map { ($1, $0) })
            // Stable sort: foods added since the last save keep their place
            // at the end.
            healths = healths.enumerated().sorted { a, b in
                let ra = rank[a.element.id] ?? Int.max, rb = rank[b.element.id] ?? Int.max
                return ra != rb ? ra < rb : a.offset < b.offset
            }.map(\.element)
            if !undoStack.isEmpty { undoStack.removeLast() }
            refreshUndoState()
            errorMessage = "Couldn't save the new order: \(error.localizedDescription)"
        }
    }

    // These three change foods one request at a time. The undo step is
    // recorded at the first change that succeeds, so when nothing changes
    // there is no step that undoes nothing, and redo is kept.

    func deleteByIDs(_ ids: Set<Int>) async {
        var recorded = false
        for id in ids {
            guard let item = healths.first(where: { $0.id == id }) else { continue }
            let before = healths
            do {
                try await remove(item)
                if !recorded { recordUndoStep(from: before) }
                recorded = true
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func addTags(_ tags: Set<String>, toIDs ids: Set<Int>) async {
        guard !tags.isEmpty else { return }
        var recorded = false
        for id in ids {
            guard let item = healths.first(where: { $0.id == id }) else { continue }
            let mergedTags = Array(Set(item.tags).union(tags)).sorted()
            guard Set(mergedTags) != Set(item.tags) else { continue }
            var values = NewHealthItem(item)
            values.tags = mergedTags
            do {
                let updated = try await APIService.updateHealth(item, values: values)
                if !recorded { snapshot() }
                recorded = true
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
        var recorded = false
        for item in healths {
            let remainingTags = item.tags.filter { !tags.contains($0) }
            guard remainingTags.count != item.tags.count else { continue }
            var values = NewHealthItem(item)
            values.tags = remainingTags
            do {
                let updated = try await APIService.updateHealth(item, values: values)
                if !recorded { snapshot() }
                recorded = true
                if let index = healths.firstIndex(where: { $0.id == item.id }) {
                    healths[index] = updated
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
