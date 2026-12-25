"""The AI router's pure helpers, endpoints, and rate limiter. Nothing here
reaches the network or the Anthropic API: Claude is stubbed."""
from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from routers import ai


def message(text):
    return SimpleNamespace(content=[SimpleNamespace(type="text", text=text)])


# ── Response parsing ─────────────────────────────────────────────────────────

@pytest.mark.parametrize("raw", [
    '{"title": "Soup"}',
    '  {"title": "Soup"}\n',
    '```json\n{"title": "Soup"}\n```',
    '```\n{"title": "Soup"}\n```',
])
def test_parse_ai_json_accepts_bare_and_fenced_json(raw):
    assert ai._parse_ai_json(message(raw)) == {"title": "Soup"}


def test_parse_ai_json_maps_garbage_to_502():
    with pytest.raises(HTTPException) as error:
        ai._parse_ai_json(message("Sure! Here's your recipe:"))
    assert error.value.status_code == 502


def test_parse_ai_json_skips_a_leading_thinking_block():
    thinking = SimpleNamespace(type="thinking", thinking="", signature="x")
    reply = SimpleNamespace(content=[thinking, *message('{"title": "Soup"}').content])
    assert ai._parse_ai_json(reply) == {"title": "Soup"}


def test_parse_ai_json_maps_a_reply_without_text_to_502():
    with pytest.raises(HTTPException) as error:
        ai._parse_ai_json(SimpleNamespace(content=[]))
    assert error.value.status_code == 502


@pytest.mark.parametrize("carbs, fiber, expected", [
    (30, 8, 22),
    (30, None, 30),
    (5, 9, 0),        # clamped, never negative
    (None, 4, None),  # unknown carbs stays unknown
    (0, 0, 0),
])
def test_compute_net_carbs(carbs, fiber, expected):
    assert ai._compute_net_carbs(carbs, fiber) == expected


def fake_anthropic(monkeypatch, text, stop_reason):
    """Stand in for the Anthropic client, one level below the `_ask_claude`
    stub the endpoint tests use, and record what it was asked for."""
    seen = {}

    def create(**kwargs):
        seen.update(kwargs)
        return SimpleNamespace(
            content=[SimpleNamespace(type="text", text=text)], stop_reason=stop_reason
        )

    client = SimpleNamespace(messages=SimpleNamespace(create=create))
    monkeypatch.setenv("ANTHROPIC_API_KEY", "test-key")
    monkeypatch.setattr(ai.anthropic, "Anthropic", lambda api_key: client)
    return seen


def test_a_reply_cut_off_at_the_token_cap_says_so(monkeypatch):
    fake_anthropic(monkeypatch, '{"title": "Soup", "instructions": ["Chop', "max_tokens")
    with pytest.raises(HTTPException) as error:
        ai._ask_claude(ai.MODEL_FAST, "a very long recipe")
    assert error.value.status_code == 502
    assert error.value.detail == ai.TRUNCATED_DETAIL


def test_a_complete_reply_is_parsed(monkeypatch):
    seen = fake_anthropic(monkeypatch, '{"title": "Soup"}', "end_turn")
    assert ai._ask_claude(ai.MODEL_FAST, "soup") == {"title": "Soup"}
    assert seen["max_tokens"] == ai.MAX_REPLY_TOKENS


def test_only_the_fast_model_is_sent_an_effort_level(monkeypatch):
    seen = fake_anthropic(monkeypatch, "{}", "end_turn")
    ai._ask_claude(ai.MODEL_FAST, "soup")
    assert seen["output_config"] == {"effort": "low"}
    seen.clear()
    ai._ask_claude(ai.MODEL_SMART, "soup", system="Be brief")
    assert "output_config" not in seen
    assert seen["system"] == "Be brief"


def test_a_declined_request_says_so(monkeypatch):
    fake_anthropic(monkeypatch, "", "refusal")
    with pytest.raises(HTTPException) as error:
        ai._ask_claude(ai.MODEL_FAST, "soup")
    assert error.value.status_code == 502
    assert error.value.detail == ai.REFUSED_DETAIL


# ── Rate limiting and the estimate endpoint ──────────────────────────────────

@pytest.fixture
def claude(monkeypatch):
    """Replace the Claude call with a stub that records how often it ran."""
    calls = []

    def fake_ask(model, content, system=None):
        calls.append(content)
        return [{"name": "oats", "calories": 150, "fat": 3, "protein": 5,
                 "carbs": 27, "fiber": 4, "sugar": None}]

    monkeypatch.setattr(ai, "_ask_claude", fake_ask)
    return calls


def estimate(client, client_id="device-a"):
    return client.post(
        "/nutrition/estimate",
        json={"items": [{"name": "oats", "quantity": "1/2 cup"}]},
        headers={"X-Client-ID": client_id},
    )


def test_estimate_adds_server_computed_net_carbs(client, claude):
    response = estimate(client)
    assert response.status_code == 200
    (item,) = response.json()["items"]
    assert item["net_carbs"] == 23
    assert item["sugar"] is None
    assert "oats, 1/2 cup" in claude[0]


def test_burst_limit_blocks_before_reaching_claude(client, claude, monkeypatch):
    monkeypatch.setattr(ai, "AI_BURST_LIMIT", 2)
    assert estimate(client).status_code == 200
    assert estimate(client).status_code == 200
    assert estimate(client).status_code == 429
    assert len(claude) == 2
    # Limits are per client: another device is unaffected.
    assert estimate(client, "device-b").status_code == 200


def test_daily_limit_blocks_and_is_per_client(client, claude, monkeypatch):
    monkeypatch.setattr(ai, "AI_DAILY_LIMIT", 2)
    assert estimate(client).status_code == 200
    assert estimate(client).status_code == 200
    blocked = estimate(client)
    assert blocked.status_code == 429
    assert "today's AI limit" in blocked.json()["detail"]
    assert len(claude) == 2
    assert estimate(client, "device-b").status_code == 200


def test_daily_limit_survives_a_restart(client, claude, monkeypatch):
    """The burst window is in-memory; the daily count is in the database."""
    monkeypatch.setattr(ai, "AI_DAILY_LIMIT", 1)
    assert estimate(client).status_code == 200
    ai._recent_ai_calls.clear()
    assert estimate(client).status_code == 429


def test_failed_calls_still_count_against_quota(client, monkeypatch):
    def failing(model, content, system=None):
        raise HTTPException(status_code=503, detail="down")

    monkeypatch.setattr(ai, "_ask_claude", failing)
    monkeypatch.setattr(ai, "AI_DAILY_LIMIT", 1)
    assert estimate(client).status_code == 503
    assert estimate(client).status_code == 429


# ── Recipe endpoints: tolerating off-format replies ──────────────────────────

def stub_claude(monkeypatch, reply):
    seen = {}

    def fake_ask(model, content, system=None):
        seen["model"] = model
        return reply

    monkeypatch.setattr(ai, "_ask_claude", fake_ask)
    return seen


def generate(client, **body):
    return client.post("/combo/generate", json={"description": "soup", **body})


def edit(client):
    return client.post("/combo/edit", json={
        "combo_items": [{"name": "egg", "quantity": "2"}],
        "instructions": ["Whisk"],
        "edit_instruction": "double it",
    })


def test_generate_returns_recipe_and_uses_fast_model_without_image(client, monkeypatch):
    seen = stub_claude(monkeypatch, {
        "title": "Soup",
        "combo_items": [{"name": "carrot", "quantity": "2"}],
        "instructions": ["Chop", "Simmer"],
    })
    body = generate(client).json()
    assert body["title"] == "Soup"
    assert [item["name"] for item in body["combo_items"]] == ["carrot"]
    assert body["instructions"] == ["Chop", "Simmer"]
    assert seen["model"] == ai.MODEL_FAST


@pytest.mark.parametrize("is_structured, model", [(True, ai.MODEL_FAST), (False, ai.MODEL_SMART)])
def test_generate_from_a_link_reads_it_and_links_back(client, monkeypatch, is_structured, model):
    monkeypatch.setattr(ai, "fetch_url_content", lambda url: ("two carrots", is_structured))
    seen = {}

    def fake_ask(model, content, system=None):
        seen.update(model=model, content=content)
        return {"title": "Soup", "combo_items": [], "instructions": []}

    monkeypatch.setattr(ai, "_ask_claude", fake_ask)
    response = generate(client, url=" https://recipes.example/soup ")
    assert response.status_code == 200
    assert seen["model"] == model
    assert "two carrots" in seen["content"][0]["text"]
    assert response.json()["links"] == [
        {"title": "Recipe Source", "url": "https://recipes.example/soup"}
    ]


def test_a_link_typed_without_https_is_completed_and_saved_that_way(client, monkeypatch):
    fetched = []

    def fake_fetch(url):
        fetched.append(url)
        return "two carrots", True

    monkeypatch.setattr(ai, "fetch_url_content", fake_fetch)
    stub_claude(monkeypatch, {"title": "Soup"})
    links = generate(client, url="recipes.example/soup").json()["links"]
    assert fetched == ["https://recipes.example/soup"]
    assert links[0]["url"] == "https://recipes.example/soup"
    assert generate(client, url="  ").json()["links"] == []


def test_generate_uses_smart_model_for_images(client, monkeypatch):
    seen = stub_claude(monkeypatch, {"title": "Soup"})
    assert generate(client, image_base64="aGk=").status_code == 200
    assert seen["model"] == ai.MODEL_SMART


@pytest.mark.parametrize("reply", [[{"name": "carrot"}], "just text", None, 3])
def test_non_object_reply_is_a_502_not_a_crash(client, monkeypatch, reply):
    stub_claude(monkeypatch, reply)
    for response in (generate(client), edit(client)):
        assert response.status_code == 502
        assert "unexpected format" in response.json()["detail"]


def test_one_malformed_ingredient_does_not_discard_the_rest(client, monkeypatch):
    stub_claude(monkeypatch, {
        "title": None,
        "combo_items": [
            {"name": "carrot", "quantity": "2"},
            {"quantity": "1 cup"},            # no name
            "onion",                          # not an object
            {"name": "salt", "calories": "lots"},
            {"name": "stock", "quantity": "1 l", "unit": "ignored"},
        ],
        "instructions": ["Chop", 7, None, "Simmer"],
    })
    response = generate(client)
    body = response.json()
    assert response.status_code == 200
    assert [item["name"] for item in body["combo_items"]] == ["carrot", "stock"]
    assert body["instructions"] == ["Chop", "Simmer"]
    assert body["title"] == ""


def test_wrongly_typed_lists_become_empty(client, monkeypatch):
    stub_claude(monkeypatch, {"combo_items": "carrot, onion", "instructions": {"1": "Chop"}})
    body = generate(client).json()
    assert body["combo_items"] == []
    assert body["instructions"] == []


@pytest.mark.parametrize("combo_items", [
    [],                                               # every ingredient gone
    "egg, milk",                                      # not a list
    [{"name": "egg", "quantity": "4"}, {"quantity": "1 cup"}],  # one entry malformed
])
def test_edit_rejects_a_reply_that_would_lose_ingredients(client, monkeypatch, combo_items):
    """An edit hands back the user's whole recipe, so unlike generate it
    can't skip what it can't read: that would delete existing ingredients."""
    stub_claude(monkeypatch, {"combo_items": combo_items, "instructions": ["Whisk"]})
    response = edit(client)
    assert response.status_code == 502
    assert "unexpected format" in response.json()["detail"]


def test_edit_returns_a_well_formed_reply(client, monkeypatch):
    stub_claude(monkeypatch, {
        "combo_items": [{"name": "egg", "quantity": "4"}],
        "instructions": ["Whisk", 7, "Fry"],
    })
    body = edit(client).json()
    assert body["combo_items"][0]["quantity"] == "4"
    assert body["instructions"] == ["Whisk", "Fry"]


@pytest.mark.parametrize("reply", [
    {"items": []},
    [{"calories": 100}],
    ["oats"],
    [{"name": "oats", "calories": "many"}],
])
def test_estimate_rejects_off_format_replies_with_502(client, monkeypatch, reply):
    stub_claude(monkeypatch, reply)
    assert estimate(client).status_code == 502


@pytest.mark.parametrize("reply", [
    [],
    [{"name": "oats", "calories": 150}, {"name": "milk", "calories": 100}],
])
def test_estimate_rejects_a_reply_with_the_wrong_number_of_items(client, monkeypatch, reply):
    """Results are matched to ingredients by position, so a short or long
    reply would shift values onto the wrong ingredients."""
    stub_claude(monkeypatch, reply)
    response = estimate(client)
    assert response.status_code == 502
    assert response.json()["detail"] == ai.BAD_SHAPE_DETAIL


# ── One-off meal estimation ──────────────────────────────────────────────────

def test_meal_estimate_from_description(client, monkeypatch):
    seen = stub_claude(monkeypatch, {
        "name": " Chicken burrito ", "calories": 650, "fat": 22, "protein": 35,
        "carbs": 70, "fiber": 9, "sugar": None, "extra": "ignored",
    })
    response = client.post("/meal/estimate", json={"description": "chicken burrito"})
    assert response.status_code == 200
    assert response.json() == {
        "name": "Chicken burrito", "calories": 650, "fat": 22, "protein": 35,
        "carbs": 70, "fiber": 9, "sugar": None,
    }
    assert seen["model"] == ai.MODEL_SMART


def test_meal_estimate_accepts_a_photo_alone(client, monkeypatch):
    stub_claude(monkeypatch, {"name": "Granola bar", "calories": 190})
    response = client.post("/meal/estimate", json={"image_base64": "aGk="})
    assert response.status_code == 200
    assert response.json()["name"] == "Granola bar"


def test_meal_estimate_requires_a_description_or_photo(client, monkeypatch):
    seen = stub_claude(monkeypatch, {"name": "x"})
    assert client.post("/meal/estimate", json={"description": "   "}).status_code == 400
    assert "model" not in seen


def test_meal_estimate_falls_back_to_the_description_for_a_name(client, monkeypatch):
    stub_claude(monkeypatch, {"calories": 300})
    body = client.post("/meal/estimate", json={"description": "leftover pasta"}).json()
    assert body["name"] == "leftover pasta"
    assert body["calories"] == 300


@pytest.mark.parametrize("reply", [["burrito"], {"name": "Burrito", "calories": "lots"}])
def test_meal_estimate_rejects_off_format_replies(client, monkeypatch, reply):
    stub_claude(monkeypatch, reply)
    assert client.post("/meal/estimate", json={"description": "burrito"}).status_code == 502


def test_meal_estimate_counts_against_the_rate_limit(client, monkeypatch):
    stub_claude(monkeypatch, {"name": "Burrito"})
    monkeypatch.setattr(ai, "AI_DAILY_LIMIT", 1)
    body = {"description": "burrito"}
    assert client.post("/meal/estimate", json=body, headers={"X-Client-ID": "d"}).status_code == 200
    assert client.post("/meal/estimate", json=body, headers={"X-Client-ID": "d"}).status_code == 429
