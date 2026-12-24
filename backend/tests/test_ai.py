"""The AI router's pure helpers and its rate limiter. Nothing here reaches
the network or the Anthropic API: Claude is stubbed, and the URL-safety
cases use IP literals so no DNS lookup happens."""
from types import SimpleNamespace

import httpx
import pytest
from fastapi import HTTPException

from routers import ai


def message(text):
    return SimpleNamespace(content=[SimpleNamespace(text=text)])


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
        return SimpleNamespace(content=[SimpleNamespace(text=text)], stop_reason=stop_reason)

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


# ── URL handling ─────────────────────────────────────────────────────────────

@pytest.mark.parametrize("url", [
    "http://127.0.0.1:8000/health",
    "http://localhost/admin",
    "http://10.0.0.5/",
    "http://192.168.1.20/",
    "http://169.254.169.254/latest/meta-data/",
    "ftp://8.8.8.8/file",
    "file:///etc/passwd",
    "http:///nohost",
])
def test_url_safety_rejects_internal_and_non_http_targets(url):
    with pytest.raises(HTTPException) as error:
        ai._validate_url_safety(url)
    assert error.value.status_code == 400


def test_url_safety_allows_public_addresses():
    ai._validate_url_safety("https://8.8.8.8/recipe")


@pytest.mark.parametrize("addresses", [
    ["8.8.8.8", "::1"],           # public IPv4, loopback IPv6
    ["8.8.8.8", "10.0.0.5"],
    ["::ffff:127.0.0.1"],
    ["fe80::1%en0"],
])
def test_url_safety_checks_every_resolved_address(monkeypatch, addresses):
    monkeypatch.setattr(
        ai.socket, "getaddrinfo",
        lambda *args, **kwargs: [(None, None, None, "", (a, 0)) for a in addresses],
    )
    with pytest.raises(HTTPException) as error:
        ai._validate_url_safety("https://recipes.example/soup")
    assert error.value.status_code == 400


def redirecting_client(monkeypatch, locations):
    """Serve redirects from a url -> location map, and a page for any other
    url. Returns the list of urls actually requested."""
    requested = []

    def handler(request):
        url = str(request.url)
        requested.append(url)
        if url in locations:
            return httpx.Response(302, headers={"location": locations[url]})
        return httpx.Response(200, text="<html></html>")

    real_client = httpx.Client
    monkeypatch.setattr(
        ai.httpx, "Client",
        lambda **kwargs: real_client(transport=httpx.MockTransport(handler), **kwargs),
    )
    monkeypatch.setattr(ai.trafilatura, "extract", lambda *args, **kwargs: "Soup recipe")
    return requested


def test_a_redirect_to_a_private_address_is_never_requested(monkeypatch):
    requested = redirecting_client(
        monkeypatch, {"https://8.8.8.8/recipe": "http://127.0.0.1:8000/health"}
    )
    with pytest.raises(HTTPException) as error:
        ai._fetch_url_content("https://8.8.8.8/recipe")
    assert error.value.status_code == 400
    assert requested == ["https://8.8.8.8/recipe"]


def test_public_redirects_are_followed(monkeypatch):
    requested = redirecting_client(monkeypatch, {"https://8.8.8.8/old": "/new"})
    assert ai._fetch_url_content("https://8.8.8.8/old") == ("Soup recipe", False)
    assert requested == ["https://8.8.8.8/old", "https://8.8.8.8/new"]


def test_a_redirect_loop_is_cut_off(monkeypatch):
    requested = redirecting_client(monkeypatch, {"https://8.8.8.8/a": "https://8.8.8.8/a"})
    with pytest.raises(HTTPException) as error:
        ai._fetch_url_content("https://8.8.8.8/a")
    assert error.value.status_code == 400
    assert len(requested) == ai.MAX_REDIRECTS + 1


@pytest.mark.parametrize("url, expected", [
    ("https://www.youtube.com/watch?v=abc123&t=10s", "abc123"),
    ("https://youtu.be/abc123?si=x", "abc123"),
    ("https://m.youtube.com/shorts/abc123", "abc123"),
    ("https://www.youtube.com/embed/abc123", "abc123"),
    ("https://www.youtube.com/channel/abc123", None),
    ("https://example.com/watch?v=abc123", None),
])
def test_youtube_video_id(url, expected):
    assert ai._youtube_video_id(url) == expected


def test_host_matches_subdomains_but_not_lookalikes():
    assert ai._host_matches("https://www.tiktok.com/@a/video/1", ai.VIDEO_PAGE_HOSTS)
    assert ai._host_matches("https://tiktok.com/x", ai.VIDEO_PAGE_HOSTS)
    assert not ai._host_matches("https://nottiktok.com/x", ai.VIDEO_PAGE_HOSTS)
    assert not ai._host_matches("https://tiktok.com.evil.example/x", ai.VIDEO_PAGE_HOSTS)


def test_extract_recipe_jsonld_finds_recipe_in_graph_and_skips_bad_blocks():
    html = """
    <script type="application/ld+json">{not json</script>
    <script type="application/ld+json">{"@type": "WebSite", "name": "x"}</script>
    <script type='application/ld+json'>
      {"@graph": [{"@type": "Person"}, {"@type": ["Recipe", "Thing"], "name": "Soup"}]}
    </script>
    """
    assert ai._extract_recipe_jsonld(html)["name"] == "Soup"
    assert ai._extract_recipe_jsonld("<html><body>no data</body></html>") is None


def test_vtt_to_text_strips_cues_tags_and_rolling_repeats():
    vtt = """WEBVTT
Kind: captions
Language: en

1
00:00:00.000 --> 00:00:02.000
add <c>two cups</c> of flour

2
00:00:02.000 --> 00:00:04.000
add two cups of flour

00:00:04.000 --> 00:00:06.000
then stir
"""
    assert ai._vtt_to_text(vtt) == "add two cups of flour then stir"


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
