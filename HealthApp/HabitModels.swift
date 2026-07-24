import SwiftUI
import UniformTypeIdentifiers

// Habit-domain types. Internal rather than private: the habits
// implementation spans CalendarView+Habits*.swift and HabitsCoordinator.
//
// Identity is UUID-based client-side (decision 1 in
// notes/habits-backend-notes.md): renames touch only the name field, and
// every store keys by ID. IDs are minted per launch when the wire format
// (still name-keyed, single-user) is loaded — they only need to be stable
// within a session, and the sync boundary translates both ways.

/// One named checkbox column within a category.
struct HabitColumn: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

/// One habit category: a named group of checkbox columns. A group with no
/// columns renders its single unnamed column, whose cell keys carry a nil
/// column ID.
struct HabitGroup: Identifiable {
    let id: UUID
    var name: String
    var subcategories: [HabitColumn]

    init(id: UUID = UUID(), name: String, subcategories: [HabitColumn] = []) {
        self.id = id
        self.name = name
        self.subcategories = subcategories
    }
}

/// Identifies one habit checkbox: a day crossed with a category's column
/// (nil column = the unnamed column of a category with no named ones).
struct HabitCellKey: Hashable {
    let date: Date
    let groupID: UUID
    let columnID: UUID?
}

/// Identifies one category's note box on a given day.
struct HabitNoteKey: Hashable {
    let date: Date
    let groupID: UUID
}

/// Drag payload for reordering habit categories via long-press in the
/// normal (non-edit) habits view.
struct DraggedHabitCategory: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// Drag payload for reordering a subcategory column. Columns only move
/// within their own group — cross-group drops are rejected, since a column
/// elsewhere would mean re-homing its checks under a different category.
struct DraggedHabitColumn: Codable, Transferable, Equatable {
    let groupID: UUID
    let columnID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// Sub-mode of the habits edit session. Grid owns the structure: rename
/// via title taps, add/remove categories and columns. Cells owns the data:
/// selection bubbles plus copy/paste/clear. Plan owns each category's
/// recurring weekly note template. Keeping them disjoint means every tap
/// has exactly one meaning at a time.
enum HabitsEditMode {
    case layout, cells, schedule
}

/// One category's recurring weekly note plan. The template is a display
/// fallback, never written into the notes store: a day's note cell shows
/// its weekday's text whenever no real note is stored for that date, so
/// the schedule applies to every future week with no fill-forward horizon.
/// A user-typed note wins while it exists; deleting it restores the
/// template. Applies only from `effectiveFrom` forward so setting a
/// schedule doesn't visually rewrite past weeks.
struct HabitSchedule {
    /// Mon–Sun template text, one entry per weekday row.
    var texts: [String]
    var effectiveFrom: Date
}

/// Everything a habits-edit undo step restores: the group structure plus
/// the check, note, and schedule data that edits change alongside it.
/// Groups keep their IDs through snapshot/restore, so keys stay valid
/// across undo of a removal.
struct HabitsSnapshot {
    let groups: [HabitGroup]
    let checked: Set<HabitCellKey>
    let notes: [HabitNoteKey: String]
    let schedules: [UUID: HabitSchedule]
}

/// One copied habit cell, stored relative to the copy's top-left anchor in
/// (day, flattened-column) space so the pattern can be re-anchored on paste.
struct HabitClipboardCell {
    let dayOffset: Int
    let columnOffset: Int
    let isChecked: Bool
}

/// One copied note cell, in (day, notes-column) space. Notes travel in
/// their own clipboard lane: a note pattern never writes into checkboxes,
/// nor checkboxes into notes.
struct HabitNotesClipboardCell {
    let dayOffset: Int
    let columnOffset: Int
    let text: String
}
