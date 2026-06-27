import Foundation

@MainActor
final class HealthViewModel: ObservableObject {
    @Published var healths: [HealthItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    func loadHealths() async {
        isLoading = true
        errorMessage = nil
        do {
            healths = try await APIService.fetchHealths()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func addHealth(title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let created = try await APIService.createHealth(NewHealthItem(title: trimmed))
            healths.insert(created, at: 0)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggle(_ health: HealthItem) async {
        do {
            let updated = try await APIService.setDone(health, isDone: !health.isDone)
            if let index = healths.firstIndex(where: { $0.id == health.id }) {
                healths[index] = updated
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func delete(at offsets: IndexSet) async {
        let targets = offsets.map { healths[$0] }
        for health in targets {
            do {
                try await APIService.deleteHealth(health)
                healths.removeAll { $0.id == health.id }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
