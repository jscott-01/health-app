import Foundation

/// Bundles the state needed to add and inline-edit entries in a list —
/// used for combo items, instructions, and links in the entry form.
struct DraftList<Item> {
    var items: [Item]
    var newItem: Item
    var editingIndex: Int? = nil
    var draftItem: Item

    init(blank: Item, items: [Item] = []) {
        self.items = items
        self.newItem = blank
        self.draftItem = blank
    }
}
