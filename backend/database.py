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


def get_session():
    """FastAPI dependency that yields a DB session per request."""
    with Session(engine) as session:
        yield session
