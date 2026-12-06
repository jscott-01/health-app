"""CRUD for Health records, and the null-vs-omitted PATCH convention the
Swift client depends on."""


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


def test_patch_replaces_list_columns(client):
    item = create(client, tags=["a", "b"], combo_items=[{"name": "x"}])
    updated = client.patch(
        f"/health/{item['id']}", json={"tags": ["c"], "combo_items": []}
    ).json()
    assert updated["tags"] == ["c"]
    assert updated["combo_items"] == []


def test_delete_then_gone(client):
    item = create(client)
    assert client.delete(f"/health/{item['id']}").status_code == 204
    assert client.get(f"/health/{item['id']}").status_code == 404
    assert client.delete(f"/health/{item['id']}").status_code == 404
    assert client.patch(f"/health/{item['id']}", json={"title": "x"}).status_code == 404
