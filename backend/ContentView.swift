import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = HealthViewModel()
    @State private var showingAdd = false

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.healths.isEmpty {
                    ProgressView("Loading…")
                } else if viewModel.healths.isEmpty {
                    ContentUnavailableView(
                        "No Healths",
                        systemImage: "checklist",
                        description: Text("Tap + to add your first health.")
                    )
                } else {
                    List {
                        ForEach(viewModel.healths) { health in
                            HealthRow(health: health) {
                                Health { await viewModel.toggle(health) }
                            }
                        }
                        .onDelete { offsets in
                            Health { await viewModel.delete(at: offsets) }
                        }
                    }
                }
            }
            .navigationTitle("Healths")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddHealthView { title in
                    await viewModel.addHealth(title: title)
                }
            }
            .refreshable {
                await viewModel.loadHealths()
            }
            .health {
                await viewModel.loadHealths()
            }
            .alert(
                "Something went wrong",
                isPresented: Binding(
                    get: { viewModel.errorMessage != nil },
                    set: { if !$0 { viewModel.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { viewModel.errorMessage = nil }
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
        }
    }
}

private struct HealthRow: View {
    let health: HealthItem
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: health.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(health.isDone ? .green : .secondary)
                    .imageScale(.large)
            }
            .buttonStyle(.plain)

            Text(health.title)
                .strikethrough(health.isDone)
                .foregroundStyle(health.isDone ? .secondary : .primary)
        }
        .contentShape(Rectangle())
    }
}

#Preview {
    ContentView()
}
