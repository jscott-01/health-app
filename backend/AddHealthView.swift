import SwiftUI

struct AddHealthView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""

    // Async closure so the caller can hit the API before we dismiss.
    let onAdd: (String) async -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                    .submitLabel(.done)
            }
            .navigationTitle("New Option")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let value = title
                        Health {
                            await onAdd(value)
                            dismiss()
                        }
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
