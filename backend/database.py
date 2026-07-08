from sqlmodel import SQLModel, Session, create_engine

DATABASE_URL = "sqlite:///./health.db"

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
