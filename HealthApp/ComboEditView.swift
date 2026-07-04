import SwiftUI

struct ComboEditView: View {
    @Environment(\.dismiss) private var dismiss

    let comboItems: [ComboItem]
    let instructions: [String]
    let onEdit: (ComboEditResponse) -> Void

    @State private var instruction = ""
    @State private var isEditing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. swap to use dairy-free ingredients", text: $instruction, axis: .vertical)
                        .lineLimit(3...6)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.sentences)
                } header: {
                    Text("Edit Instructions")
                } footer: {
                    Text("Describe how to change this recipe — ingredient swaps, scaling the serving size, or anything else.")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Edit with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isEditing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isEditing {
                        ProgressView().scaleEffect(0.85)
                    } else {
                        Button("Apply") {
                            Task { await runEdit() }
                        }
                        .disabled(instruction.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isEditing)
    }

    private func runEdit() async {
        isEditing = true
        errorMessage = nil
        defer { isEditing = false }

        let request = ComboEditRequest(
            comboItems: comboItems,
            instructions: instructions,
            editInstruction: instruction.trimmingCharacters(in: .whitespaces)
        )

        do {
            let result = try await APIService.editCombo(request)
            onEdit(result)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
