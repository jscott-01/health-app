"""Reading recipes from links. Nothing here reaches the network: the
URL-safety cases use IP literals or a stubbed DNS lookup, and pages come from
a mock transport."""
import json
from types import SimpleNamespace

import httpx
import pytest
from fastapi import HTTPException

import recipe_sources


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
        recipe_sources._validate_url_safety(url)
    assert error.value.status_code == 400


def test_url_safety_allows_public_addresses():
    recipe_sources._validate_url_safety("https://8.8.8.8/recipe")


@pytest.mark.parametrize("addresses", [
    ["8.8.8.8", "::1"],           # public IPv4, loopback IPv6
    ["8.8.8.8", "10.0.0.5"],
    ["::ffff:127.0.0.1"],
    ["fe80::1%en0"],
])
def test_url_safety_checks_every_resolved_address(monkeypatch, addresses):
    monkeypatch.setattr(
        recipe_sources.socket, "getaddrinfo",
        lambda *args, **kwargs: [(None, None, None, "", (a, 0)) for a in addresses],
    )
    with pytest.raises(HTTPException) as error:
        recipe_sources._validate_url_safety("https://recipes.example/soup")
    assert error.value.status_code == 400


@pytest.mark.parametrize("typed, expected", [
    ("recipes.com/soup", "https://recipes.com/soup"),
    (" //recipes.com/soup ", "https://recipes.com/soup"),
    ("recipes.com:8443/soup", "https://recipes.com:8443/soup"),
    ("http://recipes.com/soup", "http://recipes.com/soup"),
    ("ftp://recipes.com/soup", "ftp://recipes.com/soup"),   # refused later, with its own message
])
def test_a_link_without_a_scheme_gets_https(typed, expected):
    assert recipe_sources.normalize_url(typed) == expected


@pytest.mark.parametrize("url", ["https://[bad/soup", "https://recipes.com:abc/x", "[bad"])
def test_a_link_that_cannot_be_parsed_is_a_friendly_400(url):
    with pytest.raises(HTTPException) as error:
        recipe_sources.normalize_url(url)
    assert error.value.status_code == 400
    assert "doesn't look right" in error.value.detail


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
        recipe_sources.httpx, "Client",
        lambda **kwargs: real_client(transport=httpx.MockTransport(handler), **kwargs),
    )
    monkeypatch.setattr(recipe_sources.trafilatura, "extract", lambda *args, **kwargs: "Soup recipe")
    return requested


def test_a_redirect_to_a_private_address_is_never_requested(monkeypatch):
    requested = redirecting_client(
        monkeypatch, {"https://8.8.8.8/recipe": "http://127.0.0.1:8000/health"}
    )
    with pytest.raises(HTTPException) as error:
        recipe_sources.fetch_url_content("https://8.8.8.8/recipe")
    assert error.value.status_code == 400
    assert requested == ["https://8.8.8.8/recipe"]


def test_public_redirects_are_followed(monkeypatch):
    requested = redirecting_client(monkeypatch, {"https://8.8.8.8/old": "/new"})
    assert recipe_sources.fetch_url_content("https://8.8.8.8/old") == ("Soup recipe", False)
    assert requested == ["https://8.8.8.8/old", "https://8.8.8.8/new"]


def test_a_redirect_loop_is_cut_off(monkeypatch):
    requested = redirecting_client(monkeypatch, {"https://8.8.8.8/a": "https://8.8.8.8/a"})
    with pytest.raises(HTTPException) as error:
        recipe_sources.fetch_url_content("https://8.8.8.8/a")
    assert error.value.status_code == 400
    assert len(requested) == recipe_sources.MAX_REDIRECTS + 1


@pytest.mark.parametrize("url, expected", [
    ("https://www.youtube.com/watch?v=abc123&t=10s", "abc123"),
    ("https://youtu.be/abc123?si=x", "abc123"),
    ("https://m.youtube.com/shorts/abc123", "abc123"),
    ("https://www.youtube.com/embed/abc123", "abc123"),
    ("https://www.youtube.com/channel/abc123", None),
    ("https://example.com/watch?v=abc123", None),
])
def test_youtube_video_id(url, expected):
    assert recipe_sources._youtube_video_id(url) == expected


class FakeTranscripts:
    """Stands in for YouTube: lists one transcript, whose fetch runs `fetch`."""
    def __init__(self, fetch):
        self.fetch = fetch

    def list(self, video_id):
        return self

    def find_transcript(self, languages):
        return self


def test_youtube_transcript_is_joined_into_text(monkeypatch):
    snippets = [SimpleNamespace(text="two eggs"), SimpleNamespace(text="whisk")]
    monkeypatch.setattr(recipe_sources, "YouTubeTranscriptApi", lambda: FakeTranscripts(lambda: snippets))
    assert recipe_sources._fetch_youtube_transcript("abc123") == "two eggs whisk"


def test_a_refused_youtube_transcript_is_a_friendly_400(monkeypatch):
    """YouTube can list a transcript and then refuse to serve it."""
    def refuse():
        raise RuntimeError("IP blocked")

    monkeypatch.setattr(recipe_sources, "YouTubeTranscriptApi", lambda: FakeTranscripts(refuse))
    with pytest.raises(HTTPException) as error:
        recipe_sources._fetch_youtube_transcript("abc123")
    assert error.value.status_code == 400
    assert "Couldn't get this video's transcript" in error.value.detail


def test_host_matches_subdomains_but_not_lookalikes():
    assert recipe_sources._host_matches("https://www.tiktok.com/@a/video/1", recipe_sources.VIDEO_PAGE_HOSTS)
    assert recipe_sources._host_matches("https://tiktok.com/x", recipe_sources.VIDEO_PAGE_HOSTS)
    assert not recipe_sources._host_matches("https://nottiktok.com/x", recipe_sources.VIDEO_PAGE_HOSTS)
    assert not recipe_sources._host_matches("https://tiktok.com.evil.example/x", recipe_sources.VIDEO_PAGE_HOSTS)


def test_extract_recipe_jsonld_finds_recipe_in_graph_and_skips_bad_blocks():
    html = """
    <script type="application/ld+json">{not json</script>
    <script type="application/ld+json">{"@type": "WebSite", "name": "x"}</script>
    <script type='application/ld+json'>
      {"@graph": [{"@type": "Person"}, {"@type": ["Recipe", "Thing"], "name": "Soup"}]}
    </script>
    """
    assert recipe_sources._extract_recipe_jsonld(html)["name"] == "Soup"
    assert recipe_sources._extract_recipe_jsonld("<html><body>no data</body></html>") is None


@pytest.mark.parametrize("graph", ["null", "5", "{}", "[null]"])
def test_a_broken_graph_is_skipped_and_later_blocks_still_read(graph):
    broken = f'<script type="application/ld+json">{{"@graph": {graph}}}</script>'
    recipe = '<script type="application/ld+json">{"@type": "Recipe", "name": "Soup"}</script>'
    assert recipe_sources._extract_recipe_jsonld(broken) is None
    assert recipe_sources._extract_recipe_jsonld(broken + recipe)["name"] == "Soup"


def fetch_page_with_recipe(monkeypatch, recipe):
    """Fetch a page whose structured data is `recipe` and whose own text is
    "Page text"."""
    html = f'<script type="application/ld+json">{json.dumps({"@type": "Recipe", **recipe})}</script>'
    real_client = httpx.Client
    transport = httpx.MockTransport(lambda request: httpx.Response(200, text=html))
    monkeypatch.setattr(
        recipe_sources.httpx, "Client", lambda **kwargs: real_client(transport=transport, **kwargs)
    )
    monkeypatch.setattr(recipe_sources.trafilatura, "extract", lambda *args, **kwargs: "Page text")
    return recipe_sources.fetch_url_content("https://8.8.8.8/recipe")


def test_only_the_recipe_itself_is_kept_from_structured_data(monkeypatch):
    text, is_structured = fetch_page_with_recipe(monkeypatch, {
        "name": "Soup",
        "recipeYield": ["4", "4 servings"],
        "recipeIngredient": ["½ cup lentils"],
        "recipeInstructions": [
            {"@type": "HowToStep", "text": "Chop", "image": "https://x.example/1.jpg"},
            {"@type": "HowToSection", "name": "Broth", "itemListElement": [
                {"@type": "HowToStep", "name": "Simmer", "url": "https://x.example/#2"},
            ]},
            {"@type": "HowToStep", "text": "Serve", "itemListElement": [{"@type": "HowToTip"}]},
            "Enjoy",
        ],
        "review": [{"reviewBody": "Lovely! " * 20}] * 500,
        "author": {"name": "Someone"},
    })
    assert is_structured
    assert "½ cup" in text
    assert json.loads(text) == {
        "name": "Soup",
        "recipeYield": ["4", "4 servings"],
        "recipeIngredient": ["½ cup lentils"],
        "recipeInstructions": ["Chop", {"section": "Broth", "steps": ["Simmer"]}, "Serve", "Enjoy"],
    }


def test_oversized_structured_data_is_cut_off(monkeypatch):
    text, _ = fetch_page_with_recipe(monkeypatch, {"recipeInstructions": "stir " * 50_000})
    assert len(text) == recipe_sources.MAX_STRUCTURED_CHARS


def test_structured_data_without_a_recipe_body_uses_the_page_text(monkeypatch):
    content = fetch_page_with_recipe(monkeypatch, {"name": "Soup", "recipeIngredient": []})
    assert content == ("Page text", False)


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
    assert recipe_sources._vtt_to_text(vtt) == "add two cups of flour then stir"
