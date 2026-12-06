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


def slot(date, index=0, time=None, foods=None):
    return {"date": date, "slot_index": index, "time": time, "foods": foods or {}}


def test_round_trip(client):
    put(
        client, WEEK_A,
        slots=[slot("2026-01-05", 1, "08:30", {"7": 1.5, "9": 2})],
        day_counts=[{"date": "2026-01-06", "slot_count": 5}],
    )
    window = get(client)
    assert window["slots"] == [
        {"date": "2026-01-05", "slot_index": 1, "time": "08:30", "foods": {"7": 1.5, "9": 2.0}}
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
    slots = [slot("2026-01-05", foods={"1": 1}), slot("2026-01-06", 2, "12:00")]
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


def test_empty_slots_are_not_stored_but_time_only_slots_are(client):
    put(client, WEEK_A, slots=[
        slot("2026-01-05", 0),
        slot("2026-01-05", 1, time="07:00"),
    ])
    window = get(client)
    assert window["slots"] == [
        {"date": "2026-01-05", "slot_index": 1, "time": "07:00", "foods": {}}
    ]


def test_rejects_malformed_or_inverted_ranges(client):
    assert client.get("/calendar", params={"start": "2026-1-5", "end": "2026-01-12"}).status_code == 400
    assert client.get("/calendar", params={"start": "2026-01-12", "end": "2026-01-12"}).status_code == 400
    bad = client.put("/calendar", json={"start": "2026-01-12", "end": "2026-01-05"})
    assert bad.status_code == 400


def test_rejected_put_changes_nothing(client):
    put(client, WEEK_A, slots=[slot("2026-01-05", foods={"1": 1})])
    client.put("/calendar", json={"start": "2026-01-12", "end": "2026-01-05", "slots": []})
    assert len(get(client)["slots"]) == 1
