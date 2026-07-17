import SwiftUI

/// One List section of tag rows with trailing checkmark squares — the shared
/// UI behind tag filtering, bulk-apply, tag deletion, and the item form.
/// Selection storage stays with the caller (Set or Array) via the
/// `isSelected`/`toggle` closures. Optional extras: a static title header, a
/// trailing "Clear" header button, and an inline "New tag…" input row.
struct TagSelectSection: View {
    let tags: [String]
    var accent: Color = .blue
    var title: String? = nil
    let isSelected: (String) -> Bool
    let toggle: (String) -> Void
    var onClear: (() -> Void)? = nil
    var onAddTag: ((String) -> Void)? = nil

    @State private var newTagText = ""

    var body: some View {
        Section {
            ForEach(tags, id: \.self) { tag in
                Button {
                    toggle(tag)
                } label: {
                    HStack {
                        Text(tag)
                        Spacer()
                        Image(systemName: isSelected(tag) ? "checkmark.square.fill" : "square")
                            .foregroundStyle(isSelected(tag) ? accent : Color.secondary)
                    }
                }
                .foregroundStyle(.primary)
            }
            if onAddTag != nil {
                HStack {
                    TextField("New tag…", text: $newTagText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(addTag)
                    Button("Add", action: addTag)
                        .disabled(newTagText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } header: {
            if let title {
                Text(title)
            } else if let onClear, tags.contains(where: isSelected) {
                HStack {
                    Spacer()
                    Button("Clear", action: onClear)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(.blue)
                        .textCase(nil)
                }
            }
        }
    }

    private func addTag() {
        let t = newTagText.trimmingCharacters(in: .whitespacesAndNewlines)
        newTagText = ""
        guard !t.isEmpty else { return }
        onAddTag?(t)
    }
}
