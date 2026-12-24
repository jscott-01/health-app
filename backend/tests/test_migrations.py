"""init_db() runs unattended on every startup against the only copy of the
data, so the ad hoc migrations and the daily snapshot get their own tests."""
import json
import sqlite3
from datetime import date

import pytest
from sqlalchemy.exc import OperationalError

import database

# The schema as it was before tags, source, fiber and sugar existed, with
# nutrition stored as TEXT ('' = unknown). The habitcategory table is from the
# removed habits feature: databases that still hold it must start up cleanly.
OLD_SCHEMA = """
CREATE TABLE health (
    id INTEGER PRIMARY KEY,
    title TEXT NOT NULL,
    category TEXT NOT NULL,
    breakfast BOOLEAN NOT NULL,
    lunch BOOLEAN NOT NULL,
    dinner BOOLEAN NOT NULL,
    snack BOOLEAN NOT NULL,
    staple BOOLEAN NOT NULL,
    description TEXT NOT NULL,
    show_quantity BOOLEAN NOT NULL,
    show_nutrition BOOLEAN NOT NULL,
    created_at DATETIME NOT NULL,
    calories TEXT,
    fat TEXT,
    protein TEXT,
    carbs TEXT,
    combo_items JSON,
    instructions JSON,
    links JSON
);
CREATE TABLE calendarslot (
    id INTEGER PRIMARY KEY,
    date TEXT NOT NULL,
    slot_index INTEGER NOT NULL,
    time TEXT,
    foods JSON
);
CREATE TABLE habitcategory (
    id INTEGER PRIMARY KEY,
    user_id TEXT NOT NULL,
    name TEXT NOT NULL,
    position INTEGER NOT NULL,
    subcategories JSON,
    collapsed BOOLEAN NOT NULL,
    schedule JSON,
    schedule_effective_from TEXT
);
"""


def make_old_database(path):
    conn = sqlite3.connect(path)
    conn.executescript(OLD_SCHEMA)
    conn.execute(
        "INSERT INTO health VALUES (1, 'Oats', 'Item', 1, 0, 0, 0, 1, 'plain', 0, 0,"
        " '2026-01-01 08:00:00.000000', '150', '', 'abc', '27.5', '[]', '[]', '[]')"
    )
    combo_items = json.dumps([
        {"name": "egg", "quantity": "2", "calories": "140", "fat": "", "protein": "12.5"},
        {"name": "salt", "quantity": ""},
    ])
    conn.execute(
        "INSERT INTO health VALUES (2, 'Omelette', 'Combo', 1, 0, 0, 0, 0, '', 0, 1,"
        " '2026-01-02 08:00:00.000000', '', '', '', '', ?, ?, ?)",
        (combo_items, json.dumps(["Whisk", "Cook"]),
         json.dumps([{"title": "", "url": "https://example.com"}])),
    )
    conn.execute(
        "INSERT INTO calendarslot VALUES (1, '2026-01-05', 2, '12:30', '{\"1\": 1.5}')"
    )
    conn.execute("INSERT INTO calendarslot VALUES (2, '2026-01-06', 0, '07:00', '{}')")
    conn.execute(
        "INSERT INTO habitcategory VALUES (1, 'local', 'Fitness', 0, '[\"Cardio\"]', 0, NULL, NULL)"
    )
    conn.commit()
    conn.close()


def make_database_without_autoincrement(path):
    """Today's schema, except that health still reuses deleted ids."""
    database.init_db()
    conn = sqlite3.connect(path)
    sql = conn.execute("SELECT sql FROM sqlite_master WHERE name = 'health'").fetchone()[0]
    conn.execute("DROP TABLE health")
    conn.execute(sql.replace("AUTOINCREMENT", ""))
    conn.executemany(
        "INSERT INTO health (id, title, category, breakfast, lunch, dinner, snack, staple,"
        " description, show_quantity, show_nutrition, source, archived, position, created_at,"
        " calories, tags, combo_items, instructions, links) VALUES (?, ?, 'Item', 0, 0, 0, 0, 0, '', 0, 0, 'user', ?, ?,"
        " '2026-01-01 08:00:00.000000', 12.5, '[\"t\"]', '[]', '[]', '[]')",
        [(1, "Oats", 0, 1), (4, "Eggs", 0, 0), (6, "Unused", 1, 2)],
    )
    conn.commit()
    return conn


def health_rows(conn):
    conn.row_factory = sqlite3.Row
    return [dict(row) for row in conn.execute("SELECT * FROM health WHERE archived = 0 ORDER BY id")]


def column_types(path, table):
    conn = sqlite3.connect(path)
    try:
        return {row[1]: row[2].upper() for row in conn.execute(f"PRAGMA table_info({table})")}
    finally:
        conn.close()


def test_old_database_is_upgraded_without_losing_rows(db, client_factory):
    make_old_database(db)

    with client_factory() as client:
        items = client.get("/health").json()
        calendar = client.get("/calendar", params={"start": "2026-01-01", "end": "2026-02-01"}).json()

    types = column_types(db, "health")
    for column in database.NUTRITION_COLUMNS:
        assert types[column] in ("REAL", "FLOAT"), column
    assert {"tags", "source"} <= types.keys()
    # Slots saved before one-off entries existed read back with none. The
    # old `time` column is ignored, and a slot that held only a time is gone.
    assert calendar["slots"] == [{
        "date": "2026-01-05", "slot_index": 2, "foods": {"1": 1.5}, "entries": [],
    }]

    # Leftover tables from removed features are left alone, not dropped.
    assert "name" in column_types(db, "habitcategory")

    oats, omelette = items
    assert oats["title"] == "Oats"
    assert oats["description"] == "plain"
    assert oats["breakfast"] is True and oats["staple"] is True
    # '150' → 150.0, '' → unknown, garbage → unknown, new columns → unknown.
    assert oats["calories"] == 150.0
    assert oats["fat"] is None
    assert oats["protein"] is None
    assert oats["carbs"] == 27.5
    assert oats["fiber"] is None
    assert oats["sugar"] is None
    assert oats["tags"] == []
    assert oats["source"] == "user"

    assert omelette["calories"] is None
    assert omelette["show_nutrition"] is True
    egg, salt = omelette["combo_items"]
    assert egg["calories"] == 140.0
    assert egg["fat"] is None
    assert egg["protein"] == 12.5
    assert salt["name"] == "salt" and salt["calories"] is None
    assert omelette["instructions"] == ["Whisk", "Cook"]
    assert omelette["links"] == [{"title": "", "url": "https://example.com"}]


def test_upgraded_database_accepts_new_writes(db, client_factory):
    make_old_database(db)
    with client_factory() as client:
        created = client.post("/health", json={"title": "New", "sugar": 4, "tags": ["t"]})
        assert created.status_code == 201
        assert created.json()["id"] == 3
        patched = client.patch("/health/1", json={"fiber": 4.5}).json()
        assert patched["fiber"] == 4.5
        assert patched["calories"] == 150.0


def test_upgrade_keeps_the_list_order_and_makes_it_reorderable(db, client_factory):
    make_old_database(db)
    with client_factory() as client:
        assert [item["title"] for item in client.get("/health").json()] == ["Oats", "Omelette"]
        assert client.put("/health/order", json={"ids": [2, 1]}).status_code == 204
        assert [item["title"] for item in client.get("/health").json()] == ["Omelette", "Oats"]


def test_init_db_is_idempotent(db, client_factory):
    make_old_database(db)
    with client_factory() as client:
        first = client.get("/health").json()
    database.init_db()
    with client_factory() as client:
        assert client.get("/health").json() == first
    conn = sqlite3.connect(db)
    tables = {row[0] for row in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    conn.close()
    assert "health_old" not in tables


def test_fresh_database_starts_empty_with_no_backup(db, client_factory, tmp_path):
    assert not db.exists()
    with client_factory() as client:
        assert client.get("/health").json() == []
        assert client.get("/calendar", params={"start": "2026-01-05", "end": "2026-01-12"}).json() == {
            "slots": [], "day_counts": [],
        }
    assert not (tmp_path / "backups").exists()


def test_snapshot_is_taken_before_migrating(db, tmp_path):
    """The backup must hold the pre-migration file, not the migrated one."""
    make_old_database(db)
    database.init_db()
    backup = tmp_path / "backups" / f"health-{date.today().isoformat()}.db"
    assert backup.exists()
    assert column_types(backup, "health")["calories"] == "TEXT"
    assert column_types(db, "health")["calories"] in ("REAL", "FLOAT")


def test_snapshot_is_once_per_day_and_prunes_old_copies(db, tmp_path):
    make_old_database(db)
    backups = tmp_path / "backups"
    backups.mkdir()
    old_names = [f"health-2025-01-{day:02d}.db" for day in range(1, 21)]
    for name in old_names:
        (backups / name).write_bytes(b"old")

    database.init_db()
    today = backups / f"health-{date.today().isoformat()}.db"
    first_copy = today.read_bytes()

    # A later startup the same day must not overwrite the day's snapshot.
    conn = sqlite3.connect(db)
    conn.execute("DELETE FROM health")
    conn.commit()
    conn.close()
    database.init_db()
    assert today.read_bytes() == first_copy

    remaining = sorted(p.name for p in backups.glob("health-*.db"))
    assert len(remaining) == database.BACKUP_KEEP
    assert remaining == old_names[-(database.BACKUP_KEEP - 1):] + [today.name]


def test_autoincrement_rebuild_keeps_rows_and_skips_pruned_ids(db, client_factory):
    conn = make_database_without_autoincrement(db)
    before = health_rows(conn)
    with client_factory() as client:
        assert [item["title"] for item in client.get("/health").json()] == ["Eggs", "Oats"]
        # 6 was archived and pruned during this same startup.
        assert client.post("/health", json={"title": "New"}).json()["id"] == 7
    assert health_rows(conn)[:2] == before
    conn.close()


def test_autoincrement_rebuild_skips_ids_meals_still_hold(db, client_factory):
    conn = make_database_without_autoincrement(db)
    conn.execute(
        "INSERT INTO calendarslot (date, slot_index, foods, entries)"
        " VALUES ('2026-01-05', 0, '{\"9\": 1}', '[]')"
    )
    conn.commit()
    conn.close()
    with client_factory() as client:
        assert client.post("/health", json={"title": "New"}).json()["id"] == 10


def test_failed_autoincrement_rebuild_leaves_the_table_alone(db):
    conn = make_database_without_autoincrement(db)
    # A column the model doesn't have makes the copy fail.
    conn.execute("ALTER TABLE health ADD COLUMN unknown TEXT")
    conn.commit()
    before = health_rows(conn)
    with pytest.raises(OperationalError):
        database.init_db()
    assert health_rows(conn) == before
    assert not conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'health_old'").fetchone()
    conn.close()
