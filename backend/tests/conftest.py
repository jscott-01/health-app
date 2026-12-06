"""Shared fixtures. Every test runs against a throwaway SQLite file — the
`db` fixture is autouse so no test can reach the real health.db or backups/."""
import pytest
from fastapi.testclient import TestClient
from sqlmodel import create_engine

import database


@pytest.fixture(autouse=True)
def db(tmp_path, monkeypatch):
    """Point the database module at a temp file. database.py's functions look
    `engine` up at call time, so swapping the module attribute redirects
    init_db, the migrations, and every request session."""
    path = tmp_path / "health.db"
    engine = create_engine(
        f"sqlite:///{path}",
        connect_args={"check_same_thread": False},
    )
    monkeypatch.setattr(database, "engine", engine)
    monkeypatch.setattr(database, "DB_PATH", path)
    monkeypatch.setattr(database, "BACKUP_DIR", tmp_path / "backups")
    yield path
    engine.dispose()


@pytest.fixture
def client(db):
    """The app with its startup run (init_db) against the temp database."""
    from main import app
    from routers import ai

    ai._recent_ai_calls.clear()
    with TestClient(app) as test_client:
        yield test_client
    ai._recent_ai_calls.clear()


@pytest.fixture
def client_factory(db):
    """For tests that must prepare the database file *before* startup runs:
    call it to get a client context manager whose entry runs init_db."""
    from main import app

    return lambda: TestClient(app)
