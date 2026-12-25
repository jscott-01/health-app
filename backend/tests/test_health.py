"""CRUD for Health records, and the null-vs-omitted PATCH convention the
Swift client depends on."""
import pytest


def create(client, **fields):
    response = client.post("/health", json={"title": "Oats", **fields})
    assert response.status_code == 201
    return response.json()


def test_create_applies_defaults(client):
    item = create(client)
    assert item["id"] is not None
    assert item["category"] == "Item"
    assert item["source"] == "user"
    assert item["calories"] is None
    assert item["combo_items"] == []
    assert item["tags"] == []


def titles(client):
    return [item["title"] for item in client.get("/health").json()]


def reorder(client, ids):
    return client.put("/health/order", json={"ids": ids})


def test_reorder_is_stored_and_new_foods_join_the_end(client):
    a, b, c = (create(client, title=title) for title in "abc")
    assert reorder(client, [c["id"], a["id"], b["id"]]).status_code == 204
    assert titles(client) == ["c", "a", "b"]

    create(client, title="d")
    assert titles(client) == ["c", "a", "b", "d"]


def test_reorder_leaves_unlisted_rows_and_skips_missing_ids(client):
    a, b, c = (create(client, title=title) for title in "abc")
    # b is left out, as an archived food would be; 9999 was never created.
    assert reorder(client, [c["id"], 9999, a["id"]]).status_code == 204
    assert set(titles(client)) == {"a", "b", "c"}
    assert titles(client).index("c") < titles(client).index("a")


def test_reorder_rejects_a_repeated_id(client):
    a = create(client)
    assert reorder(client, [a["id"], a["id"]]).status_code == 400


def test_list_is_oldest_first_and_filters_by_source(client):
    create(client, title="first")
    create(client, title="library one", source="library")
    create(client, title="third")

    everything = client.get("/health").json()
    assert [item["title"] for item in everything] == ["first", "library one", "third"]

    library = client.get("/health", params={"source": "library"}).json()
    assert [item["title"] for item in library] == ["library one"]


def test_get_one_and_missing(client):
    item = create(client)
    assert client.get(f"/health/{item['id']}").json()["title"] == "Oats"
    assert client.get("/health/9999").status_code == 404


def test_patch_omitted_key_leaves_value_alone(client):
    item = create(client, calories=150, protein=5)
    updated = client.patch(f"/health/{item['id']}", json={"title": "Rolled oats"}).json()
    assert updated["title"] == "Rolled oats"
    assert updated["calories"] == 150
    assert updated["protein"] == 5


def test_patch_explicit_null_clears_nutrition(client):
    """The app sends JSON null to clear a value; omitting the key can't do it."""
    item = create(client, calories=150, protein=5)
    updated = client.patch(f"/health/{item['id']}", json={"calories": None}).json()
    assert updated["calories"] is None
    assert updated["protein"] == 5
    assert client.get(f"/health/{item['id']}").json()["calories"] is None


def test_zero_is_stored_as_zero_not_unknown(client):
    item = create(client, fat=0)
    assert item["fat"] == 0
    assert item["fat"] is not None


def test_combo_json_columns_round_trip(client):
    item = create(
        client,
        title="Omelette",
        category="Combo",
        show_nutrition=True,
        combo_items=[
            {"name": "egg", "quantity": "2", "calories": 140, "fat": 10},
            {"name": "salt"},
        ],
        instructions=["Whisk", "Cook"],
        links=[{"title": "Source", "url": "https://example.com/r"}],
        tags=["quick", "breakfast"],
    )
    fetched = client.get(f"/health/{item['id']}").json()
    assert fetched["combo_items"][0] == {
        "name": "egg", "quantity": "2", "calories": 140, "fat": 10,
        "protein": None, "carbs": None, "fiber": None, "sugar": None,
    }
    assert fetched["combo_items"][1]["quantity"] == ""
    assert fetched["combo_items"][1]["calories"] is None
    assert fetched["instructions"] == ["Whisk", "Cook"]
    assert fetched["links"] == [{"title": "Source", "url": "https://example.com/r"}]
    assert fetched["tags"] == ["quick", "breakfast"]


@pytest.mark.parametrize("field", [
    "title", "category", "staple", "description", "source", "archived",
    "combo_items", "instructions", "links", "tags",
])
def test_patch_rejects_null_outside_nutrition(client, field):
    """A stored null in a list column made every later GET /health fail."""
    food = client.post("/health", json={"title": "egg", "tags": ["dairy"]}).json()
    assert client.patch(f"/health/{food['id']}", json={field: None}).status_code == 422
    assert client.get("/health").json() == [food]


def test_patch_replaces_list_columns(client):
    item = create(client, tags=["a", "b"], combo_items=[{"name": "x"}])
    updated = client.patch(
        f"/health/{item['id']}", json={"tags": ["c"], "combo_items": []}
    ).json()
    assert updated["tags"] == ["c"]
    assert updated["combo_items"] == []


def test_deleted_food_is_archived_until_the_next_startup(client):
    import database

    item = create(client)
    assert client.delete(f"/health/{item['id']}").json() == {"archived": True}
    assert client.get(f"/health/{item['id']}").json()["archived"] is True

    database.init_db()
    assert client.get(f"/health/{item['id']}").status_code == 404
    assert client.delete(f"/health/{item['id']}").status_code == 404
    assert client.patch(f"/health/{item['id']}", json={"title": "x"}).status_code == 404


def assign_to_meal(client, health_id):
    response = client.put("/calendar", json={
        "start": "2026-01-05", "end": "2026-01-12",
        "slots": [{"date": "2026-01-05", "slot_index": 0, "foods": {str(health_id): 1.5}, "entries": []}],
        "day_counts": [],
    })
    assert response.status_code == 204, response.text


def test_deleting_a_food_leaves_its_meals_alone(client):
    used = create(client, title="Yogurt", calories=120)
    assign_to_meal(client, used["id"])

    assert client.delete(f"/health/{used['id']}").json() == {"archived": True}

    # Still readable, flagged, with its nutrition intact; the meal is untouched.
    kept = client.get(f"/health/{used['id']}").json()
    assert kept["archived"] is True
    assert kept["calories"] == 120
    assert [item["title"] for item in client.get("/health").json()] == ["Yogurt"]
    window = client.get("/calendar", params={"start": "2026-01-01", "end": "2026-02-01"}).json()
    assert window["slots"][0]["foods"] == {str(used["id"]): 1.5}


def test_a_deleted_food_no_meal_holds_can_be_restored_under_its_id(client):
    """The app's older undo steps, and meals added after the undo, both rely
    on the id staying the same."""
    item = create(client)
    assert item["archived"] is False
    client.delete(f"/health/{item['id']}")

    restored = client.patch(f"/health/{item['id']}", json={"archived": False}).json()
    assert restored["id"] == item["id"]
    assert restored["archived"] is False


def test_patch_without_archived_leaves_the_flag_alone(client):
    item = create(client)
    assign_to_meal(client, item["id"])
    client.delete(f"/health/{item['id']}")
    assert client.patch(f"/health/{item['id']}", json={"title": "Renamed"}).json()["archived"] is True


def test_startup_prunes_archived_foods_no_meal_holds(client):
    import database

    unused = create(client, title="Meal since cleared")
    held = create(client, title="Still in a meal")
    # assign_to_meal replaces the week, so after the loop only the second
    # food is still held.
    for item in (unused, held):
        assign_to_meal(client, item["id"])
        assert client.delete(f"/health/{item['id']}").json() == {"archived": True}

    database.init_db()
    assert client.get(f"/health/{unused['id']}").status_code == 404
    assert client.get(f"/health/{held['id']}").json()["archived"] is True


def test_a_deleted_foods_id_is_not_reused(client):
    import database

    deleted = create(client, title="old")["id"]
    client.delete(f"/health/{deleted}")
    database.init_db()   # removes the row itself
    assert create(client, title="new")["id"] > deleted
