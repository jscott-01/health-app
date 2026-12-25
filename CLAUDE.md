# HealthApp

SwiftUI iOS app plus a FastAPI backend for tracking food items, combos (recipes), and meal planning.

## Layout

- `backend/`: FastAPI + SQLModel + SQLite (`health.db`).
  - Run: `uvicorn main:app --reload --host 127.0.0.1 --port 8000`. Use `--host 0.0.0.0` only for a physical iPhone on a trusted network, because the API has no authentication. A dev server is often already running, so check `ps aux | grep uvicorn` before starting another. With `--reload`, edits to `database.py` and `models.py` apply on save.
  - Tests: `cd backend && .venv/bin/python -m pytest`. `tests/conftest.py` swaps `database.engine` to a temp file, and Claude is stubbed.
- `HealthApp/` + `HealthApp.xcodeproj`: SwiftUI app targeting iOS 17, bundle ID `com.example.HealthApp`. The simulator reaches the backend at `http://127.0.0.1:8000` (see `APIService.swift`).
- `HealthAppTests/`: XCTest unit tests, run inside the app on a simulator.
  - Run: `xcodebuild test -project HealthApp.xcodeproj -scheme HealthApp -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`.
  - Subclass `FakeServerTestCase`, which answers every request so tests never reach a real server. `HealthApp.swift` shows an empty screen during a test run for the same reason.

## Domain model

A `Health` record is either an "Item" (single food, with description and nutrition) or a "Combo" (recipe, with combo_items and instructions). Both share `links` and `tags`. These are all stored as JSON columns via SQLModel `Column(JSON)`.

## Gotchas

### `project.pbxproj` is hand-maintained

It uses deterministic fake IDs (`AAAAAAAAAAAAAAAAAAAAAA01`, `02`, ...), not Xcode-generated UUIDs. A new Swift file must be registered by hand in `PBXBuildFile`, `PBXFileReference`, the group's `children` list, and the `PBXSourcesBuildPhase` `files` list (each target has its own: `06` for the app, `71` for the tests). Otherwise `xcodebuild` fails with "Cannot find 'X' in scope" even though the file exists. Grep `AAAAAAAAAAAAAAAAAAAAAA[0-9]+` to find the next free IDs.

### The signing team lives outside the project file

`project.pbxproj` has no `DEVELOPMENT_TEAM`. The app target's configurations are based on `Signing.xcconfig`, which optionally includes a git-ignored `Local.xcconfig` holding `DEVELOPMENT_TEAM = <id>`. The simulator needs no team. Do not pick a team in Xcode's Signing & Capabilities tab, because that writes the ID back into `project.pbxproj`.

### SQLite drops timezone info

The backend returns datetimes like `"2026-06-25T18:07:26.514469"` (no `Z`, 6-digit microseconds). The custom date decoder in `HealthApp/APIService.swift` appends `Z` when missing and truncates to milliseconds before parsing with `ISO8601DateFormatter`.

### Migrations are ad hoc

There is no migration framework. `SQLModel.metadata.create_all()` creates missing tables but not missing columns, so:

- New columns are added by hand with `ALTER TABLE ... ADD COLUMN ... DEFAULT ...` through `_add_column_if_missing` calls in `init_db()` in `database.py`, which check `PRAGMA table_info` first.
- Column type changes use the rebuild pattern in `_migrate_nutrition_to_real`: rename the table aside, run `create_all()`, copy rows back with values converted in Python (including values inside JSON columns), then drop the old table. `_migrate_health_to_autoincrement` does the same in one transaction, in SQL.

### Daily DB backups

`init_db()` calls `_snapshot_db()` before `create_all()` and the migrations. On the first startup of each day it copies `health.db` to `backend/backups/health-<date>.db` (git-ignored) and keeps the newest 14. Restoring is a manual file swap with the server stopped.

### Nutrition values are numeric

`float | None` in Python and `Double?` in Swift, where None/nil means unknown and is distinct from 0. Conventions to preserve:

1. `NewHealthItem.encode` writes explicit JSON `null` for nil nutrition fields. PATCH uses `exclude_unset`, so omitting the key would make clearing a value impossible.
2. Forms edit nutrition through string buffers (`ComboItemDraft` in `AddHealthView.swift`, `Nutrition.fieldValue`/`fieldText`), because text fields need in-progress text such as a trailing ".".
3. Combo `quantity` and servings stay free-text strings by design ("1 1/2 cups"). Only the six nutrition fields (calories, fat, protein, carbs, fiber, and sugar) are numeric.
4. Numbers are capped where they enter the app (`Nutrition.limited`, `QuantityMath.limited`), because the formatters convert to `Int`, which crashes on huge values. Decode a new nutrition field with `decodeNutrition(forKey:)`.

### Calendar persistence is windowed by design

- Meal-plan state lives in the `calendarslot` and `calendarday` tables (indexed on `date`), served by `GET/PUT /calendar?start&end` with replace-range semantics.
- The app must never load full history. `MealPlanningCoordinator` fetches only the visible week plus or minus 2 weeks.
- `didSet` hooks on its two dictionaries (`slots` and `slotCounts`) debounce-save the whole window, guarded by `isApplyingRemoteData`. Saves stay disabled until a fetch succeeds, so a dead server can't cause the window to be overwritten with empty data.
- Dates travel as `"yyyy-MM-dd"` and times as `"HH:mm"` local wall-clock strings, deliberately not datetimes, to avoid the SQLite timezone issue.
- A slot's foods and one-off entries live together in one `SlotContents`. Views change them through `updateSlot` and the coordinator's other slot methods, which drop emptied slots.
- Undo/redo stacks clear on window refetch because snapshots reference the old window's data.

### Food ids are never reused

`health` is `AUTOINCREMENT` (`sqlite_autoincrement` in `models.py`), because calendar undo and the app's saved servings can still refer to a deleted food's id. Any future rebuild of the table must carry over its `sqlite_sequence` value.

### Deleting a food archives it

`DELETE /health/{id}` always sets `archived` and returns `{"archived": true}`, so past and planned meals keep the food's name and nutrition, and an undo brings back the same id. `GET /health` still returns archived rows. `HealthViewModel` splits them into `healths` (the food list) and `archivedHealths`; anything resolving ids from meal slots must use `foodsByID`. Undoing a delete restores an archived food with `PATCH {"archived": false}`, keeping its id. `init_db()` prunes archived foods that no slot holds any more; this runs only at startup, because deleting a food and clearing a slot are both undoable in the app. If a restart prunes a food before its delete is undone, the app recreates it under a new id.

### The food list's order is stored server-side

`Health.position` orders `GET /health`; it is not in `HealthRead`, and the Swift models do not carry it. New foods take the next position. A drag in the Food tab sends the whole id list to `PUT /health/order`, as does undo/redo; `HealthViewModel` chains those saves so quick drags arrive in order, and reverts the list if a save fails. Reordering is only enabled while the list is unfiltered, so the ids sent are always the complete active list. Rows the client leaves out (archived foods) keep their position.

### Smaller things

- `CalendarView.swift` is split into a `CalendarView+Meals.swift` extension, so members they share must be internal, not private.
- `routers/ai.py` must call `load_dotenv()` itself, because its module-level rate limits read the environment at import, before `main.py`'s call.
- The entry form is driven by one `HealthFormDraft` plus `NutritionDraft` in `AddHealthView.swift`. `APIService` endpoints go through shared `get`/`send`/`put` helpers.
- The Discover section and the Habits feature were removed in December 2026. Leftover `habit*` tables and 10 `source='library'` rows remain in the local `health.db`, unused.

## Adding a field to `Health`

1. Update `models.py`: `Health`, `HealthCreate`, `HealthUpdate`, and `HealthRead`.
2. Add an `_add_column_if_missing` call to `init_db()` in `database.py`.
3. Update `HealthItem.swift` and `NewHealthItem`, including `CodingKeys` and a `decodeIfPresent` fallback in the decoder for old cached data.
4. Update `HealthFormDraft` in `AddHealthView.swift`.
5. If this adds a new Swift file, wire it into `project.pbxproj` by hand.
