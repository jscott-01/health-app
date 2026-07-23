import SwiftUI
import UniformTypeIdentifiers

// Habit-domain types. Internal rather than private: the habits
// implementation spans CalendarView+Habits*.swift.

/// Drag payload for reordering habit categories via long-press in the
/// normal (non-edit) habits view.
struct DraggedHabitCategory: Codable, Transferable {
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// Drag payload for reordering a subcategory column. Columns only move
/// within their own group — cross-group drops are rejected, since a column
/// elsewhere would mean re-homing its checks under a different category.
struct DraggedHabitColumn: Codable, Transferable, Equatable {
    let group: String
    let subcategory: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// Sub-mode of the habits edit session. Layout owns the structure: rename
/// via title taps, add/remove categories and columns. Cells owns the data:
/// selection bubbles plus copy/paste/clear. Schedule owns each category's
/// recurring weekly note template. Keeping them disjoint means every tap
/// has exactly one meaning at a time.
enum HabitsEditMode {
    case layout, cells, schedule
}

/// One category's recurring weekly note plan. The template is a display
/// fallback, never written into `habitNotes`: a day's note cell shows its
/// weekday's text whenever no real note is stored for that date, so the
/// schedule applies to every future week with no fill-forward horizon. A
/// user-typed note wins while it exists; deleting it restores the
/// template. Applies only from `effectiveFrom` forward so setting a
/// schedule doesn't visually rewrite past weeks.
struct HabitSchedule {
    /// Mon–Sun template text, one entry per weekday row.
    var texts: [String]
    var effectiveFrom: Date
}

/// Identifies one habit checkbox: a day crossed with a group's subcategory.
struct HabitCellKey: Hashable {
    let date: Date
    let group: String
    let subcategory: String
}

/// One habit category: a named group of checkbox subcategory columns.
struct HabitGroup: Identifiable {
    let id = UUID()
    var name: String
    var subcategories: [String]
}

/// Identifies one category's note box on a given day.
struct HabitNoteKey: Hashable {
    let date: Date
    let group: String
}

/// Everything a habits-edit undo step restores: the group structure plus
/// the check, note, and schedule data that edits change alongside it.
struct HabitsSnapshot {
    let groups: [HabitGroup]
    let checked: Set<HabitCellKey>
    let notes: [HabitNoteKey: String]
    let schedules: [String: HabitSchedule]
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
