import SwiftUI

// The Food tab's tag sheets: filtering by tag, deleting tags, and applying
// tags to a selection of foods.

struct TagFilterView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: HealthViewModel
    @State private var selectedTags: Set<String>
    let onConfirm: (Set<String>) -> Void
    @State private var showingDeleteTags = false

    private var availableTags: [String] {
        Array(Set(viewModel.healths.flatMap(\.tags))).sorted()
    }

    init(viewModel: HealthViewModel, selectedTags: Set<String>, onConfirm: @escaping (Set<String>) -> Void) {
        self.viewModel = viewModel
        _selectedTags = State(initialValue: selectedTags)
        self.onConfirm = onConfirm
    }

    var body: some View {
        NavigationStack {
            Group {
                if availableTags.isEmpty {
                    ContentUnavailableView(
                        "No Tags Yet",
                        systemImage: "tag",
                        description: Text("Add tags to items or combos to filter by them.")
                    )
                } else {
                    List {
                        TagSelectSection(
                            tags: availableTags,
                            isSelected: { selectedTags.contains($0) },
                            toggle: { tag in
                                if selectedTags.contains(tag) { selectedTags.remove(tag) }
                                else { selectedTags.insert(tag) }
                            },
                            onClear: { selectedTags.removeAll() }
                        )
                        Section {
                            Button(role: .destructive) {
                                showingDeleteTags = true
                            } label: {
                                Label("Delete Tags…", systemImage: "trash")
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Filter by Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        // Only tags still in use: one that went away while
                        // this sheet was open has no row left to untick.
                        onConfirm(selectedTags.intersection(availableTags))
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingDeleteTags) {
                DeleteTagsView(availableTags: availableTags) { tags in
                    await viewModel.deleteTags(tags)
                    selectedTags.subtract(tags)
                }
            }
        }
    }
}

struct DeleteTagsView: View {
    @Environment(\.dismiss) private var dismiss
    let availableTags: [String]
    let onDelete: (Set<String>) async -> Void

    @State private var tagsToDelete = Set<String>()
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            List {
                TagSelectSection(
                    tags: availableTags,
                    accent: .red,
                    isSelected: { tagsToDelete.contains($0) },
                    toggle: { tag in
                        if tagsToDelete.contains(tag) { tagsToDelete.remove(tag) }
                        else { tagsToDelete.insert(tag) }
                    }
                )
            }
            .navigationTitle("Delete Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                    .disabled(isDeleting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .destructive) {
                        Task {
                            isDeleting = true
                            await onDelete(tagsToDelete)
                            isDeleting = false
                            dismiss()
                        }
                    } label: {
                        if isDeleting {
                            ProgressView()
                        } else {
                            Text("Delete")
                        }
                    }
                    .disabled(tagsToDelete.isEmpty || isDeleting)
                }
            }
        }
    }
}

struct BulkTagApplyView: View {
    @Environment(\.dismiss) private var dismiss
    let availableTags: [String]
    let selectedCount: Int
    let onApply: (Set<String>) -> Void

    @State private var selectedTags = Set<String>()

    private var tagOptions: [String] {
        Array(Set(availableTags).union(selectedTags)).sorted()
    }

    var body: some View {
        NavigationStack {
            List {
                TagSelectSection(
                    tags: tagOptions,
                    isSelected: { selectedTags.contains($0) },
                    toggle: { tag in
                        if selectedTags.contains(tag) { selectedTags.remove(tag) }
                        else { selectedTags.insert(tag) }
                    },
                    onClear: { selectedTags.removeAll() },
                    onAddTag: { tag in
                        guard !selectedTags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { return }
                        selectedTags.insert(tag)
                    }
                )
            }
            .navigationTitle("Apply Tags (\(selectedCount))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onApply(selectedTags)
                        dismiss()
                    }
                    .disabled(selectedTags.isEmpty)
                }
            }
        }
    }

}

#Preview {
    ContentView()
        .environmentObject(MealPlanningCoordinator())
        .environmentObject(HealthViewModel())
}
