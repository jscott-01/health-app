import json
import shutil
from datetime import date
from pathlib import Path

from sqlalchemy import text
from sqlmodel import SQLModel, Session, create_engine

DATABASE_URL = "sqlite:///./health.db"

DB_PATH = Path("./health.db")
BACKUP_DIR = Path("./backups")
BACKUP_KEEP = 14

NUTRITION_COLUMNS = ("calories", "fat", "protein", "carbs", "fiber", "sugar")

# check_same_thread=False is required for SQLite under FastAPI's threaded workers.
engine = create_engine(
    DATABASE_URL,
    echo=False,
    connect_args={"check_same_thread": False},
)


def init_db() -> None:
    """Create tables. Called once on startup."""
    # Snapshot before create_all and the ad-hoc migrations below, so a
    # migration bug can never eat the only copy of the data.
    _snapshot_db()
    SQLModel.metadata.create_all(engine)
    _ensure_tags_column()
    _ensure_source_column()
    _ensure_fiber_column()
    # Before the rebuild below, which copies rows by column name into a
    # table where this column is NOT NULL.
    _ensure_archived_column()
    _ensure_position_column()
    _migrate_nutrition_to_real()
    _ensure_sugar_column()
    _ensure_calendar_entries_column()
    _prune_unused_archived()


def _prune_unused_archived() -> None:
    """Remove archived foods that no meal slot holds any more. A food is
    archived instead of deleted while a meal references it; once those meals
    are cleared it would otherwise stay hidden forever. Done at startup
    rather than when the slot is cleared, because clearing is undoable in the
    app and an undo would bring back a reference to a food already gone."""
    with engine.connect() as conn:
        archived = [row[0] for row in conn.exec_driver_sql("SELECT id FROM health WHERE archived = 1")]
        if not archived:
            return
        in_use: set[str] = set()
        for (foods,) in conn.exec_driver_sql("SELECT foods FROM calendarslot"):
            try:
                in_use.update(json.loads(foods or "{}"))
            except (TypeError, ValueError):
                continue
        for health_id in archived:
            if str(health_id) not in in_use:
                conn.execute(text("DELETE FROM health WHERE id = :id"), {"id": health_id})
        conn.commit()


def _snapshot_db() -> None:
    """Daily disaster-recovery copy of the SQLite file: backups/health-<date>.db,
    written on the first startup of each day, pruned to the newest
    BACKUP_KEEP. Restoring is a manual file swap — this is insurance against
    accidental deletes, migration bugs, and corruption, not user-facing undo."""
    if not DB_PATH.exists():
        return
    BACKUP_DIR.mkdir(exist_ok=True)
    target = BACKUP_DIR / f"health-{date.today().isoformat()}.db"
    if not target.exists():
        shutil.copy2(DB_PATH, target)
    for old in sorted(BACKUP_DIR.glob("health-*.db"))[:-BACKUP_KEEP]:
        old.unlink()


def _to_float_or_none(value):
    """Legacy nutrition value → float, with ''/garbage becoming None (unknown)."""
    if value is None:
        return None
    if isinstance(value, (int, float)):
        return float(value)
    s = str(value).strip()
    if not s:
        return None
    try:
        return float(s)
    except ValueError:
        return None


def _migrate_nutrition_to_real() -> None:
    """One-time table rebuild: nutrition values were TEXT ('' = unknown), now
    REAL (NULL = unknown) — both the five health columns and the same fields
    inside each combo_items JSON entry. SQLite can't ALTER a column's type, so
    the table is renamed aside, recreated from the current model, and copied
    back with values converted."""
    with engine.connect() as conn:
        info = conn.exec_driver_sql("PRAGMA table_info(health)").fetchall()
        types = {row[1]: (row[2] or "").upper() for row in info}
        if types.get("calories", "REAL") in ("REAL", "FLOAT"):
            return
        conn.exec_driver_sql("ALTER TABLE health RENAME TO health_old")
        conn.commit()

    SQLModel.metadata.create_all(engine)

    with engine.connect() as conn:
        rows = conn.exec_driver_sql("SELECT * FROM health_old").mappings().all()
        for row in rows:
            data = dict(row)
            for col in NUTRITION_COLUMNS:
                data[col] = _to_float_or_none(data.get(col))
            try:
                items = json.loads(data.get("combo_items") or "[]")
            except ValueError:
                items = []
            for item in items:
                for col in NUTRITION_COLUMNS:
                    if col in item:
                        item[col] = _to_float_or_none(item[col])
            data["combo_items"] = json.dumps(items)
            columns = ", ".join(data.keys())
            placeholders = ", ".join(f":{k}" for k in data)
            conn.execute(text(f"INSERT INTO health ({columns}) VALUES ({placeholders})"), data)
        conn.exec_driver_sql("DROP TABLE health_old")
        conn.commit()


def _ensure_tags_column() -> None:
    """Add the tags column to health.db files created before tags existed."""
    with engine.connect() as conn:
        columns = {row[1] for row in conn.exec_driver_sql("PRAGMA table_info(health)")}
        if "tags" not in columns:
            conn.exec_driver_sql("ALTER TABLE health ADD COLUMN tags JSON DEFAULT '[]'")
            conn.commit()


def _ensure_source_column() -> None:
    """Add the source column to health.db files created before source existed."""
    with engine.connect() as conn:
        columns = {row[1] for row in conn.exec_driver_sql("PRAGMA table_info(health)")}
        if "source" not in columns:
            conn.exec_driver_sql("ALTER TABLE health ADD COLUMN source TEXT DEFAULT 'user'")
            conn.commit()


def _ensure_fiber_column() -> None:
    """Add the fiber column to health.db files created before fiber existed."""
    with engine.connect() as conn:
        columns = {row[1] for row in conn.exec_driver_sql("PRAGMA table_info(health)")}
        if "fiber" not in columns:
            conn.exec_driver_sql("ALTER TABLE health ADD COLUMN fiber TEXT DEFAULT ''")
            conn.commit()


def _ensure_archived_column() -> None:
    """Add the archived flag to health.db files created before foods could
    be archived. Existing rows read back as not archived."""
    with engine.connect() as conn:
        columns = {row[1] for row in conn.exec_driver_sql("PRAGMA table_info(health)")}
        if "archived" not in columns:
            conn.exec_driver_sql("ALTER TABLE health ADD COLUMN archived BOOLEAN NOT NULL DEFAULT 0")
            conn.commit()


def _ensure_position_column() -> None:
    """Add the list-order column to health.db files created before the food
    list's order was stored, numbering existing rows oldest first: the order
    the list was served in until then, so nothing moves on upgrade."""
    with engine.connect() as conn:
        columns = {row[1] for row in conn.exec_driver_sql("PRAGMA table_info(health)")}
        if "position" in columns:
            return
        conn.exec_driver_sql("ALTER TABLE health ADD COLUMN position INTEGER NOT NULL DEFAULT 0")
        ids = [row[0] for row in conn.exec_driver_sql("SELECT id FROM health ORDER BY created_at, id")]
        for position, health_id in enumerate(ids):
            conn.execute(
                text("UPDATE health SET position = :position WHERE id = :id"),
                {"position": position, "id": health_id},
            )
        conn.commit()


def _ensure_sugar_column() -> None:
    """Add the sugar column to health.db files created before sugar existed.
    REAL from the start (unlike fiber's TEXT) because it postdates the
    nutrition-to-REAL migration — which is also why it runs after it."""
    with engine.connect() as conn:
        columns = {row[1] for row in conn.exec_driver_sql("PRAGMA table_info(health)")}
        if "sugar" not in columns:
            conn.exec_driver_sql("ALTER TABLE health ADD COLUMN sugar REAL")
            conn.commit()


def _ensure_calendar_entries_column() -> None:
    """Add the entries column to calendarslot tables created before one-off
    meal entries existed. Existing rows read back as an empty list."""
    with engine.connect() as conn:
        columns = {row[1] for row in conn.exec_driver_sql("PRAGMA table_info(calendarslot)")}
        if "entries" not in columns:
            conn.exec_driver_sql("ALTER TABLE calendarslot ADD COLUMN entries JSON DEFAULT '[]'")
            conn.commit()


def get_session():
    """FastAPI dependency that yields a DB session per request."""
    with Session(engine) as session:
        yield session
