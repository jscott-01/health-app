"""Habits: wholesale structure replace with validation, replace-range day
data, and the stats that back the delete confirmation."""
import pytest

from routers.habits import MAX_HABIT_CATEGORIES, MAX_HABIT_SUBCATEGORIES

WEEK_A = ("2026-01-05", "2026-01-12")
WEEK_B = ("2026-01-12", "2026-01-19")
ALL = {"start": "2026-01-01", "end": "2026-02-01"}


def put_structure(client, categories):
    return client.put("/habits/structure", json={"categories": categories})


def put_days(client, window, checks=(), notes=()):
    response = client.put("/habits/days", json={
        "start": window[0], "end": window[1],
        "checks": list(checks), "notes": list(notes),
    })
    assert response.status_code == 204, response.text


def get_days(client, params=ALL):
    return client.get("/habits/days", params=params).json()


def check(date, category="Fitness", subcategory=""):
    return {"date": date, "category": category, "subcategory": subcategory}


def note(date, text, category="Fitness"):
    return {"date": date, "category": category, "text": text}


# ── Structure ────────────────────────────────────────────────────────────────

def test_structure_round_trip_keeps_order_and_trims_names(client):
    schedule = ["Run", "", "Lift", "", "Run", "", "Rest"]
    assert put_structure(client, [
        {"name": "  Fitness ", "subcategories": [" Cardio", "Weights "], "color": "blue",
         "schedule": schedule, "schedule_effective_from": "2026-01-05"},
        {"name": "Reading", "collapsed": True},
    ]).status_code == 204

    categories = client.get("/habits/structure").json()["categories"]
    assert [c["name"] for c in categories] == ["Fitness", "Reading"]
    assert categories[0]["subcategories"] == ["Cardio", "Weights"]
    assert categories[0]["color"] == "blue"
    assert categories[0]["schedule"] == schedule
    assert categories[0]["schedule_effective_from"] == "2026-01-05"
    assert categories[1]["collapsed"] is True
    assert categories[1]["color"] is None
    assert categories[1]["schedule"] is None


def test_structure_put_replaces_wholesale(client):
    put_structure(client, [{"name": "A"}, {"name": "B"}])
    put_structure(client, [{"name": "B"}, {"name": "C"}])
    names = [c["name"] for c in client.get("/habits/structure").json()["categories"]]
    assert names == ["B", "C"]


def test_empty_structure_is_allowed(client):
    """Deleting every category is the client's soft factory reset."""
    put_structure(client, [{"name": "A"}])
    assert put_structure(client, []).status_code == 204
    assert client.get("/habits/structure").json()["categories"] == []


@pytest.mark.parametrize("categories", [
    [{"name": "   "}],
    [{"name": "Fitness"}, {"name": "fitness "}],
    [{"name": "A", "subcategories": ["x", ""]}],
    [{"name": "A", "subcategories": ["Run", "run"]}],
    [{"name": "A", "subcategories": [f"c{i}" for i in range(MAX_HABIT_SUBCATEGORIES + 1)]}],
    [{"name": f"cat{i}"} for i in range(MAX_HABIT_CATEGORIES + 1)],
    [{"name": "A", "color": "chartreuse"}],
    [{"name": "A", "schedule": ["only", "three", "days"]}],
    [{"name": "A", "schedule_effective_from": "Jan 5"}],
], ids=[
    "blank name", "duplicate names", "blank column", "duplicate columns",
    "too many columns", "too many categories", "unknown color",
    "short schedule", "bad schedule date",
])
def test_invalid_structure_is_rejected_and_leaves_existing_intact(client, categories):
    put_structure(client, [{"name": "Keep"}])
    assert put_structure(client, categories).status_code == 400
    names = [c["name"] for c in client.get("/habits/structure").json()["categories"]]
    assert names == ["Keep"]


def test_limits_are_inclusive(client):
    categories = [
        {"name": f"cat{i}", "subcategories": [f"c{j}" for j in range(MAX_HABIT_SUBCATEGORIES)]}
        for i in range(MAX_HABIT_CATEGORIES)
    ]
    assert put_structure(client, categories).status_code == 204


# ── Days ─────────────────────────────────────────────────────────────────────

def test_days_round_trip(client):
    put_days(
        client, WEEK_A,
        checks=[check("2026-01-05"), check("2026-01-05", subcategory="Cardio")],
        notes=[note("2026-01-06", "5k easy")],
    )
    days = get_days(client)
    assert sorted(c["subcategory"] for c in days["checks"]) == ["", "Cardio"]
    assert days["notes"] == [{"date": "2026-01-06", "category": "Fitness", "text": "5k easy"}]


def test_days_put_only_replaces_its_own_window(client):
    put_days(client, WEEK_A, checks=[check("2026-01-05")], notes=[note("2026-01-05", "a")])
    put_days(client, WEEK_B, checks=[check("2026-01-12")], notes=[note("2026-01-13", "b")])

    put_days(client, WEEK_A)

    days = get_days(client)
    assert [c["date"] for c in days["checks"]] == ["2026-01-12"]
    assert [n["text"] for n in days["notes"]] == ["b"]


def test_days_resave_does_not_duplicate(client):
    checks = [check("2026-01-05"), check("2026-01-06")]
    notes = [note("2026-01-05", "a")]
    put_days(client, WEEK_A, checks, notes)
    put_days(client, WEEK_A, checks, notes)
    days = get_days(client)
    assert len(days["checks"]) == 2
    assert len(days["notes"]) == 1


def test_days_rows_outside_range_and_empty_notes_are_dropped(client):
    put_days(
        client, WEEK_A,
        checks=[check("2026-01-04"), check("2026-01-11"), check("2026-01-12")],
        notes=[note("2026-01-05", ""), note("2026-01-12", "outside"), note("2026-01-07", "kept")],
    )
    days = get_days(client)
    assert [c["date"] for c in days["checks"]] == ["2026-01-11"]
    assert [n["text"] for n in days["notes"]] == ["kept"]


def test_days_get_is_end_exclusive_and_validates(client):
    put_days(client, ("2026-01-01", "2026-02-01"),
             checks=[check("2026-01-05"), check("2026-01-12")])
    days = get_days(client, {"start": WEEK_A[0], "end": WEEK_A[1]})
    assert [c["date"] for c in days["checks"]] == ["2026-01-05"]
    assert client.get("/habits/days", params={"start": "x", "end": "y"}).status_code == 400
    bad = client.put("/habits/days", json={"start": "2026-01-12", "end": "2026-01-05"})
    assert bad.status_code == 400


# ── Category stats ───────────────────────────────────────────────────────────

def test_category_stats_count_across_all_dates(client):
    put_days(client, WEEK_A,
             checks=[check("2026-01-05"), check("2026-01-05", subcategory="Cardio"),
                     check("2026-01-06", category="Reading")],
             notes=[note("2026-01-05", "a")])
    put_days(client, ("2027-06-01", "2027-06-08"),
             checks=[check("2027-06-01", subcategory="Cardio")],
             notes=[note("2027-06-02", "far future")])

    stats = client.get("/habits/category-stats", params={"name": "Fitness"}).json()
    assert stats == {"checks": 3, "notes": 2}

    # Notes are category-level, so a column's stats never count them.
    column = client.get(
        "/habits/category-stats", params={"name": "Fitness", "subcategory": "Cardio"}
    ).json()
    assert column == {"checks": 2, "notes": 0}

    assert client.get("/habits/category-stats", params={"name": "Nope"}).json() == {
        "checks": 0, "notes": 0,
    }
