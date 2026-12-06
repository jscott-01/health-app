"""Meal-plan calendar: windowed GET and replace-range PUT. The client blindly
re-saves its whole window after every edit, so a PUT that reaches outside its
range — or duplicates rows inside it — would corrupt history."""

WEEK_A = ("2026-01-05", "2026-01-12")
WEEK_B = ("2026-01-12", "2026-01-19")
ALL = {"start": "2026-01-01", "end": "2026-02-01"}


def put(client, window, slots=(), day_counts=()):
    response = client.put("/calendar", json={
        "start": window[0], "end": window[1],
        "slots": list(slots), "day_counts": list(day_counts),
    })
    assert response.status_code == 204, response.text


def get(client, params=ALL):
    response = client.get("/calendar", params=params)
    assert response.status_code == 200
    return response.json()


def slot(date, index=0, foods=None, entries=None):
    return {"date": date, "slot_index": index, "foods": foods or {}, "entries": entries or []}


def entry(name="Airport sandwich", **nutrition):
    return {"id": "e1", "name": name, **nutrition}


def test_round_trip(client):
    put(
        client, WEEK_A,
        slots=[slot("2026-01-05", 1, {"7": 1.5, "9": 2})],
        day_counts=[{"date": "2026-01-06", "slot_count": 5}],
    )
    window = get(client)
    assert window["slots"] == [
        {"date": "2026-01-05", "slot_index": 1, "foods": {"7": 1.5, "9": 2.0}, "entries": []}
    ]
    assert window["day_counts"] == [{"date": "2026-01-06", "slot_count": 5}]


def test_put_only_replaces_its_own_window(client):
    put(client, WEEK_A, slots=[slot("2026-01-05", foods={"1": 1})],
        day_counts=[{"date": "2026-01-05", "slot_count": 3}])
    put(client, WEEK_B, slots=[slot("2026-01-12", foods={"2": 1})],
        day_counts=[{"date": "2026-01-13", "slot_count": 6}])

    # Clearing week A must leave week B exactly as it was.
    put(client, WEEK_A)

    window = get(client)
    assert [s["date"] for s in window["slots"]] == ["2026-01-12"]
    assert window["day_counts"] == [{"date": "2026-01-13", "slot_count": 6}]


def test_resaving_the_same_window_does_not_duplicate(client):
    slots = [slot("2026-01-05", foods={"1": 1}), slot("2026-01-06", 2, entries=[entry()])]
    days = [{"date": "2026-01-05", "slot_count": 3}]
    put(client, WEEK_A, slots, days)
    put(client, WEEK_A, slots, days)
    window = get(client)
    assert len(window["slots"]) == 2
    assert len(window["day_counts"]) == 1


def test_payload_rows_outside_the_declared_range_are_dropped(client):
    put(client, WEEK_B, slots=[slot("2026-01-12", foods={"2": 1})])
    put(
        client, WEEK_A,
        slots=[
            slot("2026-01-04", foods={"1": 1}),   # before start
            slot("2026-01-11", foods={"1": 1}),   # last day inside
            slot("2026-01-12", foods={"1": 1}),   # == end, exclusive
        ],
        day_counts=[{"date": "2026-01-12", "slot_count": 2}],
    )
    window = get(client)
    # Week B's own row survives, un-duplicated; only the in-range row was added.
    assert sorted(s["date"] for s in window["slots"]) == ["2026-01-11", "2026-01-12"]
    assert window["slots"][[s["date"] for s in window["slots"]].index("2026-01-12")]["foods"] == {"2": 1.0}
    assert window["day_counts"] == []


def test_get_window_is_start_inclusive_end_exclusive(client):
    put(client, ("2026-01-01", "2026-02-01"), slots=[
        slot("2026-01-05", foods={"1": 1}),
        slot("2026-01-12", foods={"1": 1}),
    ])
    window = get(client, {"start": WEEK_A[0], "end": WEEK_A[1]})
    assert [s["date"] for s in window["slots"]] == ["2026-01-05"]


def test_empty_slots_are_not_stored(client):
    """Including ones that carry only a `time`, which older app builds sent
    before slot times were removed."""
    put(client, WEEK_A, slots=[
        slot("2026-01-05", 0),
        {"date": "2026-01-05", "slot_index": 1, "time": "07:00", "foods": {}},
    ])
    assert get(client)["slots"] == []


def test_rejects_malformed_or_inverted_ranges(client):
    assert client.get("/calendar", params={"start": "2026-1-5", "end": "2026-01-12"}).status_code == 400
    assert client.get("/calendar", params={"start": "2026-01-12", "end": "2026-01-12"}).status_code == 400
    bad = client.put("/calendar", json={"start": "2026-01-12", "end": "2026-01-05"})
    assert bad.status_code == 400


def test_rejected_put_changes_nothing(client):
    put(client, WEEK_A, slots=[slot("2026-01-05", foods={"1": 1})])
    client.put("/calendar", json={"start": "2026-01-12", "end": "2026-01-05", "slots": []})
    assert len(get(client)["slots"]) == 1


def test_one_off_entries_round_trip_alongside_foods(client):
    put(client, WEEK_A, slots=[slot(
        "2026-01-05", 2, foods={"7": 1},
        entries=[entry(calories=450, protein=22, fat=0), {"id": "e2", "name": "Coffee"}],
    )])
    (stored,) = get(client)["slots"]
    assert stored["foods"] == {"7": 1.0}
    assert stored["entries"] == [
        {"id": "e1", "name": "Airport sandwich", "calories": 450, "fat": 0, "protein": 22,
         "carbs": None, "fiber": None, "sugar": None},
        {"id": "e2", "name": "Coffee", "calories": None, "fat": None, "protein": None,
         "carbs": None, "fiber": None, "sugar": None},
    ]


def test_slot_with_only_a_one_off_entry_is_stored(client):
    put(client, WEEK_A, slots=[slot("2026-01-05", entries=[entry(calories=450)])])
    (stored,) = get(client)["slots"]
    assert stored["foods"] == {}
    assert [e["name"] for e in stored["entries"]] == ["Airport sandwich"]


def test_resaving_without_an_entry_removes_it(client):
    put(client, WEEK_A, slots=[slot("2026-01-05", foods={"7": 1}, entries=[entry()])])
    put(client, WEEK_A, slots=[slot("2026-01-05", foods={"7": 1})])
    (stored,) = get(client)["slots"]
    assert stored["entries"] == []


def test_payload_without_entries_key_still_saves(client):
    """Older app builds don't send the field at all."""
    response = client.put("/calendar", json={
        "start": WEEK_A[0], "end": WEEK_A[1],
        "slots": [{"date": "2026-01-05", "slot_index": 0, "foods": {"7": 1}}],
    })
    assert response.status_code == 204
    assert get(client)["slots"][0]["entries"] == []
