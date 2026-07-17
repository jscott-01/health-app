import json

from sqlalchemy import text
from sqlmodel import SQLModel, Session, create_engine

DATABASE_URL = "sqlite:///./health.db"

NUTRITION_COLUMNS = ("calories", "fat", "protein", "carbs", "fiber")

# check_same_thread=False is required for SQLite under FastAPI's threaded workers.
engine = create_engine(
    DATABASE_URL,
    echo=False,
    connect_args={"check_same_thread": False},
)


def init_db() -> None:
    """Create tables. Called once on startup."""
    SQLModel.metadata.create_all(engine)
    _ensure_tags_column()
    _ensure_source_column()
    _ensure_fiber_column()
    _migrate_nutrition_to_real()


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


def get_session():
    """FastAPI dependency that yields a DB session per request."""
    with Session(engine) as session:
        yield session
